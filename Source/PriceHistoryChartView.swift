//
//  PriceHistoryChartView.swift
//  Pecunia
//
//  Plot of the historical price of one depot position.
//

import Cocoa

class PriceHistoryChartView: NSView, CPTScatterPlotDataSource {
    private struct Range {
        let title: String;
        let months: Int?; // nil: everything
    }

    private static let pricePlot = "price";
    private static let buyPricePlot = "buyPrice";

    private let ranges = [
        Range(title: NSLocalizedString("AP958", comment: "1M"), months: 1),
        Range(title: NSLocalizedString("AP2367", comment: "6M"), months: 6),
        Range(title: NSLocalizedString("AP960", comment: "1J"), months: 12),
        Range(title: NSLocalizedString("AP2368", comment: "5J"), months: 60),
        Range(title: NSLocalizedString("AP2369", comment: "Max"), months: nil)
    ];

    private let titleField = NSTextField(labelWithString: "");
    private let sourceField = NSTextField(labelWithString: "");
    private let statusField = NSTextField(labelWithString: "");
    private var rangeSelector: NSSegmentedControl!;
    private let hostingView = CPTGraphHostingView();
    private let hoverView = PriceHoverView();
    private let graph = CPTXYGraph(frame: .zero);

    private var task: Task<Void, Never>?;
    private var isin: String?;
    private var currency: String?;
    private var history: PriceHistory?;
    private var buyPrice: Double?;
    private var buyPriceCurrency: String?;
    private var visiblePoints: ArraySlice<PricePoint> = [];
    private var priceRange: (low: Double, high: Double) = (0, 1);

