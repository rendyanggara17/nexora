import Foundation
import Observation

/// Coordinates Yahoo Finance watchlists for the Stock module.
///
/// Deliberately read-only market data: quotes and charts are informational and
/// never treated as holdings, orders, or advice. Everything is fetched on
/// demand, cached in memory for a few minutes, and bounded to four concurrent
/// requests so a large watchlist cannot flood the network or the app.
@MainActor
@Observable
final class StockService {
    nonisolated static let cacheLifetime: TimeInterval = 300
    nonisolated static let maximumConcurrentRequests = 4

    private(set) var document: StockWatchlistDocument
    private(set) var selectedPortfolioID: String
    private(set) var quotes: [StockQuote] = []
    private(set) var quotesBySymbol: [String: StockQuote] = [:]
    private(set) var failedSymbols: [String: String] = [:]
    private(set) var isLoading = false
    private(set) var isLoadingDetail = false
    private(set) var lastUpdated: Date?
    private(set) var lastErrorMessage: String?
    private(set) var selectedSymbol: String?
    private(set) var detail: StockChart?
    private(set) var detailRange: StockRange = .month
    /// Window used by the row and tile sparklines.
    private(set) var sparklineRange: StockRange = .month

    private let logger: Logging
    private let configuration: ConfigurationManager
    private let store: StockWatchlistStore
    private let provider: any StockProviding
    private let clock: @Sendable () -> Date

    private struct CachedQuote {
        let quote: StockQuote
        let fetchedAt: Date
    }

    private struct CachedChart {
        let chart: StockChart
        let fetchedAt: Date
    }

    private var quoteCache: [String: CachedQuote] = [:]
    private var detailCache: [String: CachedChart] = [:]
    /// Set when the watchlist or sparkline window changes while a fetch is in
    /// flight; the deferred refresh then runs against the new selection.
    private var needsReload = false

    init(
        logger: Logging,
        configuration: ConfigurationManager,
        store: StockWatchlistStore = StockWatchlistStore(),
        provider: any StockProviding = YahooStockProvider(),
        clock: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.logger = logger
        self.configuration = configuration
        self.store = store
        self.provider = provider
        self.clock = clock

        var loaded: StockWatchlistDocument
        var loadFailure: String?

        do {
            loaded = try store.load()
        } catch {
            loaded = .default
            loadFailure = error.localizedDescription
        }

        self.document = loaded
        self.lastErrorMessage = loadFailure

        let portfolios = loaded.orderedPortfolios
        let choices = StockAggregate.combined(from: portfolios) + portfolios
        let saved = configuration.selectedStockPortfolioID
        self.selectedPortfolioID = choices.first(where: { $0.id == saved })?.id
            ?? portfolios.first?.id
            ?? choices.first?.id
            ?? ""
    }

    // MARK: - Derived state

    /// The portfolios written in `stock-watchlists.json`, unchanged.
    var portfolios: [StockPortfolio] {
        document.orderedPortfolios
    }

    /// Derived All US / All IHSG / All Crypto / All Overall entries. They are
    /// never written back to the file and disappear when they would be empty.
    var combinedPortfolios: [StockPortfolio] {
        StockAggregate.combined(from: portfolios)
    }

    /// What the picker shows: combined views first, then the file portfolios.
    var pickerPortfolios: [StockPortfolio] {
        combinedPortfolios + portfolios
    }

    var selectedPortfolio: StockPortfolio? {
        pickerPortfolios.first { $0.id == selectedPortfolioID }
    }

    var symbols: [String] {
        selectedPortfolio?.symbols ?? []
    }

    var watchlistFileURL: URL {
        store.fileURL
    }

    var hasQuotes: Bool {
        !quotes.isEmpty
    }

    func quote(for symbol: String) -> StockQuote? {
        quotesBySymbol[symbol]
    }

    // MARK: - Watchlists

    func selectPortfolio(_ id: String) {
        guard id != selectedPortfolioID,
              pickerPortfolios.contains(where: { $0.id == id })
        else { return }

        selectedPortfolioID = id
        configuration.selectedStockPortfolioID = id
        quotes = []
        quotesBySymbol = [:]
        failedSymbols = [:]
        lastUpdated = nil
        lastErrorMessage = nil

        if let selectedSymbol, !symbols.contains(selectedSymbol) {
            clearSelection()
        }
    }

