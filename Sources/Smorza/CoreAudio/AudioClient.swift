import CoreAudio

/// A process connected to the audio system.
struct AudioClient: Equatable {
    let objectID: AudioObjectID
    let pid: pid_t
    let bundleID: String?
    var isPlaying: Bool
    /// Recording from an input device, a microphone in a call.
    var isUsingInput = false
}
