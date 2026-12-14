import Charts
import SwiftUI

/// Stock watchlists backed by Yahoo Finance.
///
/// Everything here is informational: the view shows quotes and charts for the
/// selected watchlist and never presents a symbol as owned or as an order.
struct StockView: View {
    let environment: AppEnvironment

    @State private var detailRange: StockRange = .month
    @State private var layout: StockLayout = .list
    @State private var presentedSelection: StockSelection?

    private var stockService: StockService? {
        environment.stockService
    }

    var body: some View {
        Group {
            if let service = stockService {
                content(service)
            } else {
                ContentUnavailableView {
                    Label("Stock is turned off", systemImage: "chart.line.uptrend.xyaxis")
                } description: {
                    Text("Enable the Stock module in Settings and reopen Nexora.")
                }
            }
        }
        .navigationTitle("Stock")
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(item: $presentedSelection) { _ in
            detailSheet(service: stockService)
        }
    }

    // MARK: - Layout

    private func content(_ service: StockService) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.contentSpacing) {
                header(service)

                if let error = service.lastErrorMessage {
                    banner(error)
                }

                if layout == .list {
                    HStack(alignment: .top, spacing: Theme.cardSpacing) {
                        watchlistCard(service)
                            .frame(minWidth: 340, maxWidth: .infinity)

                        detailCard(service)
                            .frame(width: 320)
                    }
                } else {
                    gridSection(service)
                }
            }
            .padding(Theme.contentPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task(id: "\(service.selectedPortfolioID)|\(service.sparklineRange.rawValue)") {
            await service.loadQuotesIfNeeded()
        }
        .task(id: detailKey(service)) {
            guard service.selectedSymbol != nil else { return }
            await service.loadDetail(
                symbol: service.selectedSymbol,
                range: detailRange
            )
        }
    }

    private func header(_ service: StockService) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: "chart.line.uptrend.xyaxis")
                    .font(.title2)
                    .foregroundStyle(.tint)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Stock")
                        .font(.title2.weight(.semibold))
                    Text("Yahoo Finance watchlists · informational only, never holdings")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if service.isLoading {
                    ProgressView()
                        .controlSize(.small)
                }

                Button {
                    Task { await service.refresh(force: true) }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .disabled(service.isLoading || service.symbols.isEmpty)
            }

            HStack(spacing: 12) {
                Picker(
                    "Watchlist",
                    selection: Binding(
                        get: { service.selectedPortfolioID },
                        set: { service.selectPortfolio($0) }
                    )
                ) {
                    ForEach(service.pickerPortfolios) { portfolio in
                        Text("\(portfolio.name) · \(portfolio.symbols.count)")
                            .tag(portfolio.id)
                    }
                }
                .pickerStyle(.menu)
                .frame(maxWidth: 320)

                Spacer()

                Text(updatedLabel(service))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Picker(
                    "Sparkline",
                    selection: Binding(
                        get: { service.sparklineRange },
                        set: { service.setSparklineRange($0) }
                    )
                ) {
                    ForEach(StockRange.allCases) { range in
                        Text(range.title).tag(range)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 228)
                .help("Sparkline window: 1D intraday, then 1M, 6M, YTD, or 1Y daily closes")

                Picker("Layout", selection: $layout) {
                    ForEach(StockLayout.allCases) { option in
                        Label(option.title, systemImage: option.systemImage)
                            .tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 148)
                .help("Switch between detailed rows and a compact 3-column grid")
            }
        }
    }

    private func updatedLabel(_ service: StockService) -> String {
        guard let date = service.lastUpdated else {
            return "Not loaded yet"
        }
        return "Updated \(date.formatted(date: .omitted, time: .shortened))"
    }

    // MARK: - Watchlist

    private func watchlistCard(_ service: StockService) -> some View {
        card {
            VStack(alignment: .leading, spacing: 0) {
                if service.symbols.isEmpty {
                    Text("This watchlist has no symbols yet. Add tickers to \(service.watchlistFileURL.lastPathComponent).")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(16)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(service.symbols.enumerated()), id: \.element) { index, symbol in
                            quoteRow(symbol, service: service)

                            if index < service.symbols.count - 1 {
                                Divider()
                                    .padding(.leading, 14)
                            }
                        }
                    }
                }

                Divider()

                watchlistFooter(service)
            }
        }
    }

    private func watchlistFooter(_ service: StockService) -> some View {
        HStack(spacing: 10) {
            Text("Watchlist file: \(service.watchlistFileURL.lastPathComponent)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer()

            Button("Reload") {
                service.reloadWatchlists()
                Task { await service.loadQuotesIfNeeded() }
            }
            .controlSize(.small)

            Button("Reveal") {
                service.revealWatchlistFile()
            }
            .controlSize(.small)
        }
        .padding(12)
    }

    private func quoteRow(_ symbol: String, service: StockService) -> some View {
        let quote = service.quote(for: symbol)
        let isSelected = service.selectedSymbol == symbol
        let color = changeColor(quote)

        return Button {
            detailRange = service.sparklineRange
            service.selectSymbol(symbol)
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(symbol)
                        .font(.callout.weight(.semibold).monospacedDigit())
                    Text(quote?.name ?? "Unavailable")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(width: 132, alignment: .leading)

                if let quote, quote.sparkline.count > 1 {
                    Sparkline(values: quote.sparkline)
                        .stroke(color, style: StrokeStyle(lineWidth: 1.4, lineJoin: .round))
                        .frame(width: 64, height: 24)
                } else {
                    Spacer()
                        .frame(width: 64, height: 24)
                }

                Spacer(minLength: 8)

                if let quote {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(StockFormat.price(quote.price, currency: quote.currency))
                            .font(.callout.monospacedDigit())
                        Text(StockFormat.percent(quote.changePercent))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(color)
                    }
                } else {
                    Label("Failed", systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .background(
                isSelected ? Color.accentColor.opacity(0.12) : Color.clear
            )
        }
        .buttonStyle(.plain)
        .help(service.failedSymbols[symbol] ?? quote?.name ?? symbol)
    }

    // MARK: - Grid

    private var gridColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: 3)
    }

    private func gridSection(_ service: StockService) -> some View {
        card {
            VStack(alignment: .leading, spacing: 0) {
                if service.symbols.isEmpty {
                    Text("This watchlist has no symbols yet. Add tickers to \(service.watchlistFileURL.lastPathComponent).")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(16)
                } else {
                    LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 10) {
                        ForEach(service.symbols, id: \.self) { symbol in
                            quoteTile(symbol, service: service)
                        }
                    }
                    .padding(12)
                }

                Divider()

                watchlistFooter(service)
            }
        }
    }

    /// Compact grid tile. It deliberately reuses the same `Sparkline` path as a
    /// list row instead of creating one Swift Chart per ticker, so a full grid
    /// stays as cheap as the list.
    private func quoteTile(_ symbol: String, service: StockService) -> some View {
        let quote = service.quote(for: symbol)
        let isSelected = service.selectedSymbol == symbol
        let color = changeColor(quote)

        return Button {
            detailRange = service.sparklineRange
            service.selectSymbol(symbol)
            presentedSelection = StockSelection(symbol: symbol)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(symbol)
                        .font(.callout.weight(.semibold).monospacedDigit())
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    if let quote {
                        Text(StockFormat.percent(quote.changePercent))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(color)
                    }
                }

                Text(quote?.name ?? "Unavailable")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer(minLength: 2)

                if let quote {
                    HStack(alignment: .lastTextBaseline, spacing: 6) {
                        Text(StockFormat.price(quote.price, currency: quote.currency))
                            .font(.caption.monospacedDigit())
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        if quote.sparkline.count > 1 {
                            Sparkline(values: quote.sparkline)
                                .stroke(color, style: StrokeStyle(lineWidth: 1.3, lineJoin: .round))
                                .frame(width: 52, height: 18)
                        }
                    }
                } else {
                    Label("Failed", systemImage: "exclamationmark.triangle")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 84, alignment: .topLeading)
            .background(
                isSelected ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.07),
                in: RoundedRectangle(cornerRadius: 9)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(
                        isSelected ? Color.accentColor.opacity(0.5) : Color.clear,
                        lineWidth: 1
                    )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(service.failedSymbols[symbol] ?? quote?.name ?? symbol)
    }

    private func detailSheet(service: StockService?) -> some View {
        Group {
            if let service {
                detailCard(service)
                    .frame(width: 440)
                    .padding(16)
                    .onChange(of: service.selectedSymbol) { _, newValue in
                        if newValue == nil {
                            presentedSelection = nil
                        }
                    }
            } else {
                ProgressView()
                    .frame(width: 440, height: 320)
            }
        }
    }

    // MARK: - Detail

    private func detailCard(_ service: StockService) -> some View {
        card {
            if let symbol = service.selectedSymbol {
                detailBody(symbol: symbol, service: service)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Select a symbol", systemImage: "cursorarrow.click")
                        .font(.callout.weight(.medium))
                    Text("Pick any row to see a 1D, 1M, 6M, YTD, or 1Y chart. Quotes are cached for five minutes.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func detailBody(symbol: String, service: StockService) -> some View {
        let chart = service.detail?.symbol == symbol ? service.detail : nil
        let quote = chart?.quote ?? service.quote(for: symbol)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(symbol)
                        .font(.headline.monospacedDigit())
                    Text(quote?.name ?? "Loading…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Spacer()

                Button {
                    service.clearSelection()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Close chart")
            }

            if let quote {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(StockFormat.price(quote.price, currency: quote.currency))
                        .font(.title3.monospacedDigit().weight(.semibold))
                    Text(StockFormat.percent(quote.changePercent))
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(changeColor(quote))
                }
            }

            Picker("Range", selection: $detailRange) {
                ForEach(StockRange.allCases) { range in
                    Text(range.title).tag(range)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if service.isLoadingDetail, chart == nil {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 180)
            } else if let chart {
                priceChart(chart)
                chartSummary(chart)
            } else {
                Text("Chart unavailable.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 180)
            }
        }
        .padding(14)
    }

    private func priceChart(_ chart: StockChart) -> some View {
        let color = changeColor(chart.quote)
        let domain = yDomain(chart.points)

        return Chart(chart.points) { point in
            AreaMark(
                x: .value("Time", point.date),
                yStart: .value("Floor", domain.lowerBound),
                yEnd: .value("Close", point.close)
            )
            .foregroundStyle(
                LinearGradient(
                    colors: [color.opacity(0.28), color.opacity(0.02)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )

            LineMark(
                x: .value("Time", point.date),
                y: .value("Close", point.close)
            )
            .foregroundStyle(color)
            .lineStyle(StrokeStyle(lineWidth: 1.5, lineJoin: .round))
        }
        .chartYScale(domain: domain)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine().foregroundStyle(Color.secondary.opacity(0.2))
                AxisValueLabel(format: xAxisFormat)
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine().foregroundStyle(Color.secondary.opacity(0.2))
                AxisValueLabel {
                    if let price = value.as(Double.self) {
                        Text(price.formatted(.number.precision(.fractionLength(0...2))))
                    }
                }
            }
        }
        .frame(height: 180)
    }

    private func chartSummary(_ chart: StockChart) -> some View {
        let closes = chart.points.map(\.close)
        let high = chart.points.compactMap(\.high).max() ?? closes.max() ?? 0
        let low = chart.points.compactMap(\.low).min() ?? closes.min() ?? 0

        return VStack(alignment: .leading, spacing: 4) {
            LabeledContent("Period high", value: StockFormat.price(high, currency: chart.quote.currency))
            LabeledContent("Period low", value: StockFormat.price(low, currency: chart.quote.currency))
            LabeledContent("Points", value: "\(chart.points.count)")
            if let asOf = chart.quote.asOf {
                LabeledContent(
                    "Market time",
                    value: asOf.formatted(date: .abbreviated, time: .shortened)
                )
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    // MARK: - Helpers

    private var xAxisFormat: Date.FormatStyle {
        if detailRange == .day {
            return .dateTime.hour().minute()
        }
        return .dateTime.month(.abbreviated).day()
    }

    private func yDomain(_ points: [StockPoint]) -> ClosedRange<Double> {
        let values = points.map(\.close)
        guard let minimum = values.min(), let maximum = values.max() else {
            return 0...1
        }
        if maximum - minimum < 0.0001 {
            let padding = max(abs(maximum) * 0.01, 0.01)
            return (minimum - padding)...(maximum + padding)
        }
        let padding = (maximum - minimum) * 0.08
        return (minimum - padding)...(maximum + padding)
    }

    private func changeColor(_ quote: StockQuote?) -> Color {
        guard let quote else { return .secondary }
        if quote.isPositive { return .green }
        if quote.isNegative { return .red }
        return .secondary
    }

    private func banner(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle")
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
    }

    private func detailKey(_ service: StockService) -> String {
        "\(service.selectedSymbol ?? "-")|\(detailRange.rawValue)"
    }

    private func card<Content: View>(
        @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .padding(0)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(.separator.opacity(0.7))
            }
    }
}

private enum StockLayout: String, CaseIterable, Identifiable {
    case list
    case grid

    var id: String { rawValue }

    var title: String {
        switch self {
        case .list: return "List"
        case .grid: return "Grid"
        }
    }

    var systemImage: String {
        switch self {
        case .list: return "list.bullet"
        case .grid: return "square.grid.3x3"
        }
    }
}

private struct StockSelection: Identifiable {
    let symbol: String
    var id: String { symbol }
}

/// Lightweight close-price sparkline.
///
/// A custom `Path` instead of a full `Chart` keeps every watchlist row cheap;
/// only the selected symbol gets heavy axis and gradient rendering.
struct Sparkline: Shape {
    let values: [Double]

    func path(in rect: CGRect) -> Path {
        guard values.count > 1,
              let minimum = values.min(),
              let maximum = values.max()
        else { return Path() }

        let span = maximum - minimum
        let stepX = rect.width / CGFloat(values.count - 1)

        func point(_ index: Int) -> CGPoint {
            let normalized = span > 0 ? (values[index] - minimum) / span : 0.5
            let y = rect.maxY - CGFloat(normalized) * rect.height
            return CGPoint(x: rect.minX + CGFloat(index) * stepX, y: y)
        }

        var path = Path()
        path.move(to: point(0))
        for index in 1..<values.count {
            path.addLine(to: point(index))
        }
        return path
    }
}
