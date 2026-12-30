import SwiftUI

struct HistoryView: View {
    let mixer: Mixer
    @Environment(\.displayScale) private var displayScale
    @State private var timeline = Timeline(now: Int(Date.now.timeIntervalSince1970))
    @State private var buffer = HistoryBuffer()
    @State private var fromLegend = false
    @State private var includeMuted = true
    @State private var tracks: [SoundTrack] = []
    @AppStorage("historyListFraction") private var listFraction = 0.46
    @State private var listDrag: CGFloat = 0
    @State private var hoveringDivider = false
    @State private var pointer: Double?
    private var duration: Int { timeline.duration }
    private var range: TimeRange { timeline.range }
    private var cursor: Int? {
        timeline.selection == nil ? pointer.map { timeline.bucket(at: $0) } : nil
    }
    @State private var error: String?
    @State private var confirmClear = false
    @State private var palette: [String: Int] = [:]
    private let colors: [Color] = [.teal, .indigo, .orange, .pink, .blue, .green, .purple, .brown]
    private let presets = [1, 5, 15, 60, 300, 900, 3600, 21600, 86400]

    private var shown: [SoundTrack] { tracks.filter { mixer.focusedApp == nil || $0.id == mixer.focusedApp } }
    private func color(_ id: String) -> Color { colors[(palette[id] ?? 0) % colors.count] }
    private var focusName: String? {
        guard let id = mixer.focusedApp else { return nil }
        return tracks.first { $0.id == id }?.name ?? mixer.sources.first { $0.id == id }?.name ?? "Selected app"
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(focusName ?? "All apps").font(.title2.bold()).lineLimit(1)
                    Text("Peak level · dBFS").foregroundStyle(.secondary)
                }
                if focusName != nil {
                    Button("All Apps") { mixer.focusedApp = nil }
                }
                Spacer()
                Toggle("Include muted", isOn: $includeMuted)
                Button { confirmClear = true } label: { Image(systemName: "trash") }
                    .help("Clear 24-hour history").accessibilityLabel("Clear history")
            }
            .padding(.horizontal, 22).padding(.vertical, 16)
            Divider()
            if let message = error ?? mixer.historyError {
                Text(message).foregroundStyle(.orange).padding(.top, 8)
            }
            historyPanes
            Divider()
            HStack {
                Label("Last 24 hours on this Mac", systemImage: "clock")
                Spacer()
                Text("Levels only · No audio saved")
            }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 22).padding(.vertical, 10)
        }
        .frame(minWidth: 690)
        .task {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .onChange(of: includeMuted) { redraw() }
        .onChange(of: mixer.focusedApp) { _, id in
            if let id, !fromLegend { jumpToLast(id) }
            fromLegend = false
        }
        .onAppear { if let id = mixer.focusedApp { jumpToLast(id) } }
        .confirmationDialog("Clear sound history for all apps?", isPresented: $confirmClear) {
            Button("Clear History", role: .destructive) {
                Task {
                    do {
                        try await mixer.clearHistory()
                        tracks = []
                        mixer.focusedApp = nil
                        buffer = HistoryBuffer()
                        timeline.follow()
                        await load()
                    } catch { self.error = error.localizedDescription }
                }
            }
        } message: { Text("This deletes saved levels. New activity will continue to appear.") }
    }

    private var historyPanes: some View {
        GeometryReader { geometry in
            let split = HistorySplit(height: geometry.size.height, fraction: listFraction)
            VStack(spacing: 0) {
                graph
                listDivider(split)
                legend.frame(height: split.listHeight(translation: listDrag))
            }
        }
        .frame(minHeight: HistorySplit.minimumHeight)
    }

    private func listDivider(_ split: HistorySplit) -> some View {
        ZStack {
            Divider()
            Capsule()
                .fill(hoveringDivider || listDrag != 0 ? Color.accentColor : Color.secondary)
                .frame(width: 40, height: 4)
        }
        .frame(height: HistorySplit.dividerHeight)
        .overlay {
            DividerInput { translation, finished in
                if finished {
                    listFraction = split.fraction(after: translation)
                    listDrag = 0
                } else {
                    listDrag = translation
                }
            }
        }
        .onHover { hoveringDivider = $0 }
        .help("Drag to resize the application list")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Application list height")
        .accessibilityValue(Text(split.fraction(after: listDrag), format: .percent.precision(.fractionLength(0))))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: listFraction = split.fraction(after: -28)
            case .decrement: listFraction = split.fraction(after: 28)
            @unknown default: break
            }
        }
    }

    private var graph: some View {
        VStack(spacing: 14) {
            controls.disabled(timeline.selection != nil)
            plot
            HStack {
                if let seconds = timeline.selectedSeconds {
                    Text(time(seconds.lowerBound) + " – " + time(seconds.upperBound))
                    Text("·  " + spanLabel(seconds.count) + "  ·  Esc to cancel")
                } else if let cursor {
                    let seconds = range.interval(cursor)
                    Text(time(seconds.lowerBound))
                    if seconds.count > 1 {
                        Text("– " + time(seconds.upperBound - 1))
                    }
                } else {
                    Text("Right-drag to zoom to a range  ·  Drag to pan  ·  Scroll or pinch to zoom")
                }
                Spacer()
                Text("Peak per \(range.step)s")
            }
            .lineLimit(1).minimumScaleFactor(0.85)
            .font(.callout).monospacedDigit().foregroundStyle(.secondary)
        }
        .padding(.horizontal, 22).padding(.vertical, 16)
        .background(.background)
    }

    private func jumpToLast(_ id: String) {
        let now = Int(Date.now.timeIntervalSince1970)
        if let last = mixer.lastSound[id], !mixer.playing.contains(id),
           Int(last) < now - duration {
            timeline.move(to: last + timeline.span / 2)
        } else { timeline.follow() }
        redraw()
    }

    private func load() async {
        let now = Int(Date.now.timeIntervalSince1970)
        let target = buffer
        let interval = target.interval(now: now)
        do {
            let batch = try await mixer.history.samples(in: interval)
            guard !Task.isCancelled, target === buffer else { return }
            target.replace(interval, with: batch)
            timeline.tick(now)
            redraw()
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    private func redraw() {
        let result = buffer.tracks(range, includeMuted: includeMuted)
        let order = Dictionary(uniqueKeysWithValues: mixer.sources.enumerated().map { ($1.id, $0) })
        let active = mixer.playing
        tracks = result.sorted {
            let left = order[$0.id] ?? Int.max
            let right = order[$1.id] ?? Int.max
            if active.contains($0.id) || active.contains($1.id) { return left < right }
            return $0.last == $1.last ? $0.id < $1.id : $0.last > $1.last
        }
        for item in tracks where palette[item.id] == nil { palette[item.id] = palette.count }
    }

    private func pan(_ fraction: Double) {
        let old = range
        timeline.pan(fraction: fraction)
        if old != range { redraw() }
    }

    private func zoom(_ seconds: Int) { resize(Double(seconds)) }

    private func resize(_ seconds: Double, anchor: Double? = nil) {
        let old = range
        timeline.zoom(to: seconds, anchor: anchor)
        if old != range { redraw() }
    }

    private func time(_ second: Int) -> String {
        Date(timeIntervalSince1970: Double(second)).formatted(date: .abbreviated, time: .standard)
    }

    private func spanLabel(_ seconds: Int) -> String {
        let units = [(seconds / 3600, "h"), (seconds / 60 % 60, "m"), (seconds % 60, "s")]
        return units.filter { $0.0 > 0 }.map { "\($0.0)\($0.1)" }.joined(separator: " ")
    }

    private var controls: some View {
        HStack(spacing: 8) {
            Button { pan(-0.5) } label: { Image(systemName: "chevron.left") }
                .accessibilityLabel("Earlier").disabled(duration == TimeRange.day)
            Button { pan(0.5) } label: { Image(systemName: "chevron.right") }
                .accessibilityLabel("Later").disabled(timeline.live)
            Button { timeline.follow(); redraw() } label: {
                Label("Live", systemImage: "circle.fill").foregroundStyle(timeline.live ? Color.teal : .secondary)
            }.help("Return to the latest activity")
            Spacer()
            Button { zoom(duration * 2) } label: { Image(systemName: "minus.magnifyingglass") }
                .accessibilityLabel("Zoom out").keyboardShortcut("-").disabled(duration == TimeRange.day)
            Slider(value: Binding(get: { -log(timeline.span) }, set: { resize(exp(-$0)) }),
                   in: -log(Double(TimeRange.day)) ... -log(Double(Timeline.minimum)))
                .frame(minWidth: 80, maxWidth: 150).accessibilityLabel("Zoom")
                .accessibilityValue(spanLabel(duration))
            Button { zoom(duration / 2) } label: { Image(systemName: "plus.magnifyingglass") }
                .accessibilityLabel("Zoom in").keyboardShortcut("=").disabled(duration == Timeline.minimum)
            Menu {
                ForEach(presets, id: \.self) { span in
                    Button(spanLabel(span)) { zoom(span) }
                }
            } label: {
                Text(spanLabel(duration)).monospacedDigit()
            }.frame(width: 132).accessibilityLabel("Time span").accessibilityValue(spanLabel(duration))
        }.buttonStyle(.bordered)
    }

    private var plot: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width - 47)
            let height = max(1, geo.size.height - 30)
            let range = timeline.range
            let scale = width / timeline.span
            // Move the entire live trace by whole display pixels. A static peak
            // then keeps the same antialiasing while the clock scrolls past it.
            let pixelRate = scale * displayScale
            let start = timeline.live
                ? (timeline.start * pixelRate).rounded() / pixelRate
                : timeline.start
            let step = Double(range.step) * scale
            let highlight = cursor
            let divisions = min(4, range.width)
            ZStack(alignment: .topLeading) {
                ForEach(0...4, id: \.self) { tick in
                    let y = height * CGFloat(tick) / 4
                    Text("\(-tick * 15)").frame(width: 29, alignment: .trailing).offset(y: y - 7)
                    Rectangle().fill(.secondary.opacity(0.18)).frame(width: width, height: 1)
                        .offset(x: 40, y: y)
                }
                ForEach(0...divisions, id: \.self) { tick in
                    let second = range.start + tick * range.width / divisions
                    let label = Date(timeIntervalSince1970: Double(second))
                    let x = 40 + width * CGFloat(tick) / CGFloat(divisions)
                    Rectangle().fill(.secondary.opacity(0.10)).frame(width: 1, height: height).offset(x: x)
                    Text(label, format: .dateTime.hour().minute().second())
                        .frame(width: 100, alignment: tick == 0 ? .leading : tick == divisions ? .trailing : .center)
                        .offset(x: x - (tick == 0 ? 0 : tick == divisions ? 100 : 50), y: height + 10)
                }
                Canvas { context, size in
                    for track in shown {
                        let tint = color(track.id)
                        var line = Path()
                        var area = Path()
                        var connected = false
                        for index in 0..<range.count {
                            guard let sample = track.points[index] else { continue }
                            let x = (Double(sample.second) + 0.5 - start) * scale
                            let y = -sample.db * height / 60
                            let point = CGPoint(x: x, y: y)
                            let hasNext = track.points[index + 1] != nil
                            if !connected {
                                let baseline = CGPoint(x: x, y: height)
                                line.move(to: hasNext ? point : baseline)
                                area.move(to: baseline)
                            }
                            line.addLine(to: point)
                            area.addLine(to: point)
                            if !hasNext {
                                area.addLine(to: CGPoint(x: x, y: height))
                                area.closeSubpath()
                            }
                            if step >= 8 || !connected || highlight == index {
                                let radius: Double = highlight == index ? 4 : 2
                                context.fill(Path(ellipseIn: CGRect(x: x - radius, y: y - radius,
                                    width: 2 * radius, height: 2 * radius)), with: .color(tint))
                            }
                            connected = hasNext
                        }
                        context.fill(area, with: .linearGradient(Gradient(colors: [tint.opacity(0.20), tint.opacity(0.025)]),
                            startPoint: .zero, endPoint: CGPoint(x: 0, y: height)))
                        context.stroke(line, with: .color(tint), lineWidth: 1.8)
                    }
                }
                .frame(width: width, height: height)
                .clipped()
                .overlay {
                    TimelineInput(zoom: { factor, anchor in
                        resize(timeline.span * factor, anchor: anchor)
                    }, pan: pan, hover: { pointer = $0 }, preview: { timeline.selection = $0 }, commit: {
                        timeline.zoomToSelection()
                        redraw()
                    })
                }
                .overlay {
                    if shown.isEmpty {
                        VStack(spacing: 10) {
                            Text("No sound in this time range").font(.body)
                            if duration < TimeRange.day {
                                Button("Show Last 24 Hours") { zoom(TimeRange.day) }
                            }
                        }
                    }
                }
                .overlay(alignment: .leading) {
                    if let selection = timeline.selection {
                        let left = selection.lowerBound * width
                        let right = selection.upperBound * width
                        Rectangle()
                            .fill(Color.accentColor.opacity(0.2))
                            .overlay(alignment: .leading) { Rectangle().fill(Color.accentColor).frame(width: 1) }
                            .overlay(alignment: .trailing) { Rectangle().fill(Color.accentColor).frame(width: 1) }
                            .frame(width: right - left)
                            .offset(x: left)
                            .allowsHitTesting(false)
                    } else if let pointer {
                        Rectangle().fill(.primary.opacity(0.45)).frame(width: 1)
                            .offset(x: pointer * width).allowsHitTesting(false)
                    }
                }
                .offset(x: 40)
            }
            .font(.caption).monospacedDigit().foregroundStyle(.secondary)
        }.frame(minHeight: 140)
    }

    private func selectedPoint(_ track: SoundTrack) -> SoundPoint? {
        if let cursor { return track.points[cursor] }
        return track.points.values.max {
            $0.db == $1.db ? $0.second < $1.second : $0.db < $1.db
        }
    }

    private var legend: some View {
        VStack(spacing: 8) {
            HStack {
                Text("Application").frame(maxWidth: .infinity, alignment: .leading)
                Text(cursor == nil ? "Time of peak" : "Time").frame(width: 200, alignment: .trailing)
                Text("Peak · dBFS").frame(width: 100, alignment: .trailing)
            }.font(.caption).foregroundStyle(.secondary)
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(tracks) { track in
                        let sample = selectedPoint(track)
                        Button {
                            fromLegend = true
                            mixer.focusedApp = mixer.focusedApp == track.id ? nil : track.id
                        } label: {
                            HStack {
                                Circle().fill(color(track.id)).frame(width: 9, height: 9)
                                Text(track.name).lineLimit(1)
                                Spacer()
                                if sample?.muted == true { Image(systemName: "speaker.slash.fill").foregroundStyle(.orange) }
                                Text(sample.map { time($0.second) } ?? "—").frame(width: 200, alignment: .trailing)
                                Text(sample.map { String(format: "%.1f", $0.db) } ?? "—")
                                    .frame(width: 100, alignment: .trailing)
                            }
                            .monospacedDigit().padding(.vertical, 5).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .opacity(mixer.focusedApp == nil || mixer.focusedApp == track.id ? 1 : 0.5)
                        .help("Click to isolate this app or show all apps")
                    }
                }
            }
        }.padding(.horizontal, 22).padding(.top, 6).padding(.bottom, 12)
    }
}

