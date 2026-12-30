import SwiftUI

private struct Request: Equatable {
    let duration: Int
    let ending: Int?
    let includeMuted: Bool
}

struct HistoryView: View {
    let mixer: Mixer
    @State private var duration = 300
    @State private var fromLegend = false
    @State private var ending: Int?
    @State private var includeMuted = true
    @State private var tracks: [SoundTrack] = []
    @State private var range = TimeRange(now: Int(Date.now.timeIntervalSince1970), duration: 300)
    @State private var cursor: Int?
    @State private var error: String?
    @State private var confirmClear = false
    @State private var palette: [String: Int] = [:]
    @State private var dragEnd: Int?
    @State private var pinchDuration: Int?
    private let colors: [Color] = [.teal, .indigo, .orange, .pink, .blue, .green, .purple, .brown]
    private let presets = [15, 60, 300, 900, 3600, 21600, 86400]

    private var request: Request { Request(duration: duration, ending: ending, includeMuted: includeMuted) }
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
            VStack(spacing: 14) {
                controls
                if let message = error ?? mixer.historyError {
                    Text(message).foregroundStyle(.orange)
                }
                plot
                HStack {
                    if let cursor {
                        Text(time(range.start + cursor * range.step))
                        if range.step > 1 {
                            Text("– " + time(min(range.end - 1, range.start + (cursor + 1) * range.step - 1)))
                        }
                    } else {
                        Text("Hover to inspect  ·  Drag to move  ·  Pinch to zoom")
                    }
                    Spacer()
                    Text("Peak per \(range.step)s")
                }
                .font(.callout).monospacedDigit().foregroundStyle(.secondary)
            }
            .padding(.horizontal, 22).padding(.vertical, 16)
            .background(.background)
            Divider()
            legend
            Divider()
            HStack {
                Label("Last 24 hours on this Mac", systemImage: "clock")
                Spacer()
                Text("Levels only · No audio saved")
            }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 22).padding(.vertical, 10)
        }
        .frame(minWidth: 690, minHeight: 470)
        .task(id: request) {
            try? await Task.sleep(for: .milliseconds(50))
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(duration > 3600 ? 5 : 1))
            }
        }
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
                        ending = nil
                        await load()
                    } catch { self.error = error.localizedDescription }
                }
            }
        } message: { Text("This deletes saved levels. New activity will continue to appear.") }
    }

    private func jumpToLast(_ id: String) {
        let now = Int(Date.now.timeIntervalSince1970)
        if let last = mixer.lastSound[id], !mixer.playing.contains(id),
           Int(last) < now - duration {
            ending = Int(last) + duration / 2
        } else { ending = nil }
    }

    private func load() async {
        let next = TimeRange(now: Int(Date.now.timeIntervalSince1970), duration: duration, ending: ending)
        do {
            let result = try await mixer.history.tracks(next, includeMuted: includeMuted)
            guard !Task.isCancelled else { return }
            for item in result where palette[item.id] == nil { palette[item.id] = palette.count }
            if next.width != range.width { cursor = nil }
            range = next
            let order = Dictionary(uniqueKeysWithValues: mixer.sources.enumerated().map { ($1.id, $0) })
            tracks = result.sorted {
                let left = order[$0.id] ?? Int.max
                let right = order[$1.id] ?? Int.max
                if mixer.playing.contains($0.id) || mixer.playing.contains($1.id) { return left < right }
                return $0.last == $1.last ? $0.id < $1.id : $0.last > $1.last
            }
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    private func move(to end: Int) {
        let now = Int(Date.now.timeIntervalSince1970)
        ending = end >= now + 1 ? nil : max(now + 1 - TimeRange.day + duration, end)
    }

    private func zoom(_ seconds: Int) {
        let newWidth = max(15, min(TimeRange.day, seconds))
        if let end = ending {
            let fraction = cursor.map { Double($0) / Double(range.count) } ?? 0.5
            let newEnd = end + Int(Double(newWidth - duration) * (1 - fraction))
            ending = newEnd > Int(Date.now.timeIntervalSince1970) ? nil : newEnd
        }
        duration = newWidth
        if newWidth == TimeRange.day { ending = nil }
    }

    private func time(_ second: Int) -> String {
        Date(timeIntervalSince1970: Double(second)).formatted(date: .abbreviated, time: .standard)
    }

    private var controls: some View {
        HStack(spacing: 8) {
            Button { move(to: range.end - duration / 2) } label: { Image(systemName: "chevron.left") }
                .accessibilityLabel("Earlier").disabled(duration == TimeRange.day)
            Button { move(to: range.end + duration / 2) } label: { Image(systemName: "chevron.right") }
                .accessibilityLabel("Later").disabled(ending == nil)
            Button { ending = nil } label: {
                Label("Live", systemImage: "circle.fill").foregroundStyle(ending == nil ? Color.teal : .secondary)
            }.help("Return to the latest activity")
            Spacer()
            Button { zoom(duration * 2) } label: { Image(systemName: "minus.magnifyingglass") }
                .accessibilityLabel("Zoom out").disabled(duration == TimeRange.day)
            Picker("Time span", selection: Binding(get: { duration }, set: zoom)) {
                ForEach(presets.contains(duration) ? presets : (presets + [duration]).sorted(), id: \.self) { span in
                    Text(Duration.seconds(span).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated)))
                        .tag(span)
                }
            }.labelsHidden().frame(width: 120)
            Button { zoom(duration / 2) } label: { Image(systemName: "plus.magnifyingglass") }
                .accessibilityLabel("Zoom in").disabled(duration == 15)
        }.buttonStyle(.bordered)
    }

    private var plot: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width - 47)
            let height = max(1, geo.size.height - 30)
            let step = width / Double(range.count)
            ZStack(alignment: .topLeading) {
                ForEach(0...4, id: \.self) { tick in
                    let y = height * CGFloat(tick) / 4
                    Text("\(-tick * 15)").frame(width: 29, alignment: .trailing).offset(y: y - 7)
                    Rectangle().fill(.secondary.opacity(0.18)).frame(width: width, height: 1)
                        .offset(x: 40, y: y)
                }
                ForEach(0...4, id: \.self) { tick in
                    let second = range.start + tick * range.width / 4
                    let label = Date(timeIntervalSince1970: Double(second))
                    let x = 40 + width * CGFloat(tick) / 4
                    Rectangle().fill(.secondary.opacity(0.10)).frame(width: 1, height: height).offset(x: x)
                    Text(label, format: .dateTime.hour().minute().second())
                        .frame(width: 100, alignment: tick == 0 ? .leading : tick == 4 ? .trailing : .center)
                        .offset(x: x - (tick == 0 ? 0 : tick == 4 ? 100 : 50), y: height + 10)
                }
                Canvas { context, size in
                    for track in shown {
                        let tint = color(track.id)
                        var line = Path()
                        var area = Path()
                        var prior: CGPoint?
                        for index in 0..<range.count {
                            guard let sample = track.points[index] else { prior = nil; continue }
                            let x = (Double(index) + 0.5) * step
                            let y = -sample.db * height / 60
                            let point = CGPoint(x: x, y: y)
                            if let prior {
                                line.move(to: prior)
                                line.addLine(to: point)
                                area.move(to: CGPoint(x: prior.x, y: height))
                                area.addLine(to: prior)
                                area.addLine(to: point)
                                area.addLine(to: CGPoint(x: x, y: height))
                                area.closeSubpath()
                            } else if track.points[index + 1] == nil {
                                line.move(to: CGPoint(x: x, y: height))
                                line.addLine(to: point)
                            }
                            if step >= 8 || prior == nil || cursor == index {
                                let radius: Double = cursor == index ? 4 : 2
                                context.fill(Path(ellipseIn: CGRect(x: x - radius, y: y - radius,
                                    width: 2 * radius, height: 2 * radius)), with: .color(tint))
                            }
                            prior = point
                        }
                        context.fill(area, with: .linearGradient(Gradient(colors: [tint.opacity(0.20), tint.opacity(0.025)]),
                            startPoint: .zero, endPoint: CGPoint(x: 0, y: height)))
                        context.stroke(line, with: .color(tint), lineWidth: 1.8)
                    }
                }
                .frame(width: width, height: height)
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
                    if let cursor {
                        Rectangle().fill(.primary.opacity(0.45)).frame(width: 1)
                            .offset(x: (Double(cursor) + 0.5) * step)
                    }
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let p): cursor = min(range.count - 1, max(0, Int(p.x / step)))
                    case .ended: cursor = nil
                    }
                }
                .gesture(DragGesture().onChanged { value in
                    if dragEnd == nil { dragEnd = range.end }
                    move(to: (dragEnd ?? range.end) - Int(value.translation.width * Double(duration) / width))
                }.onEnded { _ in dragEnd = nil })
                .simultaneousGesture(MagnifyGesture().onChanged { value in
                    if pinchDuration == nil { pinchDuration = duration }
                    zoom(Int(Double(pinchDuration ?? duration) / value.magnification))
                }.onEnded { _ in pinchDuration = nil })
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
        }.padding(.horizontal, 22).padding(.vertical, 12).frame(height: 135)
    }
}
