import CoreAudio
import Foundation

/// The aggregate devices the mixer plays through: a real output device as clock and output, plus
/// one process tap as an input. Private means only this process sees them, and macOS removes them
/// when it exits.
enum PrivateAggregateDevice {
    /// Every UID starts with this, so the output list can leave the mixer's own devices out.
    static let uidPrefix = "com.rokoov.smorza.route."
    /// Frames per IO cycle. A route delays its app by about two cycles plus the device's safety
    /// offsets: 12 ms at 256 frames and 48 kHz, against 23 ms at the usual 512. Measured on an M4
    /// MacBook Air, a route costs about 1.1% of a core in coreaudiod either way.
    static let bufferFrames: UInt32 = 256

    /// The first of `outputDeviceUIDs` is the clock; the others follow it through drift compensation.
    static func make(name: String, outputDeviceUIDs: [String], tapUUID: UUID) throws -> AudioObjectID {
        guard let mainUID = outputDeviceUIDs.first else {
            throw CoreAudioError(operation: "Creating \(name)", status: kAudioHardwareBadDeviceError)
        }
        let subDevices: [[String: Any]] = outputDeviceUIDs.enumerated().map { index, uid in
            index == 0
                ? [kAudioSubDeviceUIDKey: uid] : [kAudioSubDeviceUIDKey: uid, kAudioSubDeviceDriftCompensationKey: 1]
        }
        let composition: [String: Any] = [
            kAudioAggregateDeviceNameKey: name,
            kAudioAggregateDeviceUIDKey: uidPrefix + UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: mainUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceSubDeviceListKey: subDevices,
            kAudioAggregateDeviceTapListKey: [
                [kAudioSubTapUIDKey: tapUUID.uuidString, kAudioSubTapDriftCompensationKey: true]
            ],
        ]
        var deviceID = AudioObjectID.unknown
        try check(AudioHardwareCreateAggregateDevice(composition as CFDictionary, &deviceID), "Creating \(name)")
        var frames = bufferFrames
        var address = AudioObjectPropertyAddress(kAudioDevicePropertyBufferFrameSize)
        let size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectSetPropertyData(deviceID, &address, 0, nil, size, &frames)
        if status != noErr {
            // The route still works at the device's own buffer size, only later.
            log.error(
                "Could not set the buffer size: \(fourCharacterCode(UInt32(bitPattern: status)), privacy: .public)"
            )
        }
        return deviceID
    }

    /// Where the tap's stream sits among the aggregate device's input streams: last, after any inputs
    /// of the output device (a headset microphone). Counted on the aggregate itself, because an output
    /// device that is an aggregate does not pass all of its inputs on.
    static func tapStreamIndex(of aggregateID: AudioObjectID) throws -> Int {
        let taps = (try? aggregateID.readObjectIDs(kAudioAggregateDevicePropertySubTapList)) ?? []
        let inputs = aggregateID.streamCount(scope: kAudioObjectPropertyScopeInput)
        guard !taps.isEmpty, inputs > 0 else {
            throw CoreAudioError(operation: "Finding the tap's stream", status: kAudioHardwareUnspecifiedError)
        }
        return inputs - 1
    }

    /// How many output streams each of the aggregate's devices brings, in the order the IO callback gets them, or
    /// nothing when they do not add up to the aggregate's own, so the renderer treats them as one device.
    static func outputStreamCounts(of aggregateID: AudioObjectID) -> [Int] {
        let subDevices = (try? aggregateID.readObjectIDs(kAudioAggregateDevicePropertyActiveSubDeviceList)) ?? []
        let counts = subDevices.map { $0.streamCount(scope: kAudioObjectPropertyScopeOutput) }
        guard counts.reduce(0, +) == aggregateID.streamCount(scope: kAudioObjectPropertyScopeOutput) else {
            log.error("The route's devices bring \(counts) output streams, which does not add up")
            return []
        }
        return counts
    }

    /// Marks the output device's own input streams (a headset microphone) unused for one IO
    /// callback. They come before the tap's stream, and leaving them on would open the microphone
    /// or drop Bluetooth headphones to call quality.
    static func ignoreInputStreams(_ count: Int, of deviceID: AudioObjectID, procID: AudioDeviceIOProcID) {
        guard count > 0 else { return }
        let streamCount = count + 1
        let flagsOffset = MemoryLayout<AudioHardwareIOProcStreamUsage>.offset(of: \.mStreamIsOn) ?? 12
        let size = flagsOffset + streamCount * MemoryLayout<UInt32>.size
        let storage = UnsafeMutableRawPointer.allocate(
            byteCount: size,
            alignment: MemoryLayout<AudioHardwareIOProcStreamUsage>.alignment
        )
        defer { storage.deallocate() }

        let usage = storage.bindMemory(to: AudioHardwareIOProcStreamUsage.self, capacity: 1)
        usage.pointee.mIOProc = unsafeBitCast(procID, to: UnsafeMutableRawPointer.self)
        usage.pointee.mNumberStreams = UInt32(streamCount)
        let flags = (storage + flagsOffset).bindMemory(to: UInt32.self, capacity: streamCount)
        for index in 0..<streamCount {
            flags[index] = index < count ? 0 : 1
        }

        var address = AudioObjectPropertyAddress(
            kAudioDevicePropertyIOProcStreamUsage,
            scope: kAudioObjectPropertyScopeInput
        )
        let status = AudioObjectSetPropertyData(deviceID, &address, 0, nil, UInt32(size), storage)
        if status != noErr {
            let code = fourCharacterCode(UInt32(bitPattern: status))
            log.error("Could not mark device inputs unused: \(code, privacy: .public)")
        }
    }
}
