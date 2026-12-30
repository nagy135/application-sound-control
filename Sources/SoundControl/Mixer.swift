import AppKit
import CoreAudio
import Observation

struct Reading: Sendable {
    let sources: [Source]
    let peaks: [String: Peak]
    let warning: String?
}

// Keep device creation, disposal and process queries off the UI thread.
actor Engine {
    private var applied: Route?
    private var silencer: CoreAudioTap?
    private var meters: [String: (objects: [AudioObjectID], tap: CoreAudioTap)] = [:]
    private var previous: [Source] = []

    private var changes: PlaybackChanges?

    func listen(_ onChange: @escaping @Sendable () -> Void) {
        changes = PlaybackChanges(onChange: onChange)
    }

    func update(_ selection: MuteSelection) throws -> Reading {
        let clients = try ProcessList.read()
        changes?.observe(Set(clients.map(\.object)))
        var sources = ProcessList.snapshot(clients)
        // Keep a background process selectable between short bursts of audio.
        for var old in previous where !sources.contains(where: { $0.id == old.id }) {
            old.processes = old.processes.compactMap { client in
                guard ProcessList.number(client.object, kAudioProcessPropertyPID) == UInt32(client.pid)
                else { return nil }
                return AudioClient(object: client.object, pid: client.pid, bundle: client.bundle, playing: false)
            }
            if !old.processes.isEmpty { sources.append(old) }
        }
        previous = sources
        let route = Route(selection: selection, sources: sources)
        if route != applied {
            // Start the replacement before releasing the old tap. A failed
            // replacement leaves the last working selection intact.
            silencer = try route.map(CoreAudioTap.init(route:))
            applied = route
        }
        let active = sources.filter(\.playing)
        meters = meters.filter { id, _ in active.contains(where: { $0.id == id }) }
        var warning: String?
        for source in active {
            let objects = source.processes.filter(\.playing).map(\.object).sorted()
            guard meters[source.id]?.objects != objects else { continue }
            do {
                meters[source.id] = (objects, try CoreAudioTap(metering: objects))
            } catch {
                meters[source.id] = nil
                warning = "Level unavailable for \(source.name) (\((error as NSError).code)). Check System Audio Recording access."
            }
        }
        return Reading(sources: sources, peaks: meters.mapValues { $0.tap.peak }, warning: warning)
    }

    func reset() {
        meters.removeAll()
        applied = nil
        silencer = nil
    }
}

@MainActor @Observable
final class Mixer {
    private(set) var sources: [Source] = []
    private(set) var selection = MuteSelection()
    private(set) var warning: String?
    private(set) var peaks: [String: Peak] = [:]
    private(set) var busy = false
    let history: HistoryStore

    init(history: HistoryStore = HistoryStore()) {
        self.history = history
    }

    var focusedApp: String?
    private(set) var playing: Set<String> = []
    private(set) var lastSound: [String: Double] = [:]
    private(set) var historyError: String?
    @ObservationIgnored private var activity = Activity()
    @ObservationIgnored private var monitor: Task<Void, Never>?
    @ObservationIgnored private var poll: Task<Void, Never>?
    @ObservationIgnored private var pendingSamples: [String: Sample] = [:]
    @ObservationIgnored private var savedSecond = 0
    @ObservationIgnored private var generation = 0
    private let engine = Engine()
    private var refreshing = false
    private var pending = false

    func start() {
        guard monitor == nil else { return }
        poll = Task { [weak self] in
            await self?.engine.listen { [weak self] in
                Task { @MainActor in self?.refresh() }
            }
            while !Task.isCancelled {
                self?.refresh()
                try? await Task.sleep(for: .seconds(2))
            }
        }
        monitor = Task {
            let initial = generation
            do {
                let restored = try await history.recent(now: Int(Date.now.timeIntervalSince1970))
                if generation == initial {
                    activity.restore(restored)
                    lastSound = activity.last
                    sources = activity.sorted(sources)
                }
            } catch { historyError = error.localizedDescription }
            while !Task.isCancelled {
                sample()
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }

    func flush() async {
        sample()
        let batch = Array(pendingSamples.values)
        pendingSamples.removeAll()
        try? await history.save(batch, now: Int(Date.now.timeIntervalSince1970))
    }

    private func sample() {
        let now = Date.now.timeIntervalSince1970
        let second = Int(now)
        if savedSecond != second {
            let expired = activity.expire(before: now - Double(TimeRange.day))
            if expired {
                lastSound = activity.last
                sources = activity.sorted(sources)
            }
            let batch = Array(pendingSamples.values)
            pendingSamples.removeAll(keepingCapacity: true)
            savedSecond = second
            let epoch = generation
            Task {
                guard epoch == generation else { return }
                do {
                    try await history.save(batch, now: second)
                    if historyError != nil { historyError = nil }
                } catch { historyError = error.localizedDescription }
            }
        }
        var active: Set<String> = []
        for source in sources {
            guard let peak = peaks[source.id],
                  let sample = Sample(source: source, amplitude: peak.drainHistory(), time: now,
                                      muted: selection.muted(source.id)) else { continue }
            active.insert(source.id)
            let key = (sample.point.muted ? "muted:" : "open:") + source.id
            if sample.point.db > (pendingSamples[key]?.point.db ?? -60) { pendingSamples[key] = sample }
        }
        activity.update(active, at: now)
        let current = Set(activity.started.keys)
        if current != playing {
            playing = current
            lastSound = activity.last
            sources = activity.sorted(sources)
        }
    }

    func clearHistory() async throws {
        generation += 1
        pendingSamples.removeAll()
        try await history.clear()
        activity = Activity()
        playing = []
        lastSound = [:]
        sources = activity.sorted(sources)
    }

    func toggle(_ id: String) {
        var next = selection
        next.toggle(id)
        apply(next)
    }

    func toggleAll() {
        var next = selection
        next.toggleAll()
        apply(next)
    }

    func clear() { apply(MuteSelection()) }

    func refresh() {
        guard !busy, !refreshing else {
            pending = true
            return
        }
        apply(selection)
    }

    func retry() {
        Task {
            await engine.reset()
            refresh()
        }
    }

    private func apply(_ next: MuteSelection) {
        guard !busy else { return }
        let changing = next != selection
        if changing { busy = true } else { refreshing = true }
        Task {
            do {
                let reading = try await engine.update(next)
                sample()
                if changing { selection = next }
                let ordered = activity.sorted(reading.sources)
                if ordered != sources { sources = ordered }
                if !peaks.elementsEqualByIdentity(reading.peaks) { peaks = reading.peaks }
                if warning != reading.warning { warning = reading.warning }
            } catch {
                warning = "Couldn’t apply audio controls (\((error as NSError).code)). Check System Audio Recording access."
            }
            if changing { busy = false } else { refreshing = false }
            if pending && !busy && !refreshing {
                pending = false
                refresh()
            }
        }
    }
}

private extension Dictionary where Key == String, Value == Peak {
    func elementsEqualByIdentity(_ other: Self) -> Bool {
        count == other.count && allSatisfy { other[$0.key] === $0.value }
    }
}
