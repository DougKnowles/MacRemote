import Foundation

/// Resource-bundle lookup for the Xcode app and its tests.
///
/// SwiftPM generates this accessor while compiling the executable. The Xcode
/// project compiles the same sources itself, so it supplies the accessor here.
/// `Package.swift` excludes `Xcode/` and keeps generating its own copy for
/// `swift build` and `swift test`.
///
/// `script/build_and_run.sh` and `script/package_release.sh` install the bundle
/// at `Contents/Resources/MacRemote_MacRemote.bundle`. SwiftPM's executable
/// accessor looks beside `Bundle.main` and at a compile-time `.build` path, so
/// a copy that has left the build directory can miss that bundle. This lookup
/// tries the installed location first.
extension Bundle {
    static let module: Bundle = {
        let bundleName = "MacRemote_MacRemote"
        let bundleFile = bundleName + ".bundle"
        var candidates: [URL] = []

        #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        if let override = environment["PACKAGE_RESOURCE_BUNDLE_URL"]
            ?? environment["PACKAGE_RESOURCE_BUNDLE_PATH"] {
            let url = URL(fileURLWithPath: override)
            candidates.append(url)
            candidates.append(url.appendingPathComponent(bundleFile))
        }
        #endif

        if let resources = Bundle.main.resourceURL {
            candidates.append(resources.appendingPathComponent(bundleFile))
        }
        candidates.append(Bundle.main.bundleURL.appendingPathComponent(bundleFile))

        let codeBundle = Bundle(for: BundleToken.self)
        if let resources = codeBundle.resourceURL {
            candidates.append(resources.appendingPathComponent(bundleFile))
        }
        candidates.append(codeBundle.bundleURL.appendingPathComponent(bundleFile))

        for candidate in candidates {
            if let bundle = Bundle(url: candidate), bundle.bundleURL.lastPathComponent == bundleFile {
                return bundle
            }
        }

        let tried = candidates.map(\.path).joined(separator: "\n")
        Swift.fatalError("could not load resource bundle \(bundleName)\n\(tried)")
    }()
}

private final class BundleToken: NSObject {}
