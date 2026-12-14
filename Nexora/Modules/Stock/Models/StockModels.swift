import Foundation

// MARK: - Watchlists

/// One editable watchlist from `stock-watchlists.json`.
///
/// A portfolio here is a watchlist, not a claim of ownership: the Stock module
/// never treats its symbols as holdings and never computes positions.
struct StockPortfolio: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let symbols: [String]

    /// Falls back to a readable form of the identifier when the document does
    /// not provide a name.
    static func displayName(for id: String, explicit: String? = nil) -> String {
        if let explicit, !explicit.isEmpty { return explicit }

        let acronyms: Set<String> = ["US", "AI", "IHSG", "IBKR", "ETF", "IPO", "REIT"]

        return id
            .split(separator: "_")
            .map { token in
                let value = String(token)
                if acronyms.contains(value) { return value }
                return value.prefix(1).uppercased() + value.dropFirst().lowercased()
            }
            .joined(separator: " ")
    }
}

/// The on-disk watchlist file.
///
/// The shape deliberately matches the plain JSON a person would write by hand:
/// a `portfolios` dictionary keyed by an ID. `order`, `names`, and
/// `symbol_convention` are optional conveniences; a file with only `portfolios`
/// still loads.
struct StockWatchlistDocument: Codable, Equatable, Sendable {
    var dataSource: String?
    var symbolConvention: [String: String]?
    var names: [String: String]?
    var order: [String]?
    var portfolios: [String: [String]]
    var instructions: [String: String]?

    /// Portfolio IDs in file order, with any unknown IDs appended alphabetically.
    var orderedPortfolioIDs: [String] {
        let known = Set(portfolios.keys)
        let declared = (order ?? []).filter { known.contains($0) }
        let remaining = known.subtracting(declared).sorted()
        return declared + remaining
    }

    var orderedPortfolios: [StockPortfolio] {
        orderedPortfolioIDs.map { id in
            StockPortfolio(
                id: id,
                name: StockPortfolio.displayName(for: id, explicit: names?[id]),
                symbols: StockSymbol.normalized(portfolios[id] ?? [])
            )
        }
    }

    func portfolio(id: String) -> StockPortfolio? {
        orderedPortfolios.first { $0.id == id }
    }

    /// Trims duplicates, drops invalid tickers, and removes empty portfolios so
    /// a typo in the file cannot turn into a failed request.
    func normalized() -> StockWatchlistDocument {
        var copy = self
        copy.portfolios = portfolios.reduce(into: [:]) { result, entry in
            let symbols = StockSymbol.normalized(entry.value)
            guard !symbols.isEmpty else { return }
            result[entry.key] = symbols
        }
        return copy
    }

