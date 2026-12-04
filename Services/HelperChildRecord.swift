import Darwin
import Foundation

/// A file that names the helper process the app is running right now: its
/// process ID, start time, and executable. Cloudflare's helper and Tailscale
/// Serve each have their own. The tether (`HelperTether`) normally stops a
/// helper the moment the app dies; this record covers a tether that died with
/// the app, so the next launch can stop a helper that would otherwise keep an
/// address pointed at a port the app no longer holds.
struct HelperChildRecord: Sendable {
    let url: URL

    private struct Saved: Codable {
        let pid: Int32
        let startSeconds: UInt64
        let executablePath: String
    }

    /// Saves the helper that just started. The path saved is the one the
    /// system reports for the running process, which `stopLeftover` compares.
    func save(pid: Int32, executablePath: String) {
        guard let startSeconds = Self.startSeconds(ofProcess: pid),
              let data = try? JSONEncoder().encode(Saved(
                  pid: pid,
                  startSeconds: startSeconds,
                  executablePath: Self.executablePath(ofProcess: pid) ?? executablePath
              )) else {
            return
        }
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? data.write(to: url, options: .atomic)
    }

    func clear() {
        try? FileManager.default.removeItem(at: url)
    }

    /// Stops the helper a previous launch started and never stopped, then
    /// forgets it. The process must match the saved ID, start time, and
    /// executable, so an unrelated process that reused the ID is left alone,
    /// and so is a helper the owner runs themselves. Returns true when a
    /// leftover helper was signalled.
    func stopLeftover() -> Bool {
        guard let data = try? Data(contentsOf: url),
              let saved = try? JSONDecoder().decode(Saved.self, from: data) else {
            return false
        }
        clear()
        guard saved.pid != ProcessInfo.processInfo.processIdentifier,
              Self.startSeconds(ofProcess: saved.pid) == saved.startSeconds,
              Self.executablePath(ofProcess: saved.pid) == saved.executablePath else {
            return false
        }
        return kill(saved.pid, SIGTERM) == 0
    }

    static func startSeconds(ofProcess pid: Int32) -> UInt64? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return info.pbi_start_tvsec
    }

    static func executablePath(ofProcess pid: Int32) -> String? {
        var buffer = [UInt8](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)), as: UTF8.self)
    }
}
