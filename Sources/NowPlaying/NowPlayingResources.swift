import Foundation

/// Use this instead of `Bundle.module`, which does not look inside `Contents/Resources` of the app and
/// writes the path of the build folder into the binary.
public enum NowPlayingResources {
    private final class Token {}

    public static let bundle: Bundle = {
        let code = Bundle(for: Token.self).bundleURL
        // In the app; next to a bare executable; next to the test bundle.
        let folders = [Bundle.main.resourceURL, code, code.deletingLastPathComponent()]
        return folders.lazy
            .compactMap { $0?.appendingPathComponent("FaceB_NowPlaying.bundle") }
            .compactMap(Bundle.init(url:))
            .first ?? .main
    }()

    public static var directory: URL {
        bundle.bundleURL.appendingPathComponent("Resources", isDirectory: true)
    }
}
