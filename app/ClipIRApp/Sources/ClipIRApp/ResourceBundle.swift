import Foundation

extension Bundle {
    /// The app's SwiftPM resource bundle, resolved by hand.
    ///
    /// SwiftPM's generated `Bundle.module` only looks for the resource bundle at
    /// `Bundle.main.bundleURL` (the .app root) and calls `fatalError` when it is
    /// not there. macOS codesign forbids resources at the .app root, so a
    /// packaged app must keep the bundle in `Contents/Resources` — which makes
    /// `Bundle.module` trap on launch. Resolve it from the packaged location
    /// first, then the dev / `swift run` sibling. This never traps.
    static let clipirResources: Bundle = {
        let name = "ClipIRApp_ClipIRApp.bundle"
        let bases: [URL?] = [
            Bundle.main.resourceURL,                                 // packaged: Contents/Resources
            Bundle.main.bundleURL,                                   // dev: sibling of the executable
            Bundle.main.executableURL?.deletingLastPathComponent(),
        ]
        for case let base? in bases {
            if let bundle = Bundle(url: base.appendingPathComponent(name)) {
                return bundle
            }
        }
        return .main
    }()
}