    static let `default` = StockWatchlistDocument(
        dataSource: "Yahoo Finance",
        symbolConvention: [
            "US": "TICKER",
            "Indonesia": "TICKER.JK",
            "Crypto": "TICKER-USD",
            "London": "TICKER.L"
        ],
        names: [
            "US_INCOME": "US Income",
            "PLATFORM": "Platform",
            "AI_SEMICONDUCTOR": "AI & Semiconductor",
            "DEFENSIVE": "Defensive",
            "REAL_ECONOMY": "Real Economy",
            "CAPITAL_ENGINE": "Capital Engine",
            "BINANCE_STOCKS": "Binance Stocks",
            "BITGET_STOCKS": "Bitget Stocks",
            "IBKR": "IBKR",
            "IHSG_CORE": "IHSG Core",
            "IHSG_WATCHLIST": "IHSG Watchlist",
            "CRYPTO": "Crypto"
        ],
        order: [
            "US_INCOME",
            "PLATFORM",
            "AI_SEMICONDUCTOR",
            "DEFENSIVE",
            "REAL_ECONOMY",
            "CAPITAL_ENGINE",
            "BINANCE_STOCKS",
            "BITGET_STOCKS",
            "IBKR",
            "IHSG_CORE",
            "IHSG_WATCHLIST",
            "CRYPTO"
        ],
        portfolios: [
            "US_INCOME": ["SCHD", "SGOV"],
            "PLATFORM": ["AMZN", "GOOG", "MSFT", "AAPL", "META"],
            "AI_SEMICONDUCTOR": ["NVDA", "TSM", "ASML", "AVGO", "TXN"],
            "DEFENSIVE": ["COST", "WMT", "KO", "LLY", "ABBV", "JNJ", "WM"],
            "REAL_ECONOMY": ["CAT", "CVX", "XOM", "RTX", "LMT"],
            "CAPITAL_ENGINE": ["JPM", "V", "MS", "AXP"],
            "BINANCE_STOCKS": [
                "XDIV", "VTI", "BRK-B", "QQQM", "SMH",
                "IAUM", "WPM", "BOAT", "DGRO", "BOXX"
            ],
            "BITGET_STOCKS": [
                "VT", "XLK", "XLI", "XLF", "XLE", "XLV",
                "RSPU", "VFLO", "AVSC", "IHDG", "NCIQ",
                "CIBR", "BOXX"
            ],
            "IBKR": ["VUAA.L", "VWRA.L", "XLKS.L", "SMH", "USSC.L", "VHYD.L"],
            "IHSG_CORE": [
                "BBCA.JK", "AUTO.JK", "POWR.JK",
                "ADRO.JK", "TAPG.JK", "DMAS.JK",
                "XTRA.JK"
            ],
            "IHSG_WATCHLIST": [
                "ADES.JK", "ADMF.JK", "ADMR.JK", "BMRI.JK",
                "BFIN.JK", "BDMN.JK", "CITA.JK", "DRMA.JK",
                "ELSA.JK", "EPMT.JK", "GJTL.JK", "GULA.JK",
                "HRTA.JK", "HEXA.JK", "IPCC.JK", "JPFA.JK",
                "JRPT.JK", "JTPE.JK", "KEJU.JK", "KETR.JK",
                "LSIP.JK", "MAPI.JK", "MERK.JK", "MPMX.JK",
                "PANS.JK", "PBID.JK", "PTBA.JK", "PNGO.JK",
                "SMSM.JK", "TOTL.JK", "TLKM.JK", "UNIC.JK",
                "VISI.JK", "WIIM.JK"
            ],
            "CRYPTO": [
                "BTC-USD", "ETH-USD", "LINK-USD",
                // Yahoo lists newer coins under a numeric coin ID rather than
                // the bare ticker, so these are the real chart symbols.
                "SOL-USD", "HYPE32196-USD", "TAO22974-USD",
                "BNB-USD", "TRX-USD", "XAUT-USD",
                "PAXG-USD", "USDC-USD", "USDG-USD",
                "USDT-USD"
            ]
        ],
        instructions: [
            "1": "Use Yahoo Finance ticker symbols.",
            "2": "Retrieve historical OHLCV data.",
            "3": "Retrieve adjusted prices and dividend history when available.",
            "4": "Keep each portfolio category separate.",
            "5": "Do not treat watchlist assets as active holdings.",
            "6": "Validate ticker availability before analysis.",
            "7": "Do not assume crypto APR is available from yfinance.",
            "8": "Do not invent missing market data."
        ]
    )
}

/// How a ticker is classified for the combined watchlists.
///
/// Yahoo uses suffixes for non-US listings, so the rule stays correct when a
/// new portfolio is added to the JSON without touching code.
enum StockMarket {
    static func isCrypto(_ symbol: String) -> Bool {
        symbol.hasSuffix("-USD")
    }

    static func isIndonesia(_ symbol: String) -> Bool {
        symbol.hasSuffix(".JK")
    }

    static func isLondon(_ symbol: String) -> Bool {
        symbol.hasSuffix(".L")
    }

    /// Everything without a non-US suffix. `BRK-B`, ETFs, and US-listed ADRs
    /// fall here.
    static func isUS(_ symbol: String) -> Bool {
        !isCrypto(symbol) && !isIndonesia(symbol) && !isLondon(symbol)
    }
}

/// Read-only combinations of the file's portfolios, shown first in the picker.
///
/// They are derived, never written back to `stock-watchlists.json`, so adding a
/// ticker to any file portfolio updates the combined lists automatically.
enum StockAggregate: String, CaseIterable, Identifiable, Sendable {
    case allUS = "ALL_US"
    case allIHSG = "ALL_IHSG"
    case allCrypto = "ALL_CRYPTO"
    case allOverall = "ALL_OVERALL"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .allUS: return "All US"
        case .allIHSG: return "All IHSG"
        case .allCrypto: return "All Crypto"
        case .allOverall: return "All Overall"
        }
    }

    var systemImage: String {
        switch self {
        case .allUS: return "flag"
        case .allIHSG: return "building.columns"
        case .allCrypto: return "bitcoinsign.circle"
        case .allOverall: return "square.stack.3d.up"
        }
    }

    static func combined(from portfolios: [StockPortfolio]) -> [StockPortfolio] {
        let allSymbols = portfolios.flatMap(\.symbols)

        return allCases.compactMap { aggregate in
            let filtered: [String]
            switch aggregate {
            case .allUS:
                filtered = allSymbols.filter(StockMarket.isUS)
            case .allIHSG:
                filtered = allSymbols.filter(StockMarket.isIndonesia)
            case .allCrypto:
                filtered = allSymbols.filter(StockMarket.isCrypto)
            case .allOverall:
                filtered = allSymbols
            }

            let symbols = StockSymbol.normalized(filtered)
            guard !symbols.isEmpty else { return nil }

            return StockPortfolio(id: aggregate.rawValue, name: aggregate.title, symbols: symbols)
        }
    }
}

