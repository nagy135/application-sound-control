import SwiftUI

struct HistoryView: View {
    let mixer: Mixer
    @Bindable var session: HistorySession
    @Environment(\.displayScale) private var displayScale
    @State private var buffer = HistoryBuffer()
    @State private var topTrack: String?
    @State private var tracks: [SoundTrack] = []
    @AppStorage("historyListFraction") private var listFraction = 0.46
    @State private var listDrag: CGFloat = 0
    @State private var hoveringDivider = false
    @State private var pointer: Double?
    private var duration: Int { session.timeline.duration }
    private var range: TimeRange { session.timeline.range }
    private var cursor: Int? {
        session.timeline.selection == nil ? pointer.map { session.timeline.bucket(at: $0) } : nil
    }
    @State private var error: String?
    @State private var confirmClear = false
    @State private var palette: [String: Int] = [:]
    private let colors: [Color] = [.teal, .indigo, .orange, .pink, .blue, .green, .purple, .brown]
    private let presets = [1, 5, 15, 60, 300, 900, 3600, 21600, 86400]

    private var shown: [SoundTrack] { tracks.filter { session.focusedApp == nil || $0.id == session.focusedApp } }
    private func color(_ id: String) -> Color { colors[(palette[id] ?? 0) % colors.count] }
    private var focusName: String? {
        guard let id = session.focusedApp else { return nil }
        return tracks.first { $0.id == id }?.name ?? mixer.sources.first { $0.id == id }?.name ?? "Selected app"
    }

