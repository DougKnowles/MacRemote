import Foundation
import Testing
@testable import MacRemote

/// Sharing on the tailnet (SPEC D93): what MacRemote reads from Tailscale,
/// and the start and stop of the serve process.
struct TailnetServiceTests {
    private static let host = "m5.tail1234.ts.net:7443"

    // MARK: tailscale status --json

    @Test func aRunningNodeWithACertificateIsReady() {
        let status = #"{"BackendState":"Running","Self":{"DNSName":"M5.tail1234.ts.net.","Online":false},"CertDomains":["m5.tail1234.ts.net"]}"#
        #expect(TailscaleAnswer.node(fromStatus: Data(status.utf8)) == .success("m5.tail1234.ts.net"))
    }

    @Test func aNodeThatIsNotRunningOrHasNoNameIsNotConnected() {
        let signedOut = #"{"BackendState":"NeedsLogin","Self":{"DNSName":""},"CertDomains":null}"#
        let nameless = #"{"BackendState":"Running","Self":{"DNSName":""},"CertDomains":[]}"#
        #expect(TailscaleAnswer.node(fromStatus: Data(signedOut.utf8)) == .failure(.notConnected))
        #expect(TailscaleAnswer.node(fromStatus: Data(nameless.utf8)) == .failure(.notConnected))
    }

    @Test func aNodeWithoutACertificateHasNoHTTPS() {
        let status = #"{"BackendState":"Running","Self":{"DNSName":"m5.tail1234.ts.net."},"CertDomains":null}"#
        #expect(TailscaleAnswer.node(fromStatus: Data(status.utf8)) == .failure(.noHTTPSCertificate))
    }

    @Test func anUnfamiliarStatusAnswerIsUnreadable() {
        #expect(TailscaleAnswer.node(fromStatus: Data("not json".utf8)) == .failure(.unreadableAnswer))
        #expect(TailscaleAnswer.node(fromStatus: Data(#"{"Self":{}}"#.utf8)) == .failure(.unreadableAnswer))
    }

    // MARK: tailscale serve status --json

    /// The shape of a Mac that serves other ports, two of them with Funnel.
    @Test func otherPortsLeaveThePortFree() {
        let serve = """
        {"TCP":{"443":{"HTTPS":true},"8443":{"HTTPS":true},"10000":{"HTTPS":true}},
         "Web":{"m5.tail1234.ts.net:443":{"Handlers":{"/mailctl":{"Proxy":"http://127.0.0.1:8790"}}},
                "m5.tail1234.ts.net:8443":{"Handlers":{"/":{"Proxy":"http://127.0.0.1:8646"}}},
                "m5.tail1234.ts.net:10000":{"Handlers":{"/":{"Proxy":"http://127.0.0.1:8647"}}}},
         "AllowFunnel":{"m5.tail1234.ts.net:8443":true,"m5.tail1234.ts.net:10000":true}}
        """
        #expect(servePort(serve) == .free)
        #expect(servePort("{}") == .free)
        #expect(servePort(#"{"Foreground":null}"#) == .free)
    }

    @Test func thePortInTheSavedConfigurationIsUsed() {
        #expect(servePort(#"{"TCP":{"7443":{"HTTPS":true}}}"#) == .used)
        #expect(servePort(#"{"Web":{"other.tail1234.ts.net:7443":{"Handlers":{}}}}"#) == .used)
    }

    @Test func aForegroundSessionOnThePortIsUsedOrProxying() {
        let elsewhere = #"{"Foreground":{"a":{"TCP":{"7443":{"HTTPS":true}},"Web":{"m5.tail1234.ts.net:7443":{"Handlers":{"/app":{"Proxy":"http://127.0.0.1:9000"}}}}}}}"#
        #expect(servePort(elsewhere) == .used)
        #expect(servePort(foreground(proxy: "http://127.0.0.1:4321/")) == .proxying("http://127.0.0.1:4321/"))
    }

    @Test func funnelOnThePortIsRefused() {
        #expect(servePort(#"{"AllowFunnel":{"m5.tail1234.ts.net:7443":true}}"#) == .funnel)
    }

