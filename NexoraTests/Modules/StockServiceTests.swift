@testable import Nexora
import XCTest

@MainActor
final class StockServiceTests: XCTestCase {
    private var directory: URL!
    private var fileURL: URL!
    private var configuration: ConfigurationManager!
    private var clock: MutableClock!

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = try TestSupport.makeTemporaryDirectory()
        fileURL = directory.appendingPathComponent("stock-watchlists.json")
        configuration = ConfigurationManager(store: InMemoryConfigurationStore())
        clock = MutableClock()
    }

    override func tearDownWithError() throws {
        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }
        try super.tearDownWithError()
    }

    func testRefreshFillsQuotesInWatchlistOrderAndIsolatesFailures() async throws {
        let provider = StubStockProvider(
            charts: ["AAA": makeChart("AAA", base: 100), "BBB": makeChart("BBB", base: 200)],
            failures: ["BAD": .invalidSymbol("BAD")]
        )
        var document = StockWatchlistDocument.default
        document.portfolios = ["TEST": ["AAA", "BAD", "BBB"]]
        document.order = ["TEST"]
        let service = try makeService(document: document, provider: provider)

        await service.refresh(force: true)

        XCTAssertEqual(service.quotes.map(\.symbol), ["AAA", "BBB"])
        XCTAssertEqual(service.failedSymbols.keys.sorted(), ["BAD"])
        XCTAssertEqual(service.lastErrorMessage, "1 symbol(s) could not be loaded.")
        XCTAssertNotNil(service.lastUpdated)
        XCTAssertEqual(provider.totalRequests, 3)
    }

    func testCacheSuppressesRefetchUntilItExpires() async throws {
        let provider = StubStockProvider(charts: ["AAA": makeChart("AAA")])
        let service = try makeService(
            document: StockWatchlistDocument(order: ["TEST"], portfolios: ["TEST": ["AAA"]]),
            provider: provider
        )

        await service.refresh(force: true)
        XCTAssertEqual(provider.totalRequests, 1)

        await service.refresh(force: false)
        XCTAssertEqual(provider.totalRequests, 1, "A fresh cache entry should not be refetched")

        clock.advance(StockService.cacheLifetime + 1)
        await service.refresh(force: false)
        XCTAssertEqual(provider.totalRequests, 2, "An expired cache entry is refetched")
    }

    func testForcedRefreshAlwaysRefetches() async throws {
        let provider = StubStockProvider(charts: ["AAA": makeChart("AAA")])
        let service = try makeService(
            document: StockWatchlistDocument(order: ["TEST"], portfolios: ["TEST": ["AAA"]]),
            provider: provider
        )

        await service.refresh(force: true)
        await service.refresh(force: true)

        XCTAssertEqual(provider.totalRequests, 2)
    }

    func testSelectingAPortfolioPersistsAndClearsQuotes() async throws {
        let provider = StubStockProvider(
            charts: ["AAA": makeChart("AAA"), "BBB": makeChart("BBB")]
        )
        let document = StockWatchlistDocument(
            order: ["FIRST", "SECOND"],
            portfolios: ["FIRST": ["AAA"], "SECOND": ["BBB"]]
        )
        let service = try makeService(document: document, provider: provider)

        XCTAssertEqual(service.selectedPortfolioID, "FIRST")
        await service.refresh(force: true)
        XCTAssertEqual(service.quotes.map(\.symbol), ["AAA"])

        service.selectPortfolio("do-not-exist")
        XCTAssertEqual(service.selectedPortfolioID, "FIRST", "Unknown portfolios are ignored")

        service.selectPortfolio("SECOND")

        XCTAssertEqual(service.selectedPortfolioID, "SECOND")
        XCTAssertEqual(configuration.selectedStockPortfolioID, "SECOND")
        XCTAssertTrue(service.quotes.isEmpty)

        await service.refresh(force: true)
        XCTAssertEqual(service.quotes.map(\.symbol), ["BBB"])
        XCTAssertEqual(provider.requestedSymbols, ["AAA", "BBB"])
    }

    func testAggregateViewsResolveAndPersist() async throws {
        let charts = [
            "AAPL": makeChart("AAPL"),
            "BBCA.JK": makeChart("BBCA.JK"),
            "BTC-USD": makeChart("BTC-USD"),
            "VUAA.L": makeChart("VUAA.L")
        ]
        let provider = StubStockProvider(charts: charts)
        let document = StockWatchlistDocument(
            order: ["US", "IDX", "CRYPTO", "LONDON"],
            portfolios: [
                "US": ["AAPL"],
                "IDX": ["BBCA.JK"],
                "CRYPTO": ["BTC-USD"],
                "LONDON": ["VUAA.L"]
            ]
        )
        let service = try makeService(document: document, provider: provider)

        XCTAssertEqual(service.selectedPortfolioID, "US", "A fresh install starts on the first file portfolio")
        XCTAssertEqual(service.portfolios.count, 4)
        XCTAssertEqual(service.pickerPortfolios.count, 8, "Four combined views plus four file portfolios")

        service.selectPortfolio(StockAggregate.allIHSG.rawValue)
        XCTAssertEqual(service.selectedPortfolioID, "ALL_IHSG")
        XCTAssertEqual(service.symbols, ["BBCA.JK"])
        XCTAssertEqual(configuration.selectedStockPortfolioID, "ALL_IHSG")

        await service.refresh(force: true)
        XCTAssertEqual(service.quotes.map(\.symbol), ["BBCA.JK"])
        XCTAssertEqual(provider.requestedSymbols, ["BBCA.JK"])

        service.selectPortfolio(StockAggregate.allOverall.rawValue)
        XCTAssertEqual(
            service.symbols,
            ["AAPL", "BBCA.JK", "BTC-USD", "VUAA.L"],
            "All Overall keeps every market once"
        )
        XCTAssertTrue(service.quotes.isEmpty, "Switching watchlists clears the previous rows")

        await service.refresh(force: true)
        XCTAssertEqual(service.quotes.map(\.symbol), ["AAPL", "BBCA.JK", "BTC-USD", "VUAA.L"])

        let restored = try makeService(document: document, provider: provider)
        XCTAssertEqual(restored.selectedPortfolioID, "ALL_OVERALL")
    }

    func testSparklineRangeFetchesTheSelectedWindowAndCachesPerRange() async throws {
        let provider = StubStockProvider(
            charts: ["AAA": makeChart("AAA"), "BBB": makeChart("BBB")]
        )
        let service = try makeService(
            document: StockWatchlistDocument(order: ["TEST"], portfolios: ["TEST": ["AAA", "BBB"]]),
            provider: provider
        )

        await service.refresh(force: true)
        XCTAssertEqual(service.sparklineRange, .month)
        XCTAssertEqual(provider.requests.map(\.range), [.month, .month])

        service.setSparklineRange(.day)
        await service.refresh(force: false)
        XCTAssertEqual(provider.requests.suffix(2).map(\.range), [.day, .day])
        XCTAssertEqual(service.quotes.count, 2)

        let requestsAfterDay = provider.totalRequests
        service.setSparklineRange(.month)
        XCTAssertEqual(service.quotes.count, 2, "The cached month series is applied immediately")

        await service.refresh(force: false)
        XCTAssertEqual(provider.totalRequests, requestsAfterDay, "Switching back does not refetch")
    }

    func testDetailChartIsCachedPerSymbolAndRange() async throws {
        let provider = StubStockProvider(charts: ["AAA": makeChart("AAA")])
        let service = try makeService(
            document: StockWatchlistDocument(order: ["TEST"], portfolios: ["TEST": ["AAA"]]),
            provider: provider
        )

        await service.loadDetail(symbol: "AAA", range: .day)
        XCTAssertEqual(service.detail?.symbol, "AAA")
        XCTAssertEqual(service.detailRange, .day)

        await service.loadDetail(symbol: "AAA", range: .day)
        XCTAssertEqual(provider.requests.count, 1)

        await service.loadDetail(symbol: "AAA", range: .day, force: true)
        XCTAssertEqual(provider.requests.count, 2)

        await service.loadDetail(symbol: "AAA", range: .year)
        XCTAssertEqual(provider.requests.count, 3)
        XCTAssertEqual(provider.requests.last?.range, .year)
    }

    func testDetailFailureKeepsTheSelectionAndReportsTheError() async throws {
        let provider = StubStockProvider(
            charts: [:],
            failures: ["AAA": .service("delisted")]
        )
        let service = try makeService(
            document: StockWatchlistDocument(order: ["TEST"], portfolios: ["TEST": ["AAA"]]),
            provider: provider
        )

        await service.loadDetail(symbol: "AAA", range: .month)

        XCTAssertNil(service.detail)
        XCTAssertEqual(service.lastErrorMessage, "delisted")
        XCTAssertEqual(service.selectedSymbol, "AAA")
    }

    func testReloadWatchlistsPicksUpNewFileAndRepairsSelection() async throws {
        let provider = StubStockProvider(charts: ["AAA": makeChart("AAA")])
        let service = try makeService(
            document: StockWatchlistDocument(order: ["TEST"], portfolios: ["TEST": ["AAA"]]),
            provider: provider
        )

        let json = """
        {"portfolios":{"NEW_LIST":["NVDA"]}}
        """
        try json.data(using: .utf8)!.write(to: fileURL)

        service.reloadWatchlists()

        XCTAssertEqual(service.selectedPortfolioID, "NEW_LIST")
        XCTAssertEqual(service.symbols, ["NVDA"])
        XCTAssertEqual(configuration.selectedStockPortfolioID, "NEW_LIST")
    }

    func testMalformedWatchlistFileFallsBackToDefaults() async throws {
        try "{ broken".data(using: .utf8)!.write(to: fileURL)

        let service = try makeService(document: .default, provider: StubStockProvider(), writeDocument: false)

        XCTAssertEqual(service.portfolios.count, 12)
        XCTAssertNotNil(service.lastErrorMessage)
        XCTAssertTrue(service.lastErrorMessage?.contains("stock-watchlists.json") == true)
    }

    func testClearingSelectionDropsTheChart() async throws {
        let provider = StubStockProvider(charts: ["AAA": makeChart("AAA")])
        let service = try makeService(
            document: StockWatchlistDocument(order: ["TEST"], portfolios: ["TEST": ["AAA"]]),
            provider: provider
        )

        await service.loadDetail(symbol: "AAA", range: .month)
        service.clearSelection()

        XCTAssertNil(service.selectedSymbol)
        XCTAssertNil(service.detail)
    }

    // MARK: - LAN sharing

    func testLANWatchlistsIncludeDerivedViewsWithoutPersistingThem() throws {
        let document = StockWatchlistDocument(
            order: ["US", "ID"],
            portfolios: ["US": ["AAA", "BRK-B"], "ID": ["BBCA.JK"]]
        )
        let service = try makeService(document: document, provider: StubStockProvider())

        let watchlists = service.watchlistsForLAN()
        XCTAssertEqual(
            watchlists.map(\.id),
            ["ALL_US", "ALL_IHSG", "ALL_OVERALL", "US", "ID"]
        )
        XCTAssertEqual(watchlists.first(where: { $0.id == "ALL_US" })?.symbolCount, 2)
        XCTAssertEqual(watchlists.first(where: { $0.id == "ALL_IHSG" })?.symbolCount, 1)

        // Derived views stay in memory and never reach the JSON file.
        XCTAssertEqual(service.document.portfolios.keys.sorted(), ["ID", "US"])
        let reloaded = try StockWatchlistStore(fileURL: fileURL).load()
        XCTAssertEqual(reloaded.portfolios.keys.sorted(), ["ID", "US"])
    }

    func testLANQuotesAreIsolatedFromTheNativeSelectionAndReuseTheCache() async throws {
        let provider = StubStockProvider(
            charts: ["AAA": makeChart("AAA"), "BBB": makeChart("BBB", base: 200)]
        )
        let service = try makeService(
            document: StockWatchlistDocument(order: ["TEST"], portfolios: ["TEST": ["AAA", "BBB"]]),
            provider: provider
        )

        await service.refresh(force: true)
        let nativeSymbols = service.quotes.map(\.symbol)
        let nativePortfolio = service.selectedPortfolioID
        let nativeWindow = service.sparklineRange

        let lanPage = await service.quotesForLAN(watchlistID: "TEST", range: .sixMonths)
        let page = try XCTUnwrap(lanPage)
        XCTAssertEqual(page.watchlistID, "TEST")
        XCTAssertEqual(page.range, .sixMonths)
        XCTAssertEqual(page.quotes.map(\.symbol), ["AAA", "BBB"])
        XCTAssertEqual(page.quotes.first?.price ?? 0, 109, accuracy: 0.0001)
        XCTAssertEqual(page.quotes.first?.sparkline.count, 10)
        XCTAssertEqual(page.totalSymbols, 2)
        XCTAssertFalse(page.truncated)
        XCTAssertEqual(provider.requests.filter { $0.range == .sixMonths }.count, 2)

        // The native list, portfolio, and sparkline window are untouched.
        XCTAssertEqual(service.quotes.map(\.symbol), nativeSymbols)
        XCTAssertEqual(service.selectedPortfolioID, nativePortfolio)
        XCTAssertEqual(service.sparklineRange, nativeWindow)

        let requestsAfterFirstPage = provider.totalRequests
        _ = await service.quotesForLAN(watchlistID: "TEST", range: .sixMonths)
        XCTAssertEqual(
            provider.totalRequests,
            requestsAfterFirstPage,
            "A fresh LAN page should be served from the shared cache"
        )
    }

    func testLANQuotesUnknownWatchlistAndSymbolCap() async throws {
        let symbols = (0..<8).map { "S\($0)" }
        var charts: [String: StockChart] = [:]
        for symbol in symbols {
            charts[symbol] = makeChart(symbol)
        }
        let service = try makeService(
            document: StockWatchlistDocument(order: ["TEST"], portfolios: ["TEST": symbols]),
            provider: StubStockProvider(charts: charts)
        )

        let missing = await service.quotesForLAN(watchlistID: "NOPE", range: .month)
        XCTAssertNil(missing)

        let pageResult = await service.quotesForLAN(watchlistID: "TEST", range: .month, limit: 5)
        let page = try XCTUnwrap(pageResult)
        XCTAssertEqual(page.quotes.count, 5)
        XCTAssertEqual(page.totalSymbols, 8)
        XCTAssertTrue(page.truncated)

        let wholeResult = await service.quotesForLAN(watchlistID: "TEST", range: .month, limit: 9_999)
        let wholePage = try XCTUnwrap(wholeResult)
        XCTAssertEqual(wholePage.quotes.count, 8)
        XCTAssertFalse(wholePage.truncated)
    }

    func testLANChartDoesNotChangeNativeSelectionAndBoundsPoints() async throws {
        let provider = StubStockProvider(charts: ["AAA": makeChart("AAA")])
        let service = try makeService(
            document: StockWatchlistDocument(order: ["TEST"], portfolios: ["TEST": ["AAA"]]),
            provider: provider
        )

        XCTAssertNil(service.selectedSymbol)
        let chartResult = await service.chartForLAN(symbol: "aaa", range: .year, maximumPoints: 4)
        let chart = try XCTUnwrap(chartResult)
        XCTAssertEqual(chart.symbol, "AAA")
        XCTAssertEqual(chart.points.count, 4)
        XCTAssertEqual(chart.points.last?.close ?? 0, 109, accuracy: 0.0001)
        XCTAssertEqual(provider.requests.last?.symbol, "AAA")
        XCTAssertEqual(provider.requests.last?.range, .year)

        XCTAssertNil(service.selectedSymbol)
        XCTAssertNil(service.detail)
        XCTAssertTrue(service.quotes.isEmpty)

        let requestsAfterChart = provider.totalRequests
        _ = await service.chartForLAN(symbol: "AAA", range: .year, maximumPoints: 4)
        XCTAssertEqual(provider.totalRequests, requestsAfterChart)

        let invalid = await service.chartForLAN(symbol: "  ", range: .year)
        XCTAssertNil(invalid)
    }

    // MARK: - Helpers

    private func makeService(
        document: StockWatchlistDocument,
        provider: any StockProviding,
        writeDocument: Bool = true
    ) throws -> StockService {
        let store = StockWatchlistStore(fileURL: fileURL)
        if writeDocument {
            try store.save(document)
        }

        return StockService(
            logger: TestLogger(),
            configuration: configuration,
            store: store,
            provider: provider,
            clock: { [clock] in clock?.now ?? Date() }
        )
    }

    private func makeChart(_ symbol: String, base: Double = 100) -> StockChart {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let points = (0..<10).map { index in
            let close = base + Double(index)
            return StockPoint(
                date: start.addingTimeInterval(Double(index) * 86_400),
                open: close - 1,
                high: close + 2,
                low: close - 2,
                close: close,
                volume: Double(1_000 + index)
            )
        }
        let quote = StockQuote(
            symbol: symbol,
            name: "\(symbol) Inc.",
            currency: "USD",
            price: points[points.count - 1].close,
            previousClose: points[0].close,
            sparkline: points.map(\.close),
            asOf: start
        )
        return StockChart(quote: quote, points: points)
    }
}

final class StubStockProvider: StockProviding, @unchecked Sendable {
    struct Request {
        let symbol: String
        let range: StockRange
    }

    private let lock = NSLock()
    private let charts: [String: StockChart]
    private let failures: [String: StockError]
    private var recorded: [Request] = []

    init(
        charts: [String: StockChart] = [:],
        failures: [String: StockError] = [:]
    ) {
        self.charts = charts
        self.failures = failures
    }

    var requests: [Request] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    var requestedSymbols: [String] {
        requests.map(\.symbol)
    }

    var totalRequests: Int {
        requests.count
    }

    func fetchChart(for symbol: String, range: StockRange) async throws -> StockChart {
        lock.lock()
        recorded.append(Request(symbol: symbol, range: range))
        lock.unlock()

        if let failure = failures[symbol] {
            throw failure
        }
        guard let chart = charts[symbol] else {
            throw StockError.invalidSymbol(symbol)
        }
        return chart
    }
}
