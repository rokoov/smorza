import SmorzaKit

#if SMORZA_PRO
import SmorzaPro
#endif

/// The extension built into this copy of Smorza. Release builds carry Smorza Pro, a separate package; a build of
/// this repository alone has none and is the free app.
enum BuiltInExtension {
    @MainActor
    static func make() -> (any SmorzaExtension)? {
        #if SMORZA_PRO
        SmorzaProExtension()
        #else
        nil
        #endif
    }
}
