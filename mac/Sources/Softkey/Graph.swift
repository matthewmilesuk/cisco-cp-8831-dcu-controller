import DCUKit
import SwiftUI

/// One line on a graph. The value is how far up it goes, 0 to 1.
struct GraphLine: Identifiable {
    let id: String, tone: Design.Tone
    var area: Design.Tone?
    var width = 1.5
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

/// Roughly how it has been: no scale, for the facts column
struct Sparkline: View {
    let pieces: [[Reading]], lines: [GraphLine]
    var seconds = 60.0
    var body: some View {
        Canvas { context, size in
            let start = (pieces.last?.last?.time ?? Date()).addingTimeInterval(-seconds)
            for line in lines {
                let drawn = path(pieces, line: line, start: start, seconds: seconds, in: size)
                if let area = line.area { context.fill(drawn.fill, with: .color(Color(area).opacity(0.2))) }
                context.stroke(drawn.stroke, with: .color(Color(line.tone)), lineWidth: line.width)
            }
        }.frame(height: 40).accessibilityHidden(true)
    }
}

/// How busy this Mac is. One scale, and a pop-up with the figures.
struct Activity: View {
    @Environment(AppModel.self) private var model
    @AppStorage("graphSpan") private var spanName = Span.live.rawValue
    @AppStorage("graphLoad") private var showsLoad = true
    @AppStorage("graphMemory") private var showsMemory = true
    /// The reading being pointed at, counted back from the newest
    @Local private var picked: Date?
    @FocusState private var isFocused: Bool

    private var span: Span { Span(rawValue: spanName) ?? .live }
    private var lines: [GraphLine] {
        (showsLoad ? [GraphLine(id: "Load", tone: Design.c1) { $0.load }] : []) + (showsMemory ? [GraphLine(id: "Memory", tone: Design.c2) { $0.memory }] : [])
    }

    var body: some View {
        let trail = model.readings.trail, pieces = trail.lines(span), all = pieces.flatMap { $0 }
        VStack(alignment: .leading, spacing: Design.gap2) {
            HStack(spacing: Design.gap3) {
                CardHeading("This Mac")
                key("Load", $showsLoad, Design.c1)
                key("Memory", $showsMemory, Design.c2)
                ranges
            }
            if all.count < 2 {
                Missing("No readings yet", "Softkey started just now. The first ones take a few seconds.").frame(height: 160, alignment: .topLeading)
            } else {
                HStack(alignment: .top, spacing: Design.gap2) {
                    VStack(alignment: .trailing, spacing: 0) {
                        ForEach(["%", "75", "50", "25", "0"], id: \.self) { word in if word != "%" { Spacer(minLength: 0) }; Text(word).frame(height: 12) }
                    }.font(.label).foregroundStyle(.tone(Design.axis)).frame(width: 22, height: 142, alignment: .trailing).offset(y: -6).accessibilityHidden(true)
                    plot(pieces, all).frame(height: 130)
                }.padding(.top, Design.gap1)
                times.padding(.leading, 30)
                if let note = note(trail) { Text(note).font(.label).foregroundStyle(.tone(Design.text3)) }
            }
        }.card()
    }

    private func note(_ trail: Trail) -> String? {
        guard span != .live, let began = trail.began, Date().timeIntervalSince(began) < span.length else { return nil }
        return "Since \(began.formatted(date: .omitted, time: .shortened)), when Softkey opened. It isn’t kept after you quit."
    }

    private func key(_ name: String, _ isOn: Binding<Bool>, _ tone: Design.Tone) -> some View {
        HStack(spacing: 6) {
            Rectangle().fill(Color(tone)).frame(width: 12, height: 2).accessibilityHidden(true)
            Toggle(name, isOn: isOn).toggleStyle(.checkbox).tint(Color(Design.blue))
        }.fixedSize()
    }

    private var ranges: some View {
        HStack(spacing: 0) {
            ForEach(Span.allCases, id: \.self) { one in
                if one != .live { Rectangle().fill(Color(Design.line)).frame(width: 1, height: 14) }
                Button { spanName = one.rawValue; picked = nil } label: {
                    Text(one.rawValue).foregroundStyle(.tone(one == span ? Design.blueText : Design.text3)).padding(.horizontal, Design.gap2).frame(height: 30).contentShape(.rect)
                }.buttonStyle(.plain).accessibilityAddTraits(one == span ? .isSelected : [])
            }
        }.overlay(RoundedRectangle(cornerRadius: Design.corner).strokeBorder(Color(Design.line))).fixedSize()
    }

