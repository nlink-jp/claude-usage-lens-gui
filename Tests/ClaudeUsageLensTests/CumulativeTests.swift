import XCTest
@testable import ClaudeUsageLens

/// The analysis window's This month period and its running-total series.
final class CumulativeTests: XCTestCase {
    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        return cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    // The CLI knows no "month"; it must be handed the 1st as a date.
    func testMonthStartsOnTheFirst() {
        let utc = TimeZone(identifier: "UTC")!
        XCTAssertEqual(UsageModel.calendarSince("month", from: date(2026, 12, 22, 9), tz: utc), "2026-12-01")
        XCTAssertEqual(UsageModel.calendarSince("month", from: date(2026, 12, 1, 0), tz: utc), "2026-12-01")
        XCTAssertEqual(UsageModel.calendarSince("month", from: date(2028, 2, 29, 23), tz: utc), "2028-02-01")
    }

    // 2026-11-30 18:00 UTC is already December in Tokyo.
    func testMonthIsTheLocalOne() {
        let now = date(2026, 11, 30, 18)
        XCTAssertEqual(UsageModel.calendarSince("month", from: now, tz: TimeZone(identifier: "UTC")!), "2026-11-01")
        XCTAssertEqual(UsageModel.calendarSince("month", from: now, tz: TimeZone(identifier: "Asia/Tokyo")!), "2026-12-01")
    }

    // The clocks change inside the month (New York, Nov 1 2026): still the 1st.
    func testMonthAcrossAClockChange() {
        let ny = TimeZone(identifier: "America/New_York")!
        XCTAssertEqual(UsageModel.calendarSince("month", from: date(2026, 11, 20, 5), tz: ny), "2026-11-01")
    }

    func testHeadings() {
        XCTAssertEqual(DailyMetric.cost.title(.daily), "Daily cost (USD)")
        XCTAssertEqual(DailyMetric.tokens.title(.cumulative), "Cumulative tokens")
    }

    private func row(_ key: String, usd: Double, tokens: Int) throws -> Row {
        let json = """
        {"key":"\(key)","records":1,"input_tokens":\(tokens),"output_tokens":0,"cache_read_tokens":0,"cache_write_tokens":0,"cache_tokens":0,"cost_usd":\(usd)}
        """
        return try JSONDecoder().decode(Row.self, from: Data(json.utf8))
    }

    func testCumulativePointsKeepRunningTotalAndTheDaysOwnShare() throws {
        let rows = [try row("2026-12-01", usd: 46.5, tokens: 100),
                    try row("2026-12-02", usd: 0, tokens: 0),      // a dense, idle day stays flat
                    try row("2026-12-03", usd: 3.5, tokens: 20)]
        typealias P = AnalysisView.CumulativePoint
        XCTAssertEqual(AnalysisView.cumulativePoints(rows, metric: .cost), [
            P(day: "2026-12-01", total: 46.5, added: 46.5),
            P(day: "2026-12-02", total: 46.5, added: 0),
            P(day: "2026-12-03", total: 50, added: 3.5),
        ])
        XCTAssertEqual(AnalysisView.cumulativePoints(rows, metric: .tokens).map(\.total), [100, 100, 120])
        XCTAssertEqual(AnalysisView.cumulativePoints([], metric: .cost), [])
    }

    // Sparse day,model rows become one point per model per day: zero before
    // a model's first turn, carried forward across the days it was idle.
    func testCumulativeByModelFillsEveryDay() {
        typealias P = AnalysisView.DayModelPoint
        let days = ["d1", "d2", "d3"]
        let sparse = [P(id: "d1|a", day: "d1", model: "a", cost: 1, tokens: 10),
                      P(id: "d3|a", day: "d3", model: "a", cost: 2, tokens: 20),
                      P(id: "d2|b", day: "d2", model: "b", cost: 5, tokens: 50)]
        let got = AnalysisView.cumulativeByModel(days: days, points: sparse)
        XCTAssertEqual(got.map(\.id), ["d1|a", "d2|a", "d3|a", "d1|b", "d2|b", "d3|b"])
        XCTAssertEqual(got.map(\.cost), [1, 1, 3, 0, 5, 5])
        XCTAssertEqual(got.map(\.tokens), [10, 10, 30, 0, 50, 50])
        // The last day's stack is the period total.
        XCTAssertEqual(got.filter { $0.day == "d3" }.reduce(0) { $0 + $1.cost }, 8)
    }

    // "claude-x" and "x" share the short name "x"; neither may be lost.
    func testCumulativeByModelAddsModelsSharingAShortName() {
        typealias P = AnalysisView.DayModelPoint
        let got = AnalysisView.cumulativeByModel(days: ["d1"], points: [
            P(id: "d1|claude-x", day: "d1", model: "x", cost: 1, tokens: 10),
            P(id: "d1|x", day: "d1", model: "x", cost: 2, tokens: 20),
        ])
        XCTAssertEqual(got.map(\.cost), [3])
        XCTAssertEqual(got.map(\.tokens), [30])
    }
}