    var body: some View {
        if session.isPresented {
            ZStack {
                Color.black.opacity(0.28)
                    .onTapGesture { session.close() }
                    .accessibilityHidden(true)
                GeometryReader { geometry in
                    panel(compact: geometry.size.height < 520)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.background)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .shadow(color: .black.opacity(0.22), radius: 12, y: 4)
                }
                .padding(12)
            }
        }
    }

    private func panel(compact: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Sound History").font(.title2.bold())
                    HStack(spacing: 4) {
                        Text(focusName ?? "All apps").lineLimit(1)
                        Text("· dBFS").fixedSize()
                    }.foregroundStyle(.secondary)
                }
                if focusName != nil {
                    Button("All Apps") { session.focusedApp = nil }
                }
                Spacer()
                Toggle("Include muted", isOn: $session.includeMuted)
                Button { confirmClear = true } label: { Image(systemName: "trash") }
                    .help("Clear 24-hour history").accessibilityLabel("Clear history")
                Button(action: session.close) {
                    Image(systemName: "xmark.circle.fill").font(.title)
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // The plot handles Escape itself while selecting a range.
                .keyboardShortcut(session.timeline.selection == nil ? .cancelAction : nil)
                .help("Close History (Esc)").accessibilityLabel("Close History")
            }
            .padding(.horizontal, 18).padding(.vertical, compact ? 10 : 14)
            Divider()
            if let message = error ?? mixer.historyError {
                Text(message).foregroundStyle(.orange).lineLimit(compact ? 1 : 2)
                    .help(message).padding(.horizontal, 18).padding(.top, 8)
            }
            historyPanes
            if !compact {
                Divider()
                HStack {
                    Label("Last 24 hours on this Mac", systemImage: "clock")
                    Spacer()
                    Text("Levels only · No audio saved")
                }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 22).padding(.vertical, 10)
            }
        }
        .onDisappear {
            pointer = nil
            listDrag = 0
            hoveringDivider = false
            confirmClear = false
        }
        .task {
            redraw()
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .onChange(of: session.includeMuted) { redraw() }
        .confirmationDialog("Clear sound history for all apps?", isPresented: $confirmClear) {
            Button("Clear History", role: .destructive) {
                Task {
                    do {
                        try await mixer.clearHistory()
                        tracks = []
                        session.focusedApp = nil
                        buffer = HistoryBuffer()
                        session.timeline.follow()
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
        VStack(spacing: 10) {
            controls.disabled(session.timeline.selection != nil)
            plot
            HStack {
                if let seconds = session.timeline.selectedSeconds {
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
        .padding(.horizontal, 18).padding(.vertical, 12)
        .background(.background)
    }

    private func load() async {
        let now = Int(Date.now.timeIntervalSince1970)
        let target = buffer
        let interval = target.interval(now: now)
        do {
            let batch = try await mixer.history.samples(in: interval)
            guard !Task.isCancelled, target === buffer else { return }
            target.replace(interval, with: batch)
            session.timeline.tick(now)
            redraw()
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    private func redraw() {
        let result = buffer.tracks(range, includeMuted: session.includeMuted)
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
        session.timeline.pan(fraction: fraction)
        if old != range { redraw() }
    }

    private func zoom(_ seconds: Int) { resize(Double(seconds)) }

    private func resize(_ seconds: Double, anchor: Double? = nil) {
        let old = range
        session.timeline.zoom(to: seconds, anchor: anchor)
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
                .accessibilityLabel("Later").disabled(session.timeline.live)
            Button { session.timeline.follow(); redraw() } label: {
                Label("Live", systemImage: "circle.fill").foregroundStyle(session.timeline.live ? Color.teal : .secondary)
            }.help("Return to the latest activity")
            Spacer()
            Button { zoom(duration * 2) } label: { Image(systemName: "minus.magnifyingglass") }
                .accessibilityLabel("Zoom out").keyboardShortcut("-").disabled(duration == TimeRange.day)
            Slider(value: Binding(get: { -log(session.timeline.span) }, set: { resize(exp(-$0)) }),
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
            }.frame(width: 116).accessibilityLabel("Time span").accessibilityValue(spanLabel(duration))
        }.buttonStyle(.bordered)
    }

    private var plot: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width - 47)
            let height = max(1, geo.size.height - 30)
            let range = session.timeline.range
            let scale = width / session.timeline.span
            // Move the entire live trace by whole display pixels. A static peak
            // then keeps the same antialiasing while the clock scrolls past it.
            let pixelRate = scale * displayScale
            let start = session.timeline.live
                ? (session.timeline.start * pixelRate).rounded() / pixelRate
                : session.timeline.start
            let step = Double(range.step) * scale
            let highlight = cursor
            let divisions = min(width < 550 ? 3 : 4, range.width)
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
                        resize(session.timeline.span * factor, anchor: anchor)
                    }, pan: pan, hover: { pointer = $0 }, preview: { session.timeline.selection = $0 }, commit: {
                        session.timeline.zoomToSelection()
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
                    if let selection = session.timeline.selection {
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
        }.frame(minHeight: 76)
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
                            session.focusedApp = session.focusedApp == track.id ? nil : track.id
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
                        .opacity(session.focusedApp == nil || session.focusedApp == track.id ? 1 : 0.5)
                        .help("Click to isolate this app or show all apps")
                    }
                }
                .scrollTargetLayout()
            }
            .scrollPosition(id: $topTrack)
        }.padding(.horizontal, 22).padding(.top, 6).padding(.bottom, 12)
    }
}

// Keep the saved proportion when the window changes size. Drag from the
// visible divider, even if a small window has clamped it to a minimum.
struct HistorySplit {
    static let dividerHeight: CGFloat = 16
    private static let compactGraph: CGFloat = 184
    private static let compactList: CGFloat = 84
    static let minimumHeight = compactGraph + dividerHeight + compactList

    private let minimumGraph: CGFloat
    private let minimumList: CGFloat

    private let available: CGFloat
    private let initial: CGFloat

    init(height: CGFloat, fraction: Double) {
        available = max(height, Self.minimumHeight) - Self.dividerHeight
        // Make room for both panes even at the mixer's smallest window size.
        minimumGraph = min(250, max(Self.compactGraph, available * 0.55))
        minimumList = min(135, max(Self.compactList, available * 0.28))
        initial = min(available - minimumGraph, max(minimumList, available * fraction))
    }

    func listHeight(translation: CGFloat) -> CGFloat {
        min(available - minimumGraph, max(minimumList, initial - translation))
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
