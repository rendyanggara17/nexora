@testable import Nexora
import XCTest

final class StockModelsTests: XCTestCase {
    func testDefaultDocumentKeepsEveryPortfolioSeparate() {
        let document = StockWatchlistDocument.default

        XCTAssertEqual(document.orderedPortfolioIDs.count, 12)
        XCTAssertEqual(document.orderedPortfolioIDs.first, "US_INCOME")
        XCTAssertEqual(document.orderedPortfolioIDs.last, "CRYPTO")

        let portfolios = document.orderedPortfolios
        XCTAssertEqual(portfolios.first?.name, "US Income")
        XCTAssertEqual(portfolios.first?.symbols, ["SCHD", "SGOV"])
        XCTAssertEqual(document.portfolio(id: "IHSG_WATCHLIST")?.symbols.count, 34)
        XCTAssertEqual(document.portfolio(id: "CRYPTO")?.symbols.first, "BTC-USD")
        XCTAssertEqual(document.portfolio(id: "IBKR")?.symbols.first, "VUAA.L")
    }

    func testDefaultDocumentKeepsTheDocumentedInstructions() {
        let document = StockWatchlistDocument.default

        XCTAssertEqual(document.dataSource, "Yahoo Finance")
        XCTAssertEqual(document.symbolConvention?["Indonesia"], "TICKER.JK")
        XCTAssertEqual(document.symbolConvention?["Crypto"], "TICKER-USD")
        XCTAssertEqual(
            document.instructions?["5"],
            "Do not treat watchlist assets as active holdings."
        )
    }

    func testCombinedViewsGroupSymbolsByMarket() {
        let combined = StockAggregate.combined(from: StockWatchlistDocument.default.orderedPortfolios)
        let byID = Dictionary(uniqueKeysWithValues: combined.map { ($0.id, $0) })

        XCTAssertEqual(combined.map(\.id), [
            StockAggregate.allUS.rawValue,
            StockAggregate.allIHSG.rawValue,
            StockAggregate.allCrypto.rawValue,
            StockAggregate.allOverall.rawValue
        ])

        let us = byID[StockAggregate.allUS.rawValue]
        XCTAssertEqual(us?.name, "All US")
        XCTAssertEqual(us?.symbols.count, 50)
        XCTAssertTrue(us?.symbols.contains("AAPL") == true)
        XCTAssertTrue(us?.symbols.contains("SMH") == true)
        XCTAssertFalse(us?.symbols.contains("XLKS.L") == true)
        XCTAssertFalse(us?.symbols.contains("BBCA.JK") == true)
        XCTAssertFalse(us?.symbols.contains("BTC-USD") == true)
        XCTAssertFalse(us?.symbols.contains("VUAA.L") == true)

        let ihsg = byID[StockAggregate.allIHSG.rawValue]
        XCTAssertEqual(ihsg?.symbols.count, 41)
        XCTAssertTrue(ihsg?.symbols.allSatisfy { $0.hasSuffix(".JK") } == true)
        XCTAssertTrue(ihsg?.symbols.contains("BBCA.JK") == true)

        let crypto = byID[StockAggregate.allCrypto.rawValue]
        XCTAssertEqual(crypto?.symbols.count, 13)
        XCTAssertTrue(crypto?.symbols.allSatisfy { $0.hasSuffix("-USD") } == true)
        XCTAssertTrue(crypto?.symbols.contains("BTC-USD") == true)

        let overall = byID[StockAggregate.allOverall.rawValue]
        XCTAssertEqual(overall?.symbols.count, 109)
        XCTAssertTrue(overall?.symbols.contains("VUAA.L") == true)
        XCTAssertEqual(Set(overall?.symbols ?? []).count, overall?.symbols.count)
    }

    func testCombinedViewsDisappearWhenTheyWouldBeEmpty() {
        let portfolio = StockPortfolio(id: "US_ONLY", name: "US Only", symbols: ["AAPL", "MSFT"])
        let combined = StockAggregate.combined(from: [portfolio])

        XCTAssertEqual(combined.map(\.id), [
            StockAggregate.allUS.rawValue,
            StockAggregate.allOverall.rawValue
        ])
        XCTAssertEqual(combined.last?.symbols, ["AAPL", "MSFT"])
    }

    func testMarketClassificationUsesYahooSuffixes() {
        XCTAssertTrue(StockMarket.isUS("AAPL"))
        XCTAssertTrue(StockMarket.isUS("BRK-B"))
        XCTAssertFalse(StockMarket.isUS("BBCA.JK"))
        XCTAssertFalse(StockMarket.isUS("BTC-USD"))
        XCTAssertFalse(StockMarket.isUS("VUAA.L"))
        XCTAssertTrue(StockMarket.isIndonesia("BBCA.JK"))
        XCTAssertTrue(StockMarket.isCrypto("PAXG-USD"))
        XCTAssertTrue(StockMarket.isLondon("VHYD.L"))
    }