enum StockSymbol {
    private static let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-^=")

    /// Yahoo embeds a numeric coin ID in newer crypto symbols, so
    /// `HYPE32196-USD` (13) must fit. Eighteen still rejects pasted junk.
    private static let maximumLength = 18

    /// Uppercases, trims, de-duplicates, and drops anything Yahoo would reject.
    static func normalized(_ symbols: [String]) -> [String] {
        var seen = Set<String>()
        return symbols.compactMap { raw in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard !trimmed.isEmpty, trimmed.count <= maximumLength else { return nil }
            guard trimmed.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
            guard seen.insert(trimmed).inserted else { return nil }
            return trimmed
        }
    }

    static func isValid(_ symbol: String) -> Bool {
        !normalized([symbol]).isEmpty
    }
}

// MARK: - Charts

enum StockRange: String, CaseIterable, Identifiable, Sendable {
    case day = "1d"
    case month = "1mo"
    case sixMonths = "6mo"
    case yearToDate = "ytd"
    case year = "1y"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .day: return "1D"
        case .month: return "1M"
        case .sixMonths: return "6M"
        case .yearToDate: return "YTD"
        case .year: return "1Y"
        }
    }

    /// Yahoo interval that keeps the series small enough to draw smoothly.
    var interval: String {
        switch self {
        case .day: return "5m"
        case .month, .sixMonths, .yearToDate, .year: return "1d"
        }
    }
}

struct StockPoint: Identifiable, Equatable, Sendable {
    let date: Date
    let open: Double?
    let high: Double?
    let low: Double?
    let close: Double
    let volume: Double?

    var id: Date { date }
}

struct StockQuote: Identifiable, Equatable, Sendable {
    let symbol: String
    let name: String
    let currency: String
    let price: Double
    let previousClose: Double
    let sparkline: [Double]
    let asOf: Date?

    var id: String { symbol }

    var change: Double { price - previousClose }

    var changePercent: Double {
        guard previousClose != 0 else { return 0 }
        return change / previousClose * 100
    }

    var isPositive: Bool { change > 0 }
    var isNegative: Bool { change < 0 }
}

struct StockChart: Equatable, Sendable {
    let quote: StockQuote
    let points: [StockPoint]

    var symbol: String { quote.symbol }
}

// MARK: - LAN sharing

/// A watchlist name and size as exposed to a paired LAN client.
struct StockLANWatchlist: Equatable, Sendable {
    let id: String
    let name: String
    let symbolCount: Int
}

/// One quote row for the read-only Stock surface in the LAN PWA.
///
/// Failures keep the symbol in place with an `error`, matching the native list
/// so one bad ticker does not blank the dashboard.
struct StockLANQuote: Equatable, Sendable {
    let symbol: String
    let name: String?
    let currency: String?
    let price: Double?
    let previousClose: Double?
    let changePercent: Double?
    let sparkline: [Double]
    let asOf: Date?
    let error: String?
}

/// One watchlist page of quotes for the LAN PWA.
struct StockLANQuotes: Equatable, Sendable {
    let watchlistID: String
    let watchlistName: String
    let range: StockRange
    let quotes: [StockLANQuote]
    let totalSymbols: Int
    let truncated: Bool
}

// MARK: - Formatting

enum StockFormat {
    static func amount(_ value: Double) -> String {
        let digits = abs(value) < 1 ? 4 : 2
        return value.formatted(
            .number.precision(.fractionLength(digits)).grouping(.automatic)
        )
    }

    static func price(_ value: Double, currency: String) -> String {
        "\(currency) \(amount(value))"
    }

    static func percent(_ value: Double) -> String {
        let digits = abs(value) < 10 ? 2 : 1
        let sign = value > 0 ? "+" : ""
        return "\(sign)\(value.formatted(.number.precision(.fractionLength(digits))))%"
    }

    static func signed(_ value: Double, currency: String) -> String {
        let sign = value > 0 ? "+" : (value < 0 ? "-" : "")
        return "\(sign)\(currency) \(amount(abs(value)))"
    }
}