    private static let plotInsets = NSEdgeInsets(top: 8, left: 55, bottom: 22, right: 10);

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect);
        // Keeps the hover marker above the layer of the graph.
        wantsLayer = true;
        buildView();
        setupGraph();
        show(instrument: nil);
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented");
    }

    func show(instrument: Instrument?) {
        guard let instrument = instrument else {
            reset(title: "", status: NSLocalizedString("AP2370", comment: "Wertpapier auswählen"));
            return;
        }
        buyPrice = instrument.startPrice?.doubleValue;
        buyPriceCurrency = instrument.startPriceCurrency;
        titleField.stringValue = instrument.name ?? "";

        guard let isin = instrument.isin?.trimmingCharacters(in: .whitespaces), !isin.isEmpty else {
            reset(title: instrument.name ?? "", status: NSLocalizedString("AP2372", comment: "Kein Kursverlauf"));
            return;
        }
        let currency = instrument.currentPriceCurrency;
        if isin == self.isin && currency == self.currency {
            // Same security again, e.g. after the depot was refreshed.
            if task != nil {
                return;
            }
            if let history = history, history.isCurrent {
                updatePlot();
                return;
            }
        }

        reset(title: instrument.name ?? "", status: NSLocalizedString("AP2371", comment: "Kursverlauf wird geladen"));
        self.isin = isin;
        self.currency = currency;
        task = Task { [weak self] in
            var loaded: PriceHistory? = nil;
            var status = "";
            do {
                loaded = try await PriceHistoryService.shared.history(isin: isin, currency: currency);
            } catch is CancellationError {
                return;
            } catch PriceHistoryError.notFound {
                status = NSLocalizedString("AP2372", comment: "Kein Kursverlauf");
            } catch {
                status = String(format: NSLocalizedString("AP2373", comment: "Kursverlauf konnte nicht geladen werden"),
                                error.localizedDescription);
            }
            guard let self = self, !Task.isCancelled, self.isin == isin, self.currency == currency else {
                return;
            }
            self.task = nil;
            self.history = loaded;
            self.statusField.stringValue = status;
            self.updatePlot();
        }
    }

    private func reset(title: String, status: String) {
        task?.cancel();
        task = nil;
        isin = nil;
        currency = nil;
        history = nil;
        titleField.stringValue = title;
        statusField.stringValue = status;
        updatePlot();
    }

    // MARK: - View

    private func buildView() {
        titleField.font = NSFont.boldSystemFont(ofSize: 13);
        titleField.lineBreakMode = .byTruncatingTail;
        titleField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal);
        sourceField.font = NSFont.systemFont(ofSize: 11);
        sourceField.textColor = NSColor.secondaryLabelColor;
        statusField.font = NSFont.systemFont(ofSize: 13);
        statusField.textColor = NSColor.secondaryLabelColor;
        statusField.alignment = .center;
        statusField.lineBreakMode = .byWordWrapping;
        statusField.maximumNumberOfLines = 3;

        rangeSelector = NSSegmentedControl(labels: ranges.map { $0.title }, trackingMode: .selectOne,
                                           target: self, action: #selector(rangeChanged(_:)));
        rangeSelector.selectedSegment = 2;
        rangeSelector.controlSize = .small;

        hoverView.chart = self;
        for subview in [titleField, sourceField, rangeSelector!, hostingView, hoverView, statusField] as [NSView] {
            subview.translatesAutoresizingMaskIntoConstraints = false;
            addSubview(subview);
        }
        NSLayoutConstraint.activate([
            rangeSelector.topAnchor.constraint(equalTo: topAnchor),
            rangeSelector.trailingAnchor.constraint(equalTo: trailingAnchor),
            titleField.leadingAnchor.constraint(equalTo: leadingAnchor),
            titleField.centerYAnchor.constraint(equalTo: rangeSelector.centerYAnchor),
            sourceField.leadingAnchor.constraint(equalTo: titleField.trailingAnchor, constant: 10),
            sourceField.firstBaselineAnchor.constraint(equalTo: titleField.firstBaselineAnchor),
            sourceField.trailingAnchor.constraint(lessThanOrEqualTo: rangeSelector.leadingAnchor, constant: -10),

            hostingView.topAnchor.constraint(equalTo: rangeSelector.bottomAnchor, constant: 6),
            hostingView.leadingAnchor.constraint(equalTo: leadingAnchor),
            hostingView.trailingAnchor.constraint(equalTo: trailingAnchor),
            hostingView.bottomAnchor.constraint(equalTo: bottomAnchor),
            hoverView.topAnchor.constraint(equalTo: hostingView.topAnchor),
            hoverView.leadingAnchor.constraint(equalTo: hostingView.leadingAnchor),
            hoverView.trailingAnchor.constraint(equalTo: hostingView.trailingAnchor),
            hoverView.bottomAnchor.constraint(equalTo: hostingView.bottomAnchor),

            statusField.centerXAnchor.constraint(equalTo: hostingView.centerXAnchor),
            statusField.centerYAnchor.constraint(equalTo: hostingView.centerYAnchor),
            statusField.widthAnchor.constraint(lessThanOrEqualTo: hostingView.widthAnchor, constant: -40)
        ]);
    }

    private func setupGraph() {
        hostingView.hostedGraph = graph;
        graph.fill = nil;
        graph.paddingLeft = 0;
        graph.paddingTop = 0;
        graph.paddingRight = 0;
        graph.paddingBottom = 0;
        if let frame = graph.plotAreaFrame {
            frame.paddingLeft = PriceHistoryChartView.plotInsets.left;
            frame.paddingTop = PriceHistoryChartView.plotInsets.top;
            frame.paddingRight = PriceHistoryChartView.plotInsets.right;
            frame.paddingBottom = PriceHistoryChartView.plotInsets.bottom;
            frame.borderLineStyle = nil;
        }
        (graph.defaultPlotSpace as? CPTXYPlotSpace)?.allowsUserInteraction = false;

        let axisColor = CPTColor(componentRed: 88 / 255.0, green: 86 / 255.0, blue: 77 / 255.0, alpha: 0.5);
        let gridColor = CPTColor(componentRed: 88 / 255.0, green: 86 / 255.0, blue: 77 / 255.0, alpha: 0.125);
        let axisLineStyle = CPTMutableLineStyle();
        axisLineStyle.lineWidth = 1;
        axisLineStyle.lineColor = axisColor;
        let gridLineStyle = CPTMutableLineStyle();
        gridLineStyle.lineWidth = 1;
        gridLineStyle.lineColor = gridColor;
        let textStyle = CPTMutableTextStyle();
        textStyle.color = CPTColor(componentRed: 88 / 255.0, green: 86 / 255.0, blue: 77 / 255.0, alpha: 0.8);
        textStyle.fontName = "HelveticaNeue-Medium";
        textStyle.fontSize = 10;

        if let axisSet = graph.axisSet as? CPTXYAxisSet, let x = axisSet.xAxis, let y = axisSet.yAxis {
            x.labelingPolicy = .locationsProvided;
            x.minorTicksPerInterval = 0;
            x.majorTickLineStyle = nil;
            x.minorTickLineStyle = nil;
            x.majorGridLineStyle = gridLineStyle;
            x.axisLineStyle = axisLineStyle;
            x.labelTextStyle = textStyle;
            x.axisConstraints = CPTConstraints(lowerOffset: 0);

            y.labelingPolicy = .automatic;
            y.preferredNumberOfMajorTicks = 5;
            y.minorTicksPerInterval = 0;
            y.majorTickLineStyle = nil;
            y.minorTickLineStyle = nil;
            y.majorGridLineStyle = gridLineStyle;
            y.axisLineStyle = axisLineStyle;
            y.labelTextStyle = textStyle;
            y.axisConstraints = CPTConstraints(lowerOffset: 0);
            let formatter = NumberFormatter();
            formatter.numberStyle = .decimal;
            formatter.minimumFractionDigits = 2;
            formatter.maximumFractionDigits = 2;
            y.labelFormatter = formatter;
        }

        let lineColor = NSColor(calibratedRed: 0.22, green: 0.46, blue: 0.78, alpha: 1);
        let pricePlot = CPTScatterPlot();
        pricePlot.identifier = PriceHistoryChartView.pricePlot as NSString;
        pricePlot.interpolation = .linear;
        let lineStyle = CPTMutableLineStyle();
        lineStyle.lineWidth = 1.5;
        lineStyle.lineColor = CPTColor(nsColor: lineColor);
        pricePlot.dataLineStyle = lineStyle;
        let gradient = CPTGradient(beginning: CPTColor(nsColor: lineColor.withAlphaComponent(0.3)),
                                   ending: CPTColor(nsColor: lineColor.withAlphaComponent(0.05)));
        gradient.angle = -90;
        pricePlot.areaFill = CPTFill(gradient: gradient);
        pricePlot.dataSource = self;
        graph.add(pricePlot);

        let buyPlot = CPTScatterPlot();
        buyPlot.identifier = PriceHistoryChartView.buyPricePlot as NSString;
        let dashedStyle = CPTMutableLineStyle();
        dashedStyle.lineWidth = 1;
        dashedStyle.lineColor = axisColor;
        dashedStyle.dashPattern = [4, 3];
        buyPlot.dataLineStyle = dashedStyle;
        buyPlot.dataSource = self;
        graph.add(buyPlot);
    }

    @objc private func rangeChanged(_ sender: Any?) {
        updatePlot();
    }

    private func updatePlot() {
        guard let history = history, let last = history.points.last else {
            visiblePoints = [];
            sourceField.stringValue = "";
            hostingView.isHidden = true;
            hoverView.hide();
            graph.reloadData();
            return;
        }

        let calendar = Calendar.current;
        var start = history.points[0].date;
        if let months = ranges[rangeSelector.selectedSegment].months,
           let rangeStart = calendar.date(byAdding: .month, value: -months, to: last.date), rangeStart > start {
            start = rangeStart;
        }
        let firstIndex = history.points.firstIndex { $0.date >= start } ?? 0;
        // A line needs two points, even if the provider has no recent quotes.
        visiblePoints = history.points[min(firstIndex, history.points.count - 2)...];
        start = visiblePoints[visiblePoints.startIndex].date;

        var low = last.price;
        var high = last.price;
        for point in visiblePoints {
            low = Swift.min(low, point.price);
            high = Swift.max(high, point.price);
        }
        let margin: Double = high > low ? (high - low) * 0.05 : Swift.max(Swift.abs(high) * 0.05, 1.0);
        low -= margin;
        high += margin;
        priceRange = (low, high);

        if let plotSpace = graph.defaultPlotSpace as? CPTXYPlotSpace {
            let from = start.timeIntervalSince1970;
            plotSpace.xRange = CPTPlotRange(location: NSNumber(value: from),
                                            length: NSNumber(value: last.date.timeIntervalSince1970 - from));
            plotSpace.yRange = CPTPlotRange(location: NSNumber(value: low), length: NSNumber(value: high - low));
        }
        (graph.plot(withIdentifier: PriceHistoryChartView.pricePlot as NSString) as? CPTScatterPlot)?.areaBaseValue = NSNumber(value: low);
        updateTimeAxis(from: start, to: last.date);

        var source = history.source;
        if let currency = history.currency {
            source += ", " + currency;
        }
        sourceField.stringValue = String(format: NSLocalizedString("AP2374", comment: "Kurse: %@"), source);
        statusField.stringValue = "";
        hostingView.isHidden = false;
        hoverView.isHidden = false;
        hoverView.needsDisplay = true;
        graph.reloadData();
    }

    // MARK: - Hover

    fileprivate struct HoverInfo {
        let position: NSPoint;
        let plotRect: NSRect;
        let date: Date;
        let price: Double;
        let currency: String?;
        // Relative to the first visible price, nil if that price is not positive.
        let change: Double?;
    }

    // The visible point closest in time to a horizontal position in the graph view.
    fileprivate func hoverInfo(atX x: CGFloat, in bounds: NSRect) -> HoverInfo? {
        let insets = PriceHistoryChartView.plotInsets;
        let plotRect = NSRect(x: bounds.minX + insets.left, y: bounds.minY + insets.bottom,
                              width: bounds.width - insets.left - insets.right,
                              height: bounds.height - insets.top - insets.bottom);
        guard visiblePoints.count > 1, plotRect.width > 0, plotRect.height > 0,
              x >= plotRect.minX - 5, x <= plotRect.maxX + 5 else {
            return nil;
        }
        let first = visiblePoints[visiblePoints.startIndex];
        let from = first.date.timeIntervalSince1970;
        let span = visiblePoints[visiblePoints.endIndex - 1].date.timeIntervalSince1970 - from;
        guard span > 0 else {
            return nil;
        }
        let time = from + Double((x - plotRect.minX) / plotRect.width) * span;

        var lower = visiblePoints.startIndex;
        var upper = visiblePoints.endIndex - 1;
        while upper - lower > 1 {
            let middle = (lower + upper) / 2;
            if visiblePoints[middle].date.timeIntervalSince1970 <= time {
                lower = middle;
            } else {
                upper = middle;
            }
        }
        let before = visiblePoints[lower];
        let after = visiblePoints[upper];
        let point = time - before.date.timeIntervalSince1970 <= after.date.timeIntervalSince1970 - time ? before : after;

        let position = NSPoint(
            x: plotRect.minX + CGFloat((point.date.timeIntervalSince1970 - from) / span) * plotRect.width,
            y: plotRect.minY + CGFloat((point.price - priceRange.low) / (priceRange.high - priceRange.low)) * plotRect.height);
        return HoverInfo(position: position, plotRect: plotRect, date: point.date, price: point.price,
                         currency: history?.currency,
                         change: first.price > 0 ? (point.price - first.price) / first.price : nil);
    }

    private func updateTimeAxis(from start: Date, to end: Date) {
        guard let x = (graph.axisSet as? CPTXYAxisSet)?.xAxis else {
            return;
        }
        let calendar = Calendar.current;
        let days = end.timeIntervalSince(start) / 86400;
        let unit: Calendar.Component;
        var step = 1;
        let format: String;
        if days <= 45 {
            unit = .weekOfYear;
            format = "d. MMM";
        } else if days <= 200 {
            unit = .month;
            format = "MMM";
        } else if days <= 800 {
            unit = .month;
            step = Int((days / 30 / 7).rounded(.up));
            format = "MMM yy";
        } else {
            unit = .year;
            step = Int((days / 365 / 9).rounded(.up));
            format = "yyyy";
        }

        var locations = Set<NSNumber>();
        if var tick = calendar.dateInterval(of: unit, for: start)?.start {
            while tick <= end {
                if tick >= start {
                    locations.insert(NSNumber(value: tick.timeIntervalSince1970));
                }
                guard let next = calendar.date(byAdding: unit, value: step, to: tick) else {
                    break;
                }
                tick = next;
            }
        }
        x.majorTickLocations = locations;

        let dateFormatter = DateFormatter();
        dateFormatter.dateFormat = format;
        let timeFormatter = CPTTimeFormatter(dateFormatter: dateFormatter);
        timeFormatter.referenceDate = Date(timeIntervalSince1970: 0);
        x.labelFormatter = timeFormatter;
    }

    // The buy price is only comparable if the provider quotes in the currency of the buy price.
    private var visibleBuyPrice: Double? {
        guard let history = history, let price = buyPrice, price > 0,
              let currency = history.currency, currency == buyPriceCurrency else {
            return nil;
        }
        return price;
    }

    // MARK: - CPTPlotDataSource

    func numberOfRecords(for plot: CPTPlot) -> UInt {
        if plot.identifier as? String == PriceHistoryChartView.buyPricePlot {
            return visibleBuyPrice == nil || visiblePoints.isEmpty ? 0 : 2;
        }
        return UInt(visiblePoints.count);
    }

    @objc(doubleForPlot:field:recordIndex:)
    func double(for plot: CPTPlot, field: UInt, record: UInt) -> Double {
        let isTime = field == UInt(CPTScatterPlotField.X.rawValue);
        if plot.identifier as? String == PriceHistoryChartView.buyPricePlot {
            if isTime {
                let index = record == 0 ? visiblePoints.startIndex : visiblePoints.endIndex - 1;
                return visiblePoints[index].date.timeIntervalSince1970;
            }
            return visibleBuyPrice ?? 0;
        }
        let point = visiblePoints[visiblePoints.startIndex + Int(record)];
        return isTime ? point.date.timeIntervalSince1970 : point.price;
    }
}

