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

    func update(_ selection: MuteSelection, visible: Bool) throws -> Reading {
        var sources = try ProcessList.snapshot()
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
        let active = visible ? sources.filter(\.playing) : []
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
    var visible = false { didSet { refresh() } }
    private let engine = Engine()
    private var refreshing = false
    private var pending = false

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
                let reading = try await engine.update(next, visible: visible)
                if changing { selection = next }
                if reading.sources != sources { sources = reading.sources }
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
