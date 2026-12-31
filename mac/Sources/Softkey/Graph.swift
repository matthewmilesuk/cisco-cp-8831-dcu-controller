import DCUKit
import SwiftUI

/// One line on a graph. The value is how far up it goes, 0 to 1.
struct GraphLine: Identifiable {
    let id: String, colour: Color
    var isFilled = false, isDashed = false
    let value: (Reading) -> Double
}

private func path(_ pieces: [[Reading]], line: GraphLine, start: Date, seconds: Double, in size: CGSize) -> (stroke: Path, fill: Path) {
    var stroke = Path(), fill = Path()
    for piece in pieces where piece.count > 1 {
        let points = piece.map { CGPoint(x: $0.time.timeIntervalSince(start) / seconds * size.width, y: (1 - min(max(line.value($0), 0), 1)) * size.height) }
        stroke.addLines(points)
        fill.addLines(points + [CGPoint(x: points.last!.x, y: size.height), CGPoint(x: points[0].x, y: size.height)])
    }
    return (stroke, fill)
}

/// A tiny graph with no scale, for the status panel
struct Sparkline: View {
    let pieces: [[Reading]], lines: [GraphLine]
    var seconds = 60.0
    var body: some View {
        Canvas { context, size in
            let start = (pieces.last?.last?.time ?? Date()).addingTimeInterval(-seconds)
            for line in lines {
                let drawn = path(pieces, line: line, start: start, seconds: seconds, in: size)
                if line.isFilled { context.fill(drawn.fill, with: .color(line.colour.opacity(0.12))) }
                context.stroke(drawn.stroke, with: .color(line.colour), lineWidth: 1.4)
            }
        }.accessibilityHidden(true)
    }
}

/// How busy this Mac is, with a fine grid and a readout under the pointer
struct Activity: View {
    @Environment(AppModel.self) private var model
    @AppStorage("graphSpan") private var spanName = Span.live.rawValue
    @AppStorage("graphLoad") private var showsLoad = true
    @AppStorage("graphMemory") private var showsMemory = true
    @AppStorage("graphNetwork") private var showsNetwork = true
    @Local private var pointer: CGFloat?

    private var span: Span { Span(rawValue: spanName) ?? .live }
    private var trail: Trail { model.readings.trail }

