import Foundation
import CoreAudio

struct MuteSelection: Equatable {
    private(set) var all = false
    private(set) var individual: Set<String> = []
    private(set) var exceptions: Set<String> = []

    var targets: Set<String> { all ? exceptions : individual }

    func muted(_ id: String) -> Bool {
        all ? !exceptions.contains(id) : individual.contains(id)
    }

    mutating func toggleAll() {
        all.toggle()
        exceptions.removeAll()
    }

    mutating func toggle(_ id: String) {
        if all { exceptions.formSymmetricDifference([id]) }
        else { individual.formSymmetricDifference([id]) }
    }
}

struct Source: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let iconPath: String?
    var processes: [AudioClient] = []
    var playing: Bool { processes.contains(where: \.playing) }

    // Only use globally unique app IDs for future clients. A WebKit GPU
    // service can represent many unrelated apps, so match those by object.
    var bundleIDs: Set<String> {
        guard id.hasPrefix("app:") else { return [] }
        let bundle = String(id.dropFirst(4))
        let helpers = processes.map(\.bundle).filter { $0.hasPrefix(bundle + ".helper") }
        return Set(helpers).union([bundle])
    }
}

struct Route: Equatable, Sendable {
    let global: Bool
    let objects: [AudioObjectID]
    let bundles: [String]

    init?(selection: MuteSelection, sources: [Source]) {
        let selected = sources.filter { selection.targets.contains($0.id) }
        global = selection.all
        objects = selected.flatMap(\.processes).map(\.object).sorted()
        bundles = Set(selected.flatMap(\.bundleIDs)).sorted()
        if !global && objects.isEmpty && bundles.isEmpty { return nil }
    }
}