    func reloadWatchlists() {
        do {
            let reloaded = try store.load()
            document = reloaded

            let available = StockAggregate.combined(from: reloaded.orderedPortfolios)
                + reloaded.orderedPortfolios
            if !available.contains(where: { $0.id == selectedPortfolioID }) {
                // Prefer the first file portfolio rather than a combined view so
                // reloads keep the user's previous kind of selection.
                selectedPortfolioID = reloaded.orderedPortfolios.first?.id
                    ?? available.first?.id
                    ?? ""
                configuration.selectedStockPortfolioID = selectedPortfolioID
            }

            quotes = []
            quotesBySymbol = [:]
            failedSymbols = [:]
            lastUpdated = nil
            lastErrorMessage = nil

            if let selectedSymbol, !symbols.contains(selectedSymbol) {
                clearSelection()
            }

            logger.info(
                "Reloaded stock watchlists.",
                metadata: ["portfolios": "\(available.count)"]
            )
        } catch {
            lastErrorMessage = error.localizedDescription
            logger.error("Stock watchlists could not be reloaded: \(error.localizedDescription)")
        }
    }

    func revealWatchlistFile() {
        store.revealInFinder()
    }

    // MARK: - Quotes

    /// Switches the sparkline window between today's intraday moves, one month,
    /// six months, year to date, or one year. Cached series for the new window
    /// appear immediately; the caller then runs `loadQuotesIfNeeded` to fetch
    /// anything still missing.
    func setSparklineRange(_ range: StockRange) {
        guard range != sparklineRange else { return }
        sparklineRange = range

        let now = clock()
        let symbols = symbols
        var resolved: [String: StockQuote] = [:]
        for symbol in symbols {
            let key = cacheKey(symbol: symbol, range: range)
            if let cached = quoteCache[key],
               now.timeIntervalSince(cached.fetchedAt) < Self.cacheLifetime {
                resolved[symbol] = cached.quote
            }
        }

        apply(resolved, failures: [:], order: symbols)
        lastUpdated = resolved.isEmpty ? nil : now
        lastErrorMessage = nil
    }

    /// Loads the selected watchlist, reusing fresh cache entries so switching
    /// between portfolios does not refetch symbols that were just loaded.
    func loadQuotesIfNeeded() async {
        guard !isLoading else { return }
        await refresh(force: false)
    }

    func refresh(force: Bool = false) async {
        guard !isLoading else {
            needsReload = true
            return
        }

        let portfolio = selectedPortfolio
        guard let portfolio, !portfolio.symbols.isEmpty else { return }

        let portfolioID = portfolio.id
        let range = sparklineRange
        let symbols = portfolio.symbols
        let now = clock()
        var resolved: [String: StockQuote] = [:]
        var failures: [String: String] = [:]
        var pending: [String] = []

        for symbol in symbols {
            let key = cacheKey(symbol: symbol, range: range)
            if !force,
               let cached = quoteCache[key],
               now.timeIntervalSince(cached.fetchedAt) < Self.cacheLifetime {
                resolved[symbol] = cached.quote
            } else {
                // Keep the previous value on screen while a forced refresh runs.
                if let cached = quoteCache[key] {
                    resolved[symbol] = cached.quote
                }
                pending.append(symbol)
            }
        }

        apply(resolved, failures: failures, order: symbols)

        guard !pending.isEmpty else {
            lastUpdated = now
            lastErrorMessage = nil
            return
        }

        isLoading = true
        lastErrorMessage = nil
        defer {
            isLoading = false
            if needsReload {
                needsReload = false
                Task { await self.refresh(force: false) }
            }
        }

        logger.debug("Fetching \(pending.count) stock quotes.", metadata: ["portfolio": portfolio.id])

        let fetched = await Self.fetchQuotes(
            symbols: pending,
            range: range,
            provider: provider
        )

        // A late response for a watchlist or window the user already left must
        // not overwrite the new one; the deferred refresh above covers it.
        guard portfolioID == selectedPortfolioID, range == sparklineRange else { return }

        for (symbol, result) in fetched {
            let key = cacheKey(symbol: symbol, range: range)
            switch result {
            case .success(let chart):
                resolved[symbol] = chart.quote
                quoteCache[key] = CachedQuote(quote: chart.quote, fetchedAt: now)
            case .failure(let error):
                failures[symbol] = error.localizedDescription
                if let cached = quoteCache[key] {
                    resolved[symbol] = cached.quote
                }
            }
        }

        apply(resolved, failures: failures, order: symbols)
        lastUpdated = now

        if resolved.isEmpty, !failures.isEmpty {
            lastErrorMessage = "Yahoo Finance returned no quotes. Check the tickers or your connection."
        } else if !failures.isEmpty {
            lastErrorMessage = "\(failures.count) symbol(s) could not be loaded."
        } else {
            lastErrorMessage = nil
        }
    }

