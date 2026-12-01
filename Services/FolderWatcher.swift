import CoreServices
import Foundation

/// Calls back on the main queue when anything inside a set of folders
/// changes, at most about twice a second: My Skills (SPEC D90) reads its
/// folder again after the owner, or another app, edits a skill there.
/// File-system events only say that something changed, so the caller reads
/// the folder and works out what. Events never cross a link, so a caller
/// that reads through one also watches where it leads.
final class FolderWatcher {
    /// The real paths watched, in the order given.
    let paths: [String]
    private var stream: FSEventStreamRef?
    private let onChange: () -> Void

    /// Starts watching `paths` (real paths). Nil when the system won't watch them.
    init?(paths: [String], latency: TimeInterval = 0.5, onChange: @escaping () -> Void) {
        self.paths = paths
        self.onChange = onChange
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue().onChange()
        }
        guard !paths.isEmpty, let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            paths as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            latency,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot)
        ) else { return nil }
        FSEventStreamSetDispatchQueue(stream, .main)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            return nil
        }
        self.stream = stream
    }

    deinit {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}