    func testSymbolNormalizationTrimsDeduplicatesAndRejectsTypos() {
        let symbols = StockSymbol.normalized(
            [" aapl ", "AAPL", "brk-b", "", "BAD/SYM", "BBCA.JK", "BTC-USD", "TOO-LONG-SYMBOL-NAME"]
        )

        XCTAssertEqual(symbols, ["AAPL", "BRK-B", "BBCA.JK", "BTC-USD"])
        XCTAssertFalse(StockSymbol.isValid("BAD/SYM"))
        XCTAssertTrue(StockSymbol.isValid("VUAA.L"))
        XCTAssertTrue(StockSymbol.isValid("HYPE32196-USD"))
        XCTAssertTrue(StockSymbol.isValid("TAO22974-USD"))
        XCTAssertFalse(StockSymbol.isValid(String(repeating: "A", count: 19)))
    }

    func testOrderKeepsDeclaredIDsAndAppendsUnknownOnes() {
        let document = StockWatchlistDocument(
            order: ["GAMMA", "MISSING"],
            portfolios: [
                "ALPHA": ["A"],
                "BETA": ["B"],
                "GAMMA": ["C"]
            ]
        )
        .normalized()

        XCTAssertEqual(document.orderedPortfolioIDs, ["GAMMA", "ALPHA", "BETA"])
    }

    func testDisplayNameFallsBackToReadableTokens() {
        XCTAssertEqual(StockPortfolio.displayName(for: "AI_SEMICONDUCTOR"), "AI Semiconductor")
        XCTAssertEqual(StockPortfolio.displayName(for: "IHSG_CORE"), "IHSG Core")
        XCTAssertEqual(StockPortfolio.displayName(for: "US_SCREEN"), "US Screen")
        XCTAssertEqual(
            StockPortfolio.displayName(for: "US_INCOME", explicit: "Income"),
            "Income"
        )
    }

    func testQuoteComputesChangeAndDirection() {
        let quote = StockQuote(
            symbol: "AAPL",
            name: "Apple Inc.",
            currency: "USD",
            price: 110,
            previousClose: 100,
            sparkline: [],
            asOf: nil
        )

        XCTAssertEqual(quote.change, 10, accuracy: 0.0001)
        XCTAssertEqual(quote.changePercent, 10, accuracy: 0.0001)
        XCTAssertTrue(quote.isPositive)
        XCTAssertFalse(quote.isNegative)

        let flat = StockQuote(
            symbol: "X",
            name: "X",
            currency: "USD",
            price: 5,
            previousClose: 5,
            sparkline: [],
            asOf: nil
        )
        XCTAssertEqual(flat.changePercent, 0, accuracy: 0.0001)
        XCTAssertFalse(flat.isPositive)

        let zero = StockQuote(
            symbol: "Z",
            name: "Z",
            currency: "USD",
            price: 1,
            previousClose: 0,
            sparkline: [],
            asOf: nil
        )
        XCTAssertEqual(zero.changePercent, 0, accuracy: 0.0001)
    }

    func testRangesMapToYahooIntervals() {
        XCTAssertEqual(StockRange.day.rawValue, "1d")
        XCTAssertEqual(StockRange.day.interval, "5m")
        XCTAssertEqual(StockRange.month.rawValue, "1mo")
        XCTAssertEqual(StockRange.month.interval, "1d")
        XCTAssertEqual(StockRange.sixMonths.rawValue, "6mo")
        XCTAssertEqual(StockRange.sixMonths.interval, "1d")
        XCTAssertEqual(StockRange.yearToDate.rawValue, "ytd")
        XCTAssertEqual(StockRange.yearToDate.interval, "1d")
        XCTAssertEqual(StockRange.year.rawValue, "1y")
        XCTAssertEqual(StockRange.year.interval, "1d")
        XCTAssertEqual(StockRange.allCases.map(\.title), ["1D", "1M", "6M", "YTD", "1Y"])
    }

    func testFormattingAddsSignsAndCurrency() {
        // Formatting follows the user's locale, so assert structure rather than
        // a specific decimal separator.
        XCTAssertTrue(StockFormat.percent(1.234).hasPrefix("+1"))
        XCTAssertTrue(StockFormat.percent(1.234).hasSuffix("%"))
        XCTAssertTrue(StockFormat.percent(-2.5).hasPrefix("-2"))
        XCTAssertFalse(StockFormat.percent(0).hasPrefix("+"))
        XCTAssertTrue(StockFormat.percent(0).hasSuffix("%"))
        XCTAssertTrue(StockFormat.price(5800, currency: "IDR").hasPrefix("IDR "))
        XCTAssertTrue(StockFormat.signed(3.5, currency: "USD").hasPrefix("+USD "))
        XCTAssertTrue(StockFormat.signed(-3.5, currency: "USD").hasPrefix("-USD "))
    }
}