// Keep the saved proportion when the window changes size. Drag from the
// visible divider, even if a small window has clamped it to a minimum.
struct HistorySplit {
    static let dividerHeight: CGFloat = 16
    private static let minimumGraph: CGFloat = 250
    private static let minimumList: CGFloat = 135
    static let minimumHeight = minimumGraph + dividerHeight + minimumList

    private let available: CGFloat
    private let initial: CGFloat

    init(height: CGFloat, fraction: Double) {
        available = max(height, Self.minimumHeight) - Self.dividerHeight
        initial = min(available - Self.minimumGraph, max(Self.minimumList, available * fraction))
    }

    func listHeight(translation: CGFloat) -> CGFloat {
        min(available - Self.minimumGraph, max(Self.minimumList, initial - translation))
    }

    func fraction(after translation: CGFloat) -> Double {
        listHeight(translation: translation) / available
    }
}

// Measure in window coordinates because the divider moves with the mouse.
private struct DividerInput: NSViewRepresentable {
    let drag: (CGFloat, Bool) -> Void

    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) { view.drag = drag }

    final class Handle: NSView {
        var drag: ((CGFloat, Bool) -> Void)?
        private var startY: CGFloat?

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .resizeUpDown)
        }

        override func mouseDown(with event: NSEvent) {
            startY = event.locationInWindow.y
        }

        override func mouseDragged(with event: NSEvent) {
            guard let startY else { return }
            drag?(startY - event.locationInWindow.y, false)
        }

        override func mouseUp(with event: NSEvent) {
            guard let startY else { return }
            self.startY = nil
            drag?(startY - event.locationInWindow.y, true)
        }
    }
}
