import Accelerate
import CoreAudio
import Foundation
import Synchronization

// Only an atomic peak crosses from the Core Audio callback to the meter.
final class Peak: Sendable {
    private let bits = Atomic<UInt32>(0)
    // Meter views can disappear or drain independently of history sampling.
    private let historyBits = Atomic<UInt32>(0)

    func accumulate(_ samples: UnsafePointer<Float>, count: Int) {
        guard count > 0 else { return }
        var maximum: Float = 0
        vDSP_maxmgv(samples, 1, &maximum, vDSP_Length(count))
        if maximum.isFinite {
            bits.max(maximum.bitPattern, ordering: .relaxed)
            historyBits.max(maximum.bitPattern, ordering: .relaxed)
        }
    }

    func drainHistory() -> Float {
        Float(bitPattern: historyBits.exchange(0, ordering: .relaxed))
    }

    func drain() -> Float {
        Float(bitPattern: bits.exchange(0, ordering: .relaxed))
    }
}

final class CoreAudioTap {
    private var tap: AudioObjectID = 0
    private var device: AudioObjectID = 0
    private var io: AudioDeviceIOProcID?
    let peak = Peak()

    init(route: Route) throws {
        let desc = route.global ? CATapDescription(stereoGlobalTapButExcludeProcesses: route.objects)
                                : CATapDescription(stereoMixdownOfProcesses: route.objects)
        desc.name = "Application Sound Control • Mute"
        desc.isPrivate = true
        desc.muteBehavior = .mutedWhenTapped
        // Explicit bundle IDs cover idle apps that have no audio object yet.
        desc.bundleIDs = route.bundles
        try start(desc, metering: false)
    }

    init(metering objects: [AudioObjectID]) throws {
        let desc = CATapDescription(stereoMixdownOfProcesses: objects)
        desc.name = "Application Sound Control • Level"
        desc.isPrivate = true
        desc.muteBehavior = .unmuted
        try start(desc, metering: true)
    }

    private func start(_ desc: CATapDescription, metering: Bool) throws {
        try ProcessList.check(AudioHardwareCreateProcessTap(desc, &tap))
        let configuration: [String: Any] = [
            kAudioAggregateDeviceNameKey: desc.name,
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: desc.uuid.uuidString]]
        ]
        try ProcessList.check(AudioHardwareCreateAggregateDevice(configuration as CFDictionary, &device))
        let peak = self.peak
        try ProcessList.check(AudioDeviceCreateIOProcIDWithBlock(&io, device, nil) { _, input, _, _, _ in
            guard metering else { return }
            for buffer in UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)) {
                if let data = buffer.mData {
                    peak.accumulate(data.assumingMemoryBound(to: Float.self),
                                    count: Int(buffer.mDataByteSize) / MemoryLayout<Float>.size)
                }
            }
        })
        guard let io else { throw CocoaError(.coderInvalidValue) }
        try ProcessList.check(AudioDeviceStart(device, io))
    }

    deinit {
        if let io {
            AudioDeviceStop(device, io)
            AudioDeviceDestroyIOProcID(device, io)
        }
        if device != 0 { AudioHardwareDestroyAggregateDevice(device) }
        if tap != 0 { AudioHardwareDestroyProcessTap(tap) }
    }
}