    private func plot(_ pieces: [[Reading]], _ all: [Reading]) -> some View {
        let end = all.last!.time, start = end.addingTimeInterval(-span.length)
        return GeometryReader { room in
            let under = picked.flatMap { time in all.min { abs($0.time.timeIntervalSince(time)) < abs($1.time.timeIntervalSince(time)) }.flatMap { abs($0.time.timeIntervalSince(time)) < span.step * 3 ? $0 : nil } }
            Canvas { context, size in
                var grid = Path()
                for i in 0...4 { let y = (CGFloat(i) / 4 * (size.height - 1)).rounded() + 0.5; grid.move(to: CGPoint(x: 0, y: y)); grid.addLine(to: CGPoint(x: size.width, y: y)) }
                for i in 0...6 { let x = (CGFloat(i) / 6 * (size.width - 1)).rounded() + 0.5; grid.move(to: CGPoint(x: x, y: 0)); grid.addLine(to: CGPoint(x: x, y: size.height)) }
                context.stroke(grid, with: .color(Color(Design.grid)), lineWidth: 1)
                context.clip(to: Path(CGRect(origin: .zero, size: size).insetBy(dx: 0, dy: -4)))
                for line in lines { context.stroke(path(pieces, line: line, start: start, seconds: span.length, in: size).stroke, with: .color(Color(line.tone)), style: StrokeStyle(lineWidth: line.width, lineJoin: .round)) }
                if let under {
                    let x = under.time.timeIntervalSince(start) / span.length * size.width
                    context.stroke(Path { $0.move(to: CGPoint(x: x, y: 0)); $0.addLine(to: CGPoint(x: x, y: size.height)) }, with: .color(Color(Design.axis)), style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                    for line in lines { context.fill(Path(ellipseIn: CGRect(x: x - 4, y: (1 - line.value(under)) * size.height - 4, width: 8, height: 8)), with: .color(Color(line.tone))) }
                }
            }
            .overlay(alignment: .topLeading) {
                if let under {
                    let x = under.time.timeIntervalSince(start) / span.length * room.size.width
                    tip(under).offset(x: x > room.size.width - 160 ? x - 152 : x + 12, y: 6).allowsHitTesting(false)
                }
            }
            .contentShape(.rect)
            .onContinuousHover { if case .active(let place) = $0 { picked = start.addingTimeInterval(place.x / room.size.width * span.length) } else { picked = nil } }
            .focusable().focused($isFocused)
            .onMoveCommand { direction in
                let at = under.flatMap { all.firstIndex(of: $0) } ?? all.count
                switch direction { case .left: picked = all[max(at - 1, 0)].time; case .right: picked = all[min(at + 1, all.count - 1)].time; default: break }
            }
            .onExitCommand { picked = nil }
        }
        .accessibilityElement().accessibilityLabel("Graph of how busy this Mac is").accessibilityValue(all.last.map { "Load \(Say.percent($0.load)), memory \(Say.percent($0.memory))" } ?? "")
    }

    private func tip(_ reading: Reading) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(reading.time.formatted(date: .omitted, time: span == .live ? .standard : .shortened)).foregroundStyle(.tone(Design.tipText2))
            ForEach(lines) { line in
                HStack(spacing: 6) { Circle().fill(Color(line.tone)).frame(width: 6, height: 6); Text(line.id); Spacer(minLength: 0); Text(Say.percent(line.value(reading))) }
            }
        }
        .font(.label).foregroundStyle(.tone(Design.tipText)).padding(.horizontal, 10).padding(.vertical, 6).frame(width: 140)
        .background(Color(Design.tip), in: .rect(cornerRadius: Design.corner)).shadow(color: Color(Design.text1).opacity(0.08), radius: 12, y: 4)
    }

    private var times: some View {
        let words = span == .live ? ["1 minute ago", "45 s", "30 s", "15 s", "Now"] : (0..<4).map { Date().addingTimeInterval(-span.length * Double(4 - $0) / 4).formatted(date: .omitted, time: .shortened) } + ["Now"]
        return HStack(spacing: 0) { ForEach(words.indices, id: \.self) { i in if i > 0 { Spacer(minLength: 0) }; Text(words[i]) } }.font(.label).foregroundStyle(.tone(Design.axis)).accessibilityHidden(true)
    }
}

/// Was it working? A thin strip, and the words for it are always near by.
struct StateStrip: View {
    let stretches: [Checks.Stretch]
    var body: some View {
        Canvas { context, size in
            for one in stretches {
                let tone = switch one.state { case .good: Design.goodStrip; case .slow: Design.warnStrip; case .down: Design.badFill; case nil: Design.line2 }
                context.fill(Path(CGRect(x: one.from * size.width, y: 0, width: max((one.to - one.from) * size.width, one.state == nil ? 0 : 1.5), height: size.height)), with: .color(Color(tone)))
            }
        }.frame(height: 6).accessibilityHidden(true)
    }
}