    private func apply(
        _ resolved: [String: StockQuote],
        failures: [String: String],
        order: [String]
    ) {
        quotes = order.compactMap { resolved[$0] }
        quotesBySymbol = resolved
        failedSymbols = failures
    }

    nonisolated private static func fetchQuotes(
        symbols: [String],
        range: StockRange,
        provider: any StockProviding
    ) async -> [String: Result<StockChart, StockError>] {
        await withTaskGroup(
            of: (String, Result<StockChart, StockError>).self
        ) { group in
            var iterator = symbols.makeIterator()
            var results: [String: Result<StockChart, StockError>] = [:]

            let limit = min(maximumConcurrentRequests, symbols.count)
            for _ in 0..<limit {
                guard let symbol = iterator.next() else { break }
                group.addTask {
                    (symbol, await fetchOne(symbol: symbol, range: range, provider: provider))
                }
            }

            while let (symbol, result) = await group.next() {
                results[symbol] = result

                if let next = iterator.next() {
                    group.addTask {
                        (next, await fetchOne(symbol: next, range: range, provider: provider))
                    }
                }
            }

            return results
        }
    }

    nonisolated private static func fetchOne(
        symbol: String,
        range: StockRange,
        provider: any StockProviding
    ) async -> Result<StockChart, StockError> {
        do {
            return .success(try await provider.fetchChart(for: symbol, range: range))
        } catch let error as StockError {
            // One quiet retry only for transport hiccups; rejected tickers are
            // final and should not cost a second request.
            if case .transport = error {
                try? await Task.sleep(nanoseconds: 400_000_000)
                do {
                    return .success(try await provider.fetchChart(for: symbol, range: range))
                } catch let retryError as StockError {
                    return .failure(retryError)
                } catch {
                    return .failure(.service(error.localizedDescription))
                }
            }
            return .failure(error)
        } catch {
            return .failure(.service(error.localizedDescription))
        }
    }

    // MARK: - Detail chart

    func selectSymbol(_ symbol: String?) {
        selectedSymbol = symbol
        detail = nil

        if let symbol {
            let key = cacheKey(symbol: symbol, range: detailRange)
            if let cached = detailCache[key], isFresh(cached.fetchedAt) {
                detail = cached.chart
            }
        }
    }

    func clearSelection() {
        selectedSymbol = nil
        detail = nil
    }

    func loadDetail(
        symbol: String? = nil,
        range: StockRange? = nil,
        force: Bool = false
    ) async {
        let symbol = symbol ?? selectedSymbol ?? symbols.first
        guard let symbol, !symbol.isEmpty else { return }

        let range = range ?? detailRange
        selectedSymbol = symbol
        detailRange = range

        let key = cacheKey(symbol: symbol, range: range)
        if !force, let cached = detailCache[key], isFresh(cached.fetchedAt) {
            detail = cached.chart
            return
        }

        isLoadingDetail = true
        defer { isLoadingDetail = false }

        do {
            let chart = try await provider.fetchChart(for: symbol, range: range)
            // Ignore a late response if the user already picked another symbol
            // or range while this one was in flight.
            guard selectedSymbol == symbol, detailRange == range else { return }
            detailCache[key] = CachedChart(chart: chart, fetchedAt: clock())
            detail = chart
            lastErrorMessage = nil
        } catch {
            guard selectedSymbol == symbol else { return }
            lastErrorMessage = error.localizedDescription
            logger.error("Stock chart failed for \(symbol): \(error.localizedDescription)")
        }
    }

    private func cacheKey(symbol: String, range: StockRange) -> String {
        "\(symbol)|\(range.rawValue)"
    }

    private func isFresh(_ date: Date) -> Bool {
        clock().timeIntervalSince(date) < Self.cacheLifetime
    }

    // MARK: - LAN sharing

    /// Upper bound for one LAN quote page. A combined watchlist can be large;
    /// capping keeps the response small and the request sequence short.
    nonisolated static let maximumLANQuotes = 120

