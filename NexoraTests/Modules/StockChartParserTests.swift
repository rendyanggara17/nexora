@testable import Nexora
import XCTest

final class StockChartParserTests: XCTestCase {
    func testEndpointURLUsesYahooChartWithTheRightRangeAndInterval() throws {
        let url = try YahooStockProvider.endpointURL(for: "BBCA.JK", range: .month)

        XCTAssertEqual(url.host, "query1.finance.yahoo.com")
        XCTAssertEqual(url.path, "/v8/finance/chart/BBCA.JK")

        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let items = Dictionary(
            uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value) }
        )
        XCTAssertEqual(items["range"], "1mo")
        XCTAssertEqual(items["interval"], "1d")
        XCTAssertEqual(items["includePrePost"], "false")

        let day = try YahooStockProvider.endpointURL(for: "AAPL", range: .day)
        let dayComponents = try XCTUnwrap(URLComponents(url: day, resolvingAgainstBaseURL: false))
        XCTAssertEqual(dayComponents.queryItems?.first { $0.name == "interval" }?.value, "5m")

        for (range, expected) in [
            (StockRange.sixMonths, "6mo"),
            (.yearToDate, "ytd"),
            (.year, "1y")
        ] {
            let url = try YahooStockProvider.endpointURL(for: "AAPL", range: range)
            let query = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
            XCTAssertEqual(query.queryItems?.first { $0.name == "range" }?.value, expected)
            XCTAssertEqual(query.queryItems?.first { $0.name == "interval" }?.value, "1d")
        }
    }

    func testEndpointRejectsUnusableSymbols() {
        XCTAssertThrowsError(try YahooStockProvider.endpointURL(for: "BAD/SYM", range: .month)) { error in
            XCTAssertEqual(error as? StockError, .invalidSymbol("BAD/SYM"))
        }
        XCTAssertThrowsError(try YahooStockProvider.endpointURL(for: "", range: .month))
    }

    private let monthPayload = """
    {
      "chart": {
        "result": [
          {
            "meta": {
              "currency": "USD",
              "symbol": "AAPL",
              "longName": "Apple Inc.",
              "regularMarketPrice": 338.65,
              "chartPreviousClose": 335.00,
              "previousClose": 335.00,
              "regularMarketTime": 1797022801
            },
            "timestamp": [1735689600, 1735776000, 1735862400],
            "indicators": {
              "quote": [
                {
                  "open": [330.0, 336.0, null],
                  "high": [340.0, 342.0, null],
                  "low": [329.0, 334.0, null],
                  "close": [335.0, 338.0, null],
                  "volume": [1000, 2000, null]
                }
              ]
            }
          }
        ],
        "error": null
      }
    }
    """.data(using: .utf8)!

    func testParserBuildsPointsAndQuote() throws {
        let chart = try StockChartParser.parse(monthPayload, symbol: "AAPL", range: .month)

        XCTAssertEqual(chart.quote.symbol, "AAPL")
        XCTAssertEqual(chart.quote.name, "Apple Inc.")
        XCTAssertEqual(chart.quote.currency, "USD")
        XCTAssertEqual(chart.quote.price, 338.65, accuracy: 0.0001)
        XCTAssertEqual(chart.quote.previousClose, 335.00, accuracy: 0.0001)
        XCTAssertEqual(chart.quote.changePercent, (338.65 - 335.0) / 335.0 * 100, accuracy: 0.0001)
        XCTAssertNotNil(chart.quote.asOf)

        // The null close is skipped instead of becoming a fake zero.
        XCTAssertEqual(chart.points.count, 2)
        XCTAssertEqual(chart.points[0].close, 335.0, accuracy: 0.0001)
        XCTAssertEqual(chart.points[1].volume, 2000)
        XCTAssertEqual(chart.quote.sparkline, [335.0, 338.0])
    }

    func testDaySparklineIsCappedToTheLatestPoints() throws {
        let chart = try StockChartParser.parse(monthPayload, symbol: "AAPL", range: .day)
        XCTAssertEqual(chart.quote.sparkline, [335.0, 338.0])
    }

    func testNonDayRangesKeepTheFullSeriesForSparklines() throws {
        let count = 70
        let timestamps = (0..<count).map { 1_700_000_000 + $0 * 86_400 }
        let closes = (0..<count).map { 100.0 + Double($0) }
        let payload = try JSONSerialization.data(withJSONObject: [
            "chart": [
                "result": [[
                    "meta": [:],
                    "timestamp": timestamps,
                    "indicators": ["quote": [["close": closes]]]
                ]],
                "error": NSNull()
            ]
        ])

        let sixMonths = try StockChartParser.parse(payload, symbol: "TEST", range: .sixMonths)
        XCTAssertEqual(sixMonths.quote.sparkline.count, count)

        let day = try StockChartParser.parse(payload, symbol: "TEST", range: .day)
        XCTAssertEqual(day.quote.sparkline.count, 60)
    }

    func testParserSurfacesYahooErrors() {
        let payload = """
        {"chart":{"result":null,"error":{"code":"Not Found","description":"No data found, symbol may be delisted"}}}
        """.data(using: .utf8)!

        XCTAssertEqual(
            StockChartParser.errorMessage(from: payload),
            "No data found, symbol may be delisted"
        )

        XCTAssertThrowsError(
            try StockChartParser.parse(payload, symbol: "NOPE", range: .month)
        ) { error in
            XCTAssertEqual(
                error as? StockError,
                .service("No data found, symbol may be delisted")
            )
        }
    }

    func testParserRejectsAnEmptySeries() {
        let payload = """
        {"chart":{"result":[{"meta":{"symbol":"EMPTY"},"timestamp":[],"indicators":{"quote":[{"close":[]}]}}],"error":null}}
        """.data(using: .utf8)!

        XCTAssertThrowsError(
            try StockChartParser.parse(payload, symbol: "EMPTY", range: .month)
        ) { error in
            XCTAssertEqual(error as? StockError, .emptySeries)
        }
    }

    func testParserFallsBackWhenMetadataIsSparse() throws {
        let payload = """
        {"chart":{"result":[{"meta":{"symbol":"XYZ","shortName":"XYZ Ltd","currency":"IDR"},"timestamp":[1735689600],"indicators":{"quote":[{"close":[2500]}]}}],"error":null}}
        """.data(using: .utf8)!

        let chart = try StockChartParser.parse(payload, symbol: "XYZ", range: .month)

        XCTAssertEqual(chart.quote.name, "XYZ Ltd")
        XCTAssertEqual(chart.quote.price, 2500, accuracy: 0.0001)
        XCTAssertEqual(chart.quote.previousClose, 2500, accuracy: 0.0001)
        XCTAssertEqual(chart.points.count, 1)
        XCTAssertEqual(chart.quote.sparkline.count, 1)
    }
}
