import AppKit
import CoreAudio

struct AudioClient: Equatable, Sendable {
    let object: AudioObjectID
    let pid: pid_t
    let bundle: String
    let playing: Bool
}

enum ProcessList {
    static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        .init(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    static func number(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32 {
        var key = address(selector)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout.size(ofValue: value))
        guard AudioObjectGetPropertyData(id, &key, 0, nil, &size, &value) == noErr else { return 0 }
        return value
    }

    static func bundle(_ id: AudioObjectID) -> String {
        var key = address(kAudioProcessPropertyBundleID)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout.size(ofValue: value))
        guard AudioObjectGetPropertyData(id, &key, 0, nil, &size, &value) == noErr,
              let value else { return "" }
        return value.takeRetainedValue() as String
    }

    static func read() throws -> [AudioClient] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var key = address(kAudioHardwarePropertyProcessObjectList)
        var size: UInt32 = 0
        try check(AudioObjectGetPropertyDataSize(system, &key, 0, nil, &size))
        let stride = MemoryLayout<AudioObjectID>.stride
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / stride)
        guard !ids.isEmpty else { return [] }
        try check(AudioObjectGetPropertyData(system, &key, 0, nil, &size, &ids))
        return ids.prefix(Int(size) / stride).compactMap { id in
            let pid = pid_t(bitPattern: number(id, kAudioProcessPropertyPID))
            guard pid > 0, pid != getpid() else { return nil }
            return AudioClient(object: id, pid: pid, bundle: bundle(id),
                               playing: number(id, kAudioProcessPropertyIsRunningOutput) != 0)
        }
    }

    static func check(_ status: OSStatus) throws {
        if status != noErr { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
}

extension ProcessList {
    static func owner(of client: AudioClient, name: String?, among apps: [Source]) -> Source? {
        if client.bundle == "com.apple.WebKit.GPU", let name {
            return apps.first { name == $0.name + " Graphics and Media" }
        }
        let id = "app:" + client.bundle
        if let match = apps.first(where: { $0.id == id }) { return match }
        return apps.filter { id.hasPrefix($0.id + ".helper") }.max { $0.id.count < $1.id.count }
    }

    static func snapshot(_ clients: [AudioClient]) -> [Source] {
        var sources: [String: Source] = [:]
        var byPID: [pid_t: String] = [:]
        let running = NSWorkspace.shared.runningApplications
        for app in running where app.processIdentifier != getpid() {
            guard let name = app.localizedName, let bundle = app.bundleIdentifier,
                  app.activationPolicy == .regular ||
                  (app.activationPolicy == .accessory && app.bundleURL?.pathExtension == "app" &&
                   !bundle.hasPrefix("com.apple.") && !bundle.contains(".helper") &&
                   clients.contains(where: { $0.pid == app.processIdentifier }))
            else { continue }
            let id = "app:" + bundle
            sources[id] = Source(id: id, name: name, iconPath: app.bundleURL?.path)
            byPID[app.processIdentifier] = id
        }
        let apps = Array(sources.values)
        for client in clients {
            let app = NSRunningApplication(processIdentifier: client.pid)
            if let id = byPID[client.pid] ?? owner(of: client, name: app?.localizedName, among: apps)?.id {
                sources[id]?.processes.append(client)
                continue
            }
            // Keep system services out of the main list until they have audio.
            guard client.playing || (app?.activationPolicy == .accessory &&
                    !client.bundle.hasPrefix("com.apple.")) else { continue }
            var buffer = [CChar](repeating: 0, count: 1024)
            let count = proc_name(client.pid, &buffer, UInt32(buffer.count))
            let fallback = count > 0 ? String(decoding: buffer.prefix(Int(count)).map(UInt8.init(bitPattern:)), as: UTF8.self)
                : "Process \(client.pid)"
            let name = app?.localizedName ?? (client.bundle.isEmpty ? fallback : client.bundle)
            let id = client.bundle.isEmpty || client.bundle == "com.apple.WebKit.GPU"
                ? "process:\(client.pid):\(client.object)" : "app:" + client.bundle
            sources[id, default: Source(id: id, name: name, iconPath: app?.bundleURL?.path)].processes.append(client)
        }
        return sources.values.sorted {
            if $0.playing != $1.playing { return $0.playing }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
}

// Process and stream notifications catch playback starting between periodic scans.
final class PlaybackChanges {
    private let listener: AudioObjectPropertyListenerBlock
    private var watched: Set<AudioObjectID> = []

    init(onChange: @escaping @Sendable () -> Void) {
        listener = { _, _ in onChange() }
        var key = ProcessList.address(kAudioHardwarePropertyProcessObjectList)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &key, .main, listener)
    }

    func observe(_ objects: Set<AudioObjectID>) {
        var key = ProcessList.address(kAudioProcessPropertyIsRunningOutput)
        for id in watched.subtracting(objects) {
            AudioObjectRemovePropertyListenerBlock(id, &key, .main, listener)
        }
        for id in objects.subtracting(watched) {
            AudioObjectAddPropertyListenerBlock(id, &key, .main, listener)
        }
        watched = objects
    }

    deinit {
        observe([])
        var key = ProcessList.address(kAudioHardwarePropertyProcessObjectList)
        AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &key, .main, listener)
    }
}