    /// Watchlists offered to a paired LAN client. Combined views are included
    /// but still derived at read time, never persisted.
    func watchlistsForLAN() -> [StockLANWatchlist] {
        pickerPortfolios.map {
            StockLANWatchlist(id: $0.id, name: $0.name, symbolCount: $0.symbols.count)
        }
    }

    /// Quotes for one watchlist and window without touching the native
    /// selection, visible rows, or loading state. Fresh entries come from the
    /// shared five-minute quote cache; a missing window is fetched four at a
    /// time like the native list.
    func quotesForLAN(
        watchlistID: String,
        range: StockRange,
        limit: Int = StockService.maximumLANQuotes
    ) async -> StockLANQuotes? {
        guard let portfolio = pickerPortfolios.first(where: { $0.id == watchlistID }) else {
            return nil
        }

        let total = portfolio.symbols.count
        let capped = max(0, min(limit, Self.maximumLANQuotes))
        let symbols = Array(portfolio.symbols.prefix(capped))
        let now = clock()

        var resolved: [String: StockQuote] = [:]
        var failures: [String: String] = [:]
        var pending: [String] = []

        for symbol in symbols {
            let key = cacheKey(symbol: symbol, range: range)
            if let cached = quoteCache[key],
               now.timeIntervalSince(cached.fetchedAt) < Self.cacheLifetime {
                resolved[symbol] = cached.quote
            } else {
                pending.append(symbol)
            }
        }

        if !pending.isEmpty {
            let fetched = await Self.fetchQuotes(
                symbols: pending,
                range: range,
                provider: provider
            )
            let fetchedAt = clock()
            for (symbol, result) in fetched {
                let key = cacheKey(symbol: symbol, range: range)
                switch result {
                case .success(let chart):
                    resolved[symbol] = chart.quote
                    quoteCache[key] = CachedQuote(quote: chart.quote, fetchedAt: fetchedAt)
                case .failure(let error):
                    failures[symbol] = error.localizedDescription
                }
            }
        }

        let quotes = symbols.map { symbol -> StockLANQuote in
            if let quote = resolved[symbol] {
                return StockLANQuote(
                    symbol: symbol,
                    name: quote.name,
                    currency: quote.currency,
                    price: quote.price,
                    previousClose: quote.previousClose,
                    changePercent: quote.changePercent,
                    sparkline: quote.sparkline,
                    asOf: quote.asOf,
                    error: nil
                )
            }
            return StockLANQuote(
                symbol: symbol,
                name: nil,
                currency: nil,
                price: nil,
                previousClose: nil,
                changePercent: nil,
                sparkline: [],
                asOf: nil,
                error: failures[symbol] ?? "Not loaded."
            )
        }

        return StockLANQuotes(
            watchlistID: portfolio.id,
            watchlistName: portfolio.name,
            range: range,
            quotes: quotes,
            totalSymbols: total,
            truncated: total > symbols.count
        )
    }

    /// Detail chart for the LAN PWA. Uses and fills the shared detail cache but
    /// never changes `selectedSymbol`, `detailRange`, or the visible `detail`.
    func chartForLAN(
        symbol: String,
        range: StockRange,
        maximumPoints: Int = 400
    ) async -> StockChart? {
        let normalized = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard StockSymbol.isValid(normalized) else { return nil }

        let key = cacheKey(symbol: normalized, range: range)
        if let cached = detailCache[key], isFresh(cached.fetchedAt) {
            return Self.bounded(cached.chart, maximumPoints: maximumPoints)
        }

        do {
            let chart = try await provider.fetchChart(for: normalized, range: range)
            detailCache[key] = CachedChart(chart: chart, fetchedAt: clock())
            return Self.bounded(chart, maximumPoints: maximumPoints)
        } catch {
            logger.error("LAN stock chart failed for \(normalized): \(error.localizedDescription)")
            return nil
        }
    }

    /// Keeps a LAN chart payload small without inventing values: only the most
    /// recent points are sent, and the row sparkline is trimmed alongside.
    nonisolated private static func bounded(
        _ chart: StockChart,
        maximumPoints: Int
    ) -> StockChart {
        let limit = max(2, maximumPoints)
        guard chart.points.count > limit else { return chart }

        let quote = chart.quote
        return StockChart(
            quote: StockQuote(
                symbol: quote.symbol,
                name: quote.name,
                currency: quote.currency,
                price: quote.price,
                previousClose: quote.previousClose,
                sparkline: Array(quote.sparkline.suffix(limit)),
                asOf: quote.asOf
            ),
            points: Array(chart.points.suffix(limit))
        )
    }
}
