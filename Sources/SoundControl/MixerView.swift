import SwiftUI

private enum Filter: String, CaseIterable {
    case all = "All", active = "Playing", muted = "Muted"
}

struct MixerView: View {
    let mixer: Mixer
    @State private var query = ""
    @State private var filter = Filter.all
    @FocusState private var searching: Bool

    private var filtered: [Source] {
        mixer.sources.filter { source in
            (query.isEmpty || source.name.localizedCaseInsensitiveContains(query)) &&
            (filter == .all || (filter == .active ? source.playing : mixer.selection.muted(source.id)))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            HStack(spacing: 14) {
                Picker("Show", selection: $filter) {
                    ForEach(Filter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden().pickerStyle(.segmented).frame(width: 235)
                Spacer()
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search apps", text: $query).textFieldStyle(.plain).focused($searching)
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, 10).frame(maxWidth: 220, minHeight: 28)
                .background(.quaternary.opacity(0.65), in: Capsule())
            }
            .padding(.horizontal, 22).padding(.bottom, 16)

            if let warning = mixer.warning {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(warning).font(.callout)
                    Spacer()
                    Button("Settings") { openPrivacy() }
                    Button("Retry") { mixer.retry() }
                }.padding(12).background(.orange.opacity(0.1))
            }
            Divider()
            HStack(spacing: 12) {
                Text("Application").frame(maxWidth: .infinity, alignment: .leading)
                Text("Peak level · dBFS").frame(width: 210, alignment: .leading)
                Text("Mute").frame(width: 56)
            }
            .font(.caption.weight(.medium)).foregroundStyle(.secondary)
            .padding(.horizontal, 24).padding(.vertical, 9)
            Divider()
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(filtered) { source in
                        SourceRow(source: source, peak: mixer.peaks[source.id],
                                  muted: mixer.selection.muted(source.id), all: mixer.selection.all) {
                            mixer.toggle(source.id)
                        }
                        .disabled(mixer.busy)
                        Divider().padding(.leading, 70)
                    }
                }
            }
            .background(.background)
            .overlay {
                if filtered.isEmpty {
                    ContentUnavailableView(query.isEmpty ? (filter == .muted ? "No muted apps" :
                        filter == .active ? "No apps playing" : "No running apps") : "No matching apps",
                        systemImage: query.isEmpty ? "waveform" : "magnifyingglass")
                }
            }
            Divider()
            HStack {
                Text("\(mixer.sources.count) apps  ·  \(mixer.sources.filter { mixer.selection.muted($0.id) }.count) muted")
                    .foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                Button("Clear All Mutes") { mixer.clear() }
                    .disabled(mixer.busy || mixer.selection == MuteSelection())
                Button { openPrivacy() } label: { Image(systemName: "hand.raised") }
                    .help("System Audio Recording settings").accessibilityLabel("Audio privacy settings")
            }
            .font(.callout).padding(.horizontal, 20).padding(.vertical, 12)
        }
        .frame(minWidth: 545, minHeight: 410)
        .background(Button("Find") { searching = true }.keyboardShortcut("f").hidden())
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: mixer.selection.all ? "speaker.slash.fill" : "waveform")
                .font(.system(size: 21, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background((mixer.selection.all ? Color.orange : Color.indigo).gradient,
                            in: RoundedRectangle(cornerRadius: 13))
            VStack(alignment: .leading, spacing: 4) {
                Text(mixer.selection.all ? "Mute All is on" : "App audio").font(.title2.bold())
                Text(mixer.selection.all ? "Uncheck apps to let them play." :
                        "Check any apps you want to mute.")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("Mute All", isOn: Binding(get: { mixer.selection.all }, set: { _ in mixer.toggleAll() }))
                .toggleStyle(.switch).tint(.orange).font(.headline).disabled(mixer.busy)
        }
        .padding(.horizontal, 22).padding(.vertical, 18)
    }

    private func openPrivacy() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
}

private struct SourceRow: View {
    let source: Source
    let peak: Peak?
    let muted: Bool
    let all: Bool
    let toggle: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 10) {
                if let path = source.iconPath {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 36, height: 36)
                } else {
                    Image(systemName: "waveform.circle.fill").font(.title).foregroundStyle(.secondary).frame(width: 36)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(source.name).font(.body.weight(.medium)).lineLimit(1).help(source.name)
                    Text(muted ? "Muted" : all ? "Allowed" : source.playing ? "Playing" : "Idle")
                        .font(.caption).foregroundStyle(muted ? Color.orange : all || source.playing ? .teal : .secondary)
                }
                Spacer(minLength: 0)
            }.frame(maxWidth: .infinity)
            Meter(peak: peak, muted: muted).frame(width: 210)
            Toggle("Mute \(source.name)", isOn: Binding(get: { muted }, set: { _ in toggle() }))
                .toggleStyle(.checkbox).labelsHidden().tint(.orange).frame(width: 56)
        }
        .padding(.horizontal, 24).frame(height: 58)
        .background(hovering ? Color.primary.opacity(0.045) : .clear)
        .onHover { hovering = $0 }
    }
}

private struct Meter: View {
    let peak: Peak?
    let muted: Bool
    @State private var level: Float = -60

    var body: some View {
        HStack(spacing: 8) {
            Canvas { context, size in
                let step = size.width / 32
                for index in 0..<32 {
                    let rect = CGRect(x: CGFloat(index) * step, y: 0, width: step - 1.5, height: size.height)
                    let lit = (level + 60) * 32 > Float(index * 60)
                    let color: Color = muted ? .orange : index > 29 ? .red : index > 25 ? .yellow : .teal
                    context.fill(Path(roundedRect: rect, cornerRadius: 1.2),
                                 with: .color(lit ? color : .secondary.opacity(0.18)))
                }
            }.frame(height: 13)
            Text(level <= -60 ? "—" : String(format: "%.1f", level))
                .font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                .frame(width: 42, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
        .help("Peak signal before muting, in decibels relative to full scale")
        .task(id: peak.map(ObjectIdentifier.init)) {
            level = -60
            guard let peak else { return }
            while !Task.isCancelled {
                let db = 20 * log10f(max(0.001, peak.drain()))
                level = max(db, level - 3, -60)
                try? await Task.sleep(for: .milliseconds(65))
            }
        }
    }
}