    var body: some View {
        let pieces = trail.lines(span), all = pieces.flatMap { $0 }
        let top = Self.round(all.map { max($0.down, $0.up) }.max() ?? 0)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                PanelHeading("This Mac")
                shown("Load", $showsLoad, Look.cyan)
                shown("Memory", $showsMemory, Look.purple)
                shown("Network", $showsNetwork, Look.amber, isDashed: true)
                HStack(spacing: 0) {
                    ForEach(Span.allCases, id: \.self) { one in
                        Button { spanName = one.rawValue } label: {
                            Text(one.rawValue).fontWeight(one == span ? .semibold : .regular).foregroundStyle(one == span ? Look.accent : Look.quiet).padding(.horizontal, 9).frame(height: 28).contentShape(.rect)
                        }.buttonStyle(.plain).accessibilityAddTraits(one == span ? .isSelected : [])
                    }
                }.padding(.horizontal, 3).overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Look.line))
            }
            if all.count < 2 {
                Text("Just started. Give it a few seconds.").foregroundStyle(Look.quiet).frame(maxWidth: .infinity).frame(height: 190)
            } else {
                HStack(spacing: 8) {
                    scale(["100%", "75", "50", "25", "0"], .trailing).frame(width: 36)
                    plot(pieces, all, top)
                    if showsNetwork { scale([Say.rate(top), Say.rate(top * 0.75), Say.rate(top / 2), Say.rate(top / 4), "0"], .leading).frame(width: 64) }
                }.frame(height: 176)
                times.padding(.leading, 44).padding(.trailing, showsNetwork ? 72 : 0)
                if let began = trail.began, span != .live, Date().timeIntervalSince(began) < span.length {
                    Text("Since \(began.formatted(date: .omitted, time: .shortened)), when Softkey was opened. It isn’t kept after you quit.").font(.small).foregroundStyle(Look.quiet)
                }
            }
        }.panel()
    }

    private func lines(_ top: Double) -> [GraphLine] {
        (showsLoad ? [GraphLine(id: "load", colour: Look.cyan, isFilled: true) { $0.load }] : [])
            + (showsMemory ? [GraphLine(id: "memory", colour: Look.purple) { $0.memory }] : [])
            + (showsNetwork ? [GraphLine(id: "down", colour: Look.amber, isDashed: true) { $0.down / top }] : [])
    }

    /// Up to a round number, so the scale is easy to read
    static func round(_ most: Double) -> Double {
        let most = max(most, 10_000), size = pow(10, log10(most).rounded(.down))
        return [1, 2, 4, 10].map { $0 * size }.first { $0 >= most } ?? most
    }

    private func plot(_ pieces: [[Reading]], _ all: [Reading], _ top: Double) -> some View {
        let end = all.last!.time, start = end.addingTimeInterval(-span.length)
        return GeometryReader { room in
            let under = pointer.flatMap { x in
                let time = start.addingTimeInterval(x / room.size.width * span.length)
                return all.min { abs($0.time.timeIntervalSince(time)) < abs($1.time.timeIntervalSince(time)) }.flatMap { abs($0.time.timeIntervalSince(time)) < span.step * 3 ? $0 : nil }
            }
            Canvas { context, size in
                var grid = Path()
                for i in 0...4 { let y = (CGFloat(i) / 4 * (size.height - 1)).rounded() + 0.5; grid.move(to: CGPoint(x: 0, y: y)); grid.addLine(to: CGPoint(x: size.width, y: y)) }
                for i in 0...8 { let x = (CGFloat(i) / 8 * (size.width - 1)).rounded() + 0.5; grid.move(to: CGPoint(x: x, y: 0)); grid.addLine(to: CGPoint(x: x, y: size.height)) }
                context.stroke(grid, with: .color(Look.line), lineWidth: 1)
                context.clip(to: Path(CGRect(origin: .zero, size: size)))
                for line in lines(top) {
                    let drawn = path(pieces, line: line, start: start, seconds: span.length, in: size)
                    if line.isFilled { context.fill(drawn.fill, with: .color(line.colour.opacity(0.1))) }
                    context.stroke(drawn.stroke, with: .color(line.colour), style: StrokeStyle(lineWidth: 1.6, lineJoin: .round, dash: line.isDashed ? [3, 3] : []))
                }
                if let under {
                    let x = under.time.timeIntervalSince(start) / span.length * size.width
                    context.stroke(Path { $0.move(to: CGPoint(x: x, y: 0)); $0.addLine(to: CGPoint(x: x, y: size.height)) }, with: .color(Look.quiet), lineWidth: 1)
                }
            }
            .overlay(alignment: .topLeading) {
                if let under {
                    let x = under.time.timeIntervalSince(start) / span.length * room.size.width
                    readout(under).offset(x: x > room.size.width - 190 ? x - 182 : x + 12, y: 8).allowsHitTesting(false)
                }
            }
            .onContinuousHover { if case .active(let place) = $0 { pointer = place.x } else { pointer = nil } }
        }
        .accessibilityElement().accessibilityLabel("Graph of how busy this Mac is").accessibilityValue(all.last.map { "Load \(Say.percent($0.load)), memory \(Say.percent($0.memory)), receiving \(Say.rate($0.down)), sending \(Say.rate($0.up))" } ?? "")
    }

    private func readout(_ reading: Reading) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(reading.time.formatted(date: .omitted, time: span == .live ? .standard : .shortened)).font(.small).foregroundStyle(Look.quiet)
            LabeledContent("Load", value: Say.percent(reading.load))
            LabeledContent("Memory", value: Say.percent(reading.memory))
            LabeledContent("Receiving", value: Say.rate(reading.down))
            LabeledContent("Sending", value: Say.rate(reading.up))
        }
        .labeledContentStyle(Row()).padding(9).frame(width: 170).background(Look.page, in: .rect(cornerRadius: 4)).overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Look.line))
        .shadow(color: .black.opacity(0.14), radius: 8, y: 3)
    }

    private func shown(_ name: String, _ isOn: Binding<Bool>, _ colour: Color, isDashed: Bool = false) -> some View {
        Toggle(isOn: isOn) {
            HStack(spacing: 6) {
                Path { $0.move(to: CGPoint(x: 0, y: 1)); $0.addLine(to: CGPoint(x: 16, y: 1)) }.stroke(colour, style: StrokeStyle(lineWidth: 2.4, dash: isDashed ? [3, 3] : [])).frame(width: 16, height: 2).accessibilityHidden(true)
                Text(name)
            }
        }.toggleStyle(.checkbox).padding(.horizontal, 9).frame(height: 28).background(Look.bar, in: .rect(cornerRadius: 4)).fixedSize()
    }

    private func scale(_ words: [String], _ side: HorizontalAlignment) -> some View {
        VStack(alignment: side, spacing: 0) {
            ForEach(words.indices, id: \.self) { i in
                if i > 0 { Spacer(minLength: 0) }
                Text(words[i]).font(.system(size: 11)).foregroundStyle(Look.quiet).monospacedDigit().lineLimit(1).fixedSize().frame(height: 12)
            }
        }.frame(maxHeight: .infinity).frame(maxWidth: .infinity, alignment: Alignment(horizontal: side, vertical: .center)).padding(.vertical, -6).accessibilityHidden(true)
    }

    private var times: some View {
        let words = span == .live ? ["60 seconds ago", "45", "30", "15", "Now"] : (0..<4).map { Date().addingTimeInterval(-span.length * Double(4 - $0) / 4).formatted(date: .omitted, time: .shortened) } + ["Now"]
        return HStack(spacing: 0) {
            ForEach(words.indices, id: \.self) { i in if i > 0 { Spacer(minLength: 0) }; Text(words[i]) }
        }.font(.system(size: 11)).foregroundStyle(Look.quiet).monospacedDigit().accessibilityHidden(true)
    }
}

/// A thin green bar, broken where something went wrong
struct QualityBar: View {
    let stretches: [Checks.Stretch]
    var body: some View {
        Canvas { context, size in
            for one in stretches {
                let colour = switch one.state { case .good: Look.good; case .slow: Look.amber; case .down: Look.bad; case nil: Look.bar }
                context.fill(Path(CGRect(x: one.from * size.width, y: 0, width: max((one.to - one.from) * size.width, one.state == nil ? 0 : 1.5), height: size.height)), with: .color(colour))
            }
        }.frame(height: 7).accessibilityHidden(true)
    }
}
