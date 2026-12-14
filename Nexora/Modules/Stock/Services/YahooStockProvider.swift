import Foundation

// MARK: - Errors

enum StockError: LocalizedError, Equatable, Sendable {
    case invalidSymbol(String)
    case httpStatus(Int)
    case emptySeries
    case service(String)
    case transport(String)

    var errorDescription: String? {
        switch self {
        case .invalidSymbol(let symbol):
            return "“\(symbol)” is not a usable Yahoo Finance ticker."
        case .httpStatus(let code):
            return "Yahoo Finance returned HTTP \(code)."
        case .emptySeries:
            return "Yahoo Finance returned no price history."
        case .service(let message):
            return message
        case .transport(let message):
            return message
        }
    }
}

// MARK: - Provider

/// The single network dependency of the Stock module, so tests can supply
/// canned charts and the app keeps exactly one URLSession.
protocol StockProviding: Sendable {
    func fetchChart(for symbol: String, range: StockRange) async throws -> StockChart
}

struct YahooStockProvider: StockProviding {
    private let session: URLSession

    init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 20
            configuration.timeoutIntervalForResource = 30
            configuration.httpMaximumConnectionsPerHost = 4
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            configuration.httpAdditionalHeaders = [
                "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) Nexora/1.0",
                "Accept": "application/json"
            ]
            self.session = URLSession(configuration: configuration)
        }
    }

    func fetchChart(for symbol: String, range: StockRange) async throws -> StockChart {
        let normalized = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let url = try Self.endpointURL(for: normalized, range: range)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(from: url)
        } catch {
            throw StockError.transport(error.localizedDescription)
        }

        if let http = response as? HTTPURLResponse,
           !(200..<300).contains(http.statusCode) {
            // Yahoo explains rejected symbols in the body; surface that when the
            // payload is a well-formed error envelope.
            if let message = StockChartParser.errorMessage(from: data) {
                throw StockError.service(message)
            }
            throw StockError.httpStatus(http.statusCode)
        }

        return try StockChartParser.parse(data, symbol: normalized, range: range)
    }

    /// Yahoo's chart endpoint, kept separate so the request shape is testable
    /// without a network.
    static func endpointURL(for symbol: String, range: StockRange) throws -> URL {
        guard StockSymbol.isValid(symbol),
              let encoded = symbol.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              var components = URLComponents(
                string: "https://query1.finance.yahoo.com/v8/finance/chart/\(encoded)"
              )
        else {
            throw StockError.invalidSymbol(symbol)
        }

        components.queryItems = [
            URLQueryItem(name: "range", value: range.rawValue),
            URLQueryItem(name: "interval", value: range.interval),
            URLQueryItem(name: "includePrePost", value: "false"),
            URLQueryItem(name: "events", value: "div,splits")
        ]

        guard let url = components.url else {
            throw StockError.invalidSymbol(symbol)
        }
        return url
    }
}

// MARK: - Parsing

enum StockChartParser {
    static func parse(_ data: Data, symbol: String, range: StockRange) throws -> StockChart {
        let envelope: YahooEnvelope
        do {
            envelope = try JSONDecoder().decode(YahooEnvelope.self, from: data)
        } catch {
            throw StockError.service("Yahoo Finance sent an unreadable response.")
        }

        if let error = envelope.chart.error {
            throw StockError.service(error.description ?? error.code ?? "Yahoo Finance error.")
        }

        guard let result = envelope.chart.result?.first else {
            throw StockError.emptySeries
        }
        guard let quoteBlock = result.indicators.quote.first else {
            throw StockError.emptySeries
        }

        let timestamps = result.timestamp ?? []
        let closes = quoteBlock.close ?? []
        let opens = quoteBlock.open ?? []
        let highs = quoteBlock.high ?? []
        let lows = quoteBlock.low ?? []
        let volumes = quoteBlock.volume ?? []

        var points: [StockPoint] = []
        points.reserveCapacity(timestamps.count)

        for (index, timestamp) in timestamps.enumerated() {
            guard let close = closes[safe: index].flatMap({ $0 }), close > 0 else { continue }
            points.append(
                StockPoint(
                    date: Date(timeIntervalSince1970: TimeInterval(timestamp)),
                    open: opens[safe: index].flatMap { $0 },
                    high: highs[safe: index].flatMap { $0 },
                    low: lows[safe: index].flatMap { $0 },
                    close: close,
                    volume: volumes[safe: index].flatMap { $0.map(Double.init) }
                )
            )
        }

        guard !points.isEmpty else {
            throw StockError.emptySeries
        }

        let price = result.meta.regularMarketPrice ?? points.last?.close ?? 0
        let previousClose = result.meta.previousClose
            ?? result.meta.chartPreviousClose
            ?? points.first?.close
            ?? price

        let sparklineRange = range == .day
            ? Array(points.suffix(60).map(\.close))
            : points.map(\.close)
        let name = result.meta.longName
            ?? result.meta.shortName
            ?? result.meta.symbol
            ?? symbol

        let quote = StockQuote(
            symbol: result.meta.symbol ?? symbol,
            name: name,
            currency: result.meta.currency ?? "USD",
            price: price,
            previousClose: previousClose,
            sparkline: sparklineRange,
            asOf: result.meta.regularMarketTime.map { Date(timeIntervalSince1970: TimeInterval($0)) }
        )

        return StockChart(quote: quote, points: points)
    }

    static func errorMessage(from data: Data) -> String? {
        guard let envelope = try? JSONDecoder().decode(YahooEnvelope.self, from: data),
              let error = envelope.chart.error
        else { return nil }
        return error.description ?? error.code
    }
}

// MARK: - Yahoo payload

private struct YahooEnvelope: Decodable {
    struct Chart: Decodable {
        let result: [Result]?
        let error: YahooError?
    }

    struct Result: Decodable {
        let meta: Meta
        let timestamp: [Int]?
        let indicators: Indicators
    }

    struct Meta: Decodable {
        let currency: String?
        let symbol: String?
        let longName: String?
        let shortName: String?
        let regularMarketPrice: Double?
        let previousClose: Double?
        let chartPreviousClose: Double?
        let regularMarketTime: Int?
    }

    struct Indicators: Decodable {
        let quote: [Quote]
    }

    struct Quote: Decodable {
        let open: [Double?]?
        let high: [Double?]?
        let low: [Double?]?
        let close: [Double?]?
        let volume: [Int?]?
    }

    let chart: Chart
}

private struct YahooError: Decodable {
    let code: String?
    let description: String?
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