    @Test func theMountIsConfirmedWithOrWithoutATrailingSlash() throws {
        let target = "http://127.0.0.1:4321"
        for proxy in ["http://127.0.0.1:4321", "http://127.0.0.1:4321/"] {
            let state = try #require(servePort(foreground(proxy: proxy)))
            #expect(TailscaleAnswer.isServing(state, target: target), "\(proxy)")
        }
        let other = try #require(servePort(foreground(proxy: "http://127.0.0.1:4322")))
        #expect(!TailscaleAnswer.isServing(other, target: target))
    }

    @Test func anUnfamiliarServeAnswerIsUnreadable() {
        #expect(servePort(#"{"TCP":[]}"#) == nil)
        #expect(servePort(#"{"Foreground":["a"]}"#) == nil)
        #expect(servePort("[]") == nil)
    }

    @Test func serveOutputNamesWhyAStartFailed() {
        #expect(TailscaleAnswer.startProblem(fromServeOutput: "error: listener already exists for port 7443") == .portInUse)
        let link = "https://login.tailscale.com/f/serve?node=n123"
        #expect(
            TailscaleAnswer.startProblem(fromServeOutput: "Serve is not enabled on your tailnet.\nTo enable, visit:\n\n         \(link)\n")
                == .serveNotEnabled(URL(string: link))
        )
    }

    // MARK: Start and stop

    /// The serve process runs until Serve shows the mount, the address is
    /// served only while it runs, and `deactivate` returns after it exited.
    @Test func sharingRunsOnceServeShowsTheMountAndStopsBeforeDeactivateReturns() async throws {
        let fake = try FakeTailscale(serve: "{}")
        defer { fake.remove() }
        let recorder = TailnetStatusRecorder()
        let service = fake.service()

        service.activate(port: 4321, onStatus: { recorder.record($0) }, onLog: { _, _ in })
        let running = await recorder.wait { if case .running = $0 { true } else { false } }

        #expect(running == .running(URL(string: "https://\(Self.host)/mcp")!))
        #expect(service.servedHost() == Self.host)
        #expect(try fake.serveStatus().contains("http://127.0.0.1:4321"))

        await service.deactivate().value

        #expect(service.servedHost() == nil)
        // The fake removes its mount when SIGTERM ends it, as Tailscale does.
        #expect(try fake.serveStatus() == "{}")
    }

    /// Switching off and straight back on: the stop, still finishing, never
    /// cancels the newer start, which runs once the old Serve has exited.
    @Test func aStopStillFinishingLeavesTheNextStartRunning() async throws {
        let fake = try FakeTailscale(serve: "{}")
        defer { fake.remove() }
        let first = TailnetStatusRecorder()
        let service = fake.service()
        service.activate(port: 4321, onStatus: { first.record($0) }, onLog: { _, _ in })
        _ = await first.wait { if case .running = $0 { true } else { false } }

        let stopping = service.deactivate()
        let second = TailnetStatusRecorder()
        service.activate(port: 4321, onStatus: { second.record($0) }, onLog: { _, _ in })
        await stopping.value

        let running = await second.wait { if case .running = $0 { true } else { false } }
        #expect(running != nil)
        #expect(service.servedHost() == Self.host)
        await service.deactivate().value
    }

    /// Anything already on port 7443 is left alone: no serve process starts.
    @Test func aPortInUseIsRefusedAndNothingStarts() async throws {
        let taken = #"{"TCP":{"7443":{"HTTPS":true}}}"#
        let fake = try FakeTailscale(serve: taken)
        defer { fake.remove() }
        let recorder = TailnetStatusRecorder()
        let service = fake.service()

        service.activate(port: 4321, onStatus: { recorder.record($0) }, onLog: { _, _ in })
        let refused = await recorder.wait { if case .unavailable = $0 { true } else { false } }
        await service.deactivate().value

        #expect(refused == .unavailable(.portInUse))
        #expect(try fake.serveStatus() == taken)
        #expect(!fake.serveWasLaunched)
    }

    /// A renamed Mac gets a new address: the minute check notices, and Serve
    /// starts again under the new name.
    @Test func aNewTailnetNameRestartsServeAtTheNewAddress() async throws {
        let fake = try FakeTailscale(serve: "{}")
        defer { fake.remove() }
        let recorder = TailnetStatusRecorder()
        let service = fake.service()

        service.activate(port: 4321, onStatus: { recorder.record($0) }, onLog: { _, _ in })
        _ = await recorder.wait { if case .running = $0 { true } else { false } }
        try fake.rename(to: "m5-renamed.tail1234.ts.net")

        let moved = URL(string: "https://m5-renamed.tail1234.ts.net:7443/mcp")!
        let restarted = await recorder.wait { $0 == .running(moved) }
        await service.deactivate().value

        #expect(restarted == .running(moved))
        #expect(recorder.contains { if case .reconnecting = $0 { true } else { false } })
    }

    private func servePort(_ json: String) -> ServePortState? {
        TailscaleAnswer.servePort(7443, host: Self.host, fromServeStatus: Data(json.utf8))
    }

    private func foreground(proxy: String) -> String {
        #"{"Foreground":{"session":{"TCP":{"7443":{"HTTPS":true}},"Web":{"m5.tail1234.ts.net:7443":{"Handlers":{"/":{"Proxy":"\#(proxy)"}}}}}}}"#
    }
}

