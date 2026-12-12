/// Changes one app's sound on its way through Smorza.
///
/// Made on the main thread when Smorza builds the app's route, and released there once the route has stopped.
public protocol AudioProcessor: AnyObject {
    /// Interleaved samples, changed in place before Smorza applies the app's volume and its limiter. Runs on the
    /// real-time IO thread: no allocation, locks, Objective-C, logging or collections that grow.
    func process(_ samples: UnsafeMutablePointer<Float>, frameCount: Int, channelCount: Int)
}