// Marks the price under the mouse and its change since the start of the visible curve.
private class PriceHoverView: NSView {
    weak var chart: PriceHistoryChartView?;
    private var mouseX: CGFloat?;

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter();
        formatter.dateStyle = .medium;
        return formatter;
    }();

    private static let priceFormatter: NumberFormatter = {
        let formatter = NumberFormatter();
        formatter.numberStyle = .decimal;
        formatter.minimumFractionDigits = 2;
        formatter.maximumFractionDigits = 2;
        return formatter;
    }();

    private static let changeFormatter: NumberFormatter = {
        let formatter = NumberFormatter();
        formatter.numberStyle = .percent;
        formatter.minimumFractionDigits = 2;
        formatter.maximumFractionDigits = 2;
        formatter.positivePrefix = formatter.plusSign;
        return formatter;
    }();

    override func updateTrackingAreas() {
        super.updateTrackingAreas();
        for area in trackingAreas {
            removeTrackingArea(area);
        }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil));
    }

    // A hidden view gets no mouseExited, so the marker would come back at its last position.
    func hide() {
        mouseX = nil;
        isHidden = true;
    }

    // Clicks belong to the views below.
    override func hitTest(_ point: NSPoint) -> NSView? {
        return nil;
    }

    override func mouseEntered(with event: NSEvent) {
        mouseMoved(with: event);
    }

    override func mouseMoved(with event: NSEvent) {
        mouseX = convert(event.locationInWindow, from: nil).x;
        needsDisplay = true;
    }

    override func mouseExited(with event: NSEvent) {
        mouseX = nil;
        needsDisplay = true;
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let x = mouseX, let info = chart?.hoverInfo(atX: x, in: bounds) else {
            return;
        }
        let plotRect = info.plotRect;
        let markerColor = NSColor(calibratedRed: 88 / 255.0, green: 86 / 255.0, blue: 77 / 255.0, alpha: 1);

        let line = NSBezierPath();
        line.move(to: NSPoint(x: info.position.x.rounded() + 0.5, y: plotRect.minY));
        line.line(to: NSPoint(x: info.position.x.rounded() + 0.5, y: plotRect.maxY));
        markerColor.withAlphaComponent(0.5).setStroke();
        line.stroke();

        let dot = NSBezierPath(ovalIn: NSRect(x: info.position.x - 3.5, y: info.position.y - 3.5, width: 7, height: 7));
        NSColor.white.setFill();
        dot.fill();
        NSColor(calibratedRed: 0.22, green: 0.46, blue: 0.78, alpha: 1).setStroke();
        dot.lineWidth = 1.5;
        dot.stroke();

        var price = PriceHoverView.priceFormatter.string(from: NSNumber(value: info.price)) ?? "";
        if let currency = info.currency {
            price += " " + currency;
        }
        let font = NSFont.systemFont(ofSize: 11);
        let text = NSMutableAttributedString(
            string: PriceHoverView.dateFormatter.string(from: info.date) + "   " + price,
            attributes: [.font: font, .foregroundColor: NSColor.black]);
        if let change = info.change, let changeText = PriceHoverView.changeFormatter.string(from: NSNumber(value: change)) {
            let color = change < 0 ? NSColor(red: 0.7, green: 0, blue: 0, alpha: 1) : NSColor(red: 0, green: 0.5, blue: 0, alpha: 1);
            text.append(NSAttributedString(string: "   " + changeText,
                                           attributes: [.font: NSFont.boldSystemFont(ofSize: 11), .foregroundColor: color]));
        }

        let textSize = text.size();
        var box = NSRect(x: info.position.x + 8, y: plotRect.maxY - textSize.height - 8,
                         width: textSize.width + 12, height: textSize.height + 6);
        if box.maxX > plotRect.maxX {
            box.origin.x = info.position.x - 8 - box.width;
        }
        let background = NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4);
        NSColor.white.withAlphaComponent(0.92).setFill();
        background.fill();
        markerColor.withAlphaComponent(0.4).setStroke();
        background.stroke();
        text.draw(at: NSPoint(x: box.minX + 6, y: box.minY + 3));
    }
}