/// A `tailscale` stand-in: `status --json` prints a ready node, `serve status
/// --json` prints a file, and a foreground `serve` writes its mount to that
/// file and removes it when SIGTERM ends it.
private struct FakeTailscale {
    let directory: URL
    let executable: URL
    private var serveFile: URL { directory.appendingPathComponent("serve.json") }
    private var launchMarker: URL { directory.appendingPathComponent("launched") }

    init(serve: String) throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacRemoteTailnetTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        executable = directory.appendingPathComponent("tailscale")
        try Data(serve.utf8).write(to: directory.appendingPathComponent("serve.json"))
        try Data("m5.tail1234.ts.net".utf8).write(to: directory.appendingPathComponent("name"))
        let script = #"""
        #!/bin/sh
        here="$(/usr/bin/dirname "$0")"
        name="$(/bin/cat "$here/name")"
        case "$1 $2" in
        "status --json")
          printf '{"BackendState":"Running","Self":{"DNSName":"%s."},"CertDomains":["%s"]}' "$name" "$name" ;;
        "serve status")
          /bin/cat "$here/serve.json" ;;
        "serve --https=7443")
          : > "$here/launched"
          trap 'printf "{}" > "$here/serve.json"; exit 0' TERM
          printf '{"Foreground":{"s":{"TCP":{"7443":{"HTTPS":true}},"Web":{"%s:7443":{"Handlers":{"/":{"Proxy":"%s"}}}}}}}' "$name" "$3" > "$here/serve.json"
          while :; do /bin/sleep 0.05; done ;;
        esac
        """#
        try Data(script.utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
    }

    func service() -> TailnetService {
        let path = executable.path
        var timing = TailnetService.Timing()
        timing.confirmInterval = .milliseconds(50)
        timing.checkInterval = .seconds(1)
        return TailnetService(
            locateCommand: { path },
            childRecord: HelperChildRecord(url: directory.appendingPathComponent("tailnet-helper.json")),
            timing: timing
        )
    }

    func serveStatus() throws -> String {
        try String(contentsOf: serveFile, encoding: .utf8)
    }

    /// What `tailscale status` reports as this Mac's name from now on.
    func rename(to name: String) throws {
        try Data(name.utf8).write(to: directory.appendingPathComponent("name"))
    }

    var serveWasLaunched: Bool {
        FileManager.default.fileExists(atPath: launchMarker.path)
    }

    func remove() {
        try? FileManager.default.removeItem(at: directory)
    }
}

private final class TailnetStatusRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var statuses: [TailnetStatus] = []

    func record(_ status: TailnetStatus) {
        lock.withLock { statuses.append(status) }
    }

    func contains(where match: (TailnetStatus) -> Bool) -> Bool {
        lock.withLock { statuses.contains(where: match) }
    }

    /// The first status that matches, waiting up to ten seconds.
    func wait(for match: (TailnetStatus) -> Bool) async -> TailnetStatus? {
        for _ in 0..<200 {
            if let found = lock.withLock({ statuses.first(where: match) }) {
                return found
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return nil
    }
}
