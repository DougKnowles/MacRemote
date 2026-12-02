import Foundation

/// Persists Always Allow grants by stable OAuth trust identity and the exact
/// security contract of a tool. OAuth client IDs and bearer-token state are not
/// accepted by the v2 grant API, so reconnects and token rotation are inert.
/// A tool that `refusesAlwaysAllow` (SPEC D90) gets no grant from any write
/// here and matches none on any read, so every surface built on the store
/// sees it as asking every time.
final class ClientToolPermissionStore: @unchecked Sendable {
    private static let storageKey = "MacRemote.clientToolPermissions.v2"

    private struct Grant: Codable, Hashable, Sendable {
        let toolID: String
        let fingerprint: String
    }

    private struct PersistedState: Codable, Sendable {
        let version: Int
        let grantsByClientTrustID: [String: [Grant]]
    }

    private let lock = NSLock()
    private let userDefaults: UserDefaults
    private var grantsByClientTrustID: [String: Set<Grant>]

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        self.grantsByClientTrustID = Self.load(from: userDefaults)
    }

    func isAllowed(clientTrustID: String, tool: ToolDefinition) -> Bool {
        // A tool that refuses Always Allow (SPEC D90) asks every time, even
        // if a grant for it was written somehow.
        guard !tool.refusesAlwaysAllow else { return false }
        let grant = Grant(toolID: tool.id, fingerprint: tool.securityFingerprint)
        return lock.withLock {
            grantsByClientTrustID[clientTrustID]?.contains(grant) == true
        }
    }

    @discardableResult
    func setAllowed(
        _ isAllowed: Bool,
        clientTrustID: String,
        tool: ToolDefinition
    ) -> [String: Set<String>] {
        setAllowed(isAllowed, clientTrustID: clientTrustID, tools: [tool])
    }

    /// Grants or revokes several tools for one app and saves once. Every save
    /// writes every app's grants, so a per-tool loop multiplies that cost.
    @discardableResult
    func setAllowed(
        _ isAllowed: Bool,
        clientTrustID: String,
        tools: [ToolDefinition]
    ) -> [String: Set<String>] {
        let toolIDs = Set(tools.map(\.id))
        let newGrants = isAllowed
            ? tools.filter { !$0.refusesAlwaysAllow }.map { Grant(toolID: $0.id, fingerprint: $0.securityFingerprint) }
            : []
        return lock.withLock {
            // Revoking a semantic tool clears stale generations as well.
            var grants = Set((grantsByClientTrustID[clientTrustID] ?? []).filter {
                !toolIDs.contains($0.toolID)
            })
            grants.formUnion(newGrants)

            if grants.isEmpty {
                grantsByClientTrustID.removeValue(forKey: clientTrustID)
            } else {
                grantsByClientTrustID[clientTrustID] = grants
            }
            persistLocked()
            return snapshotLocked()
        }
    }

    @discardableResult
    func replaceAllowedTools(
        _ tools: [ToolDefinition],
        clientTrustID: String
    ) -> [String: Set<String>] {
        lock.withLock {
            let grants = Set(tools.filter { !$0.refusesAlwaysAllow }.map {
                Grant(toolID: $0.id, fingerprint: $0.securityFingerprint)
            })
            if grants.isEmpty {
                grantsByClientTrustID.removeValue(forKey: clientTrustID)
            } else {
                grantsByClientTrustID[clientTrustID] = grants
            }
            persistLocked()
            return snapshotLocked()
        }
    }

    func allowedToolIDs(
        for clientTrustID: String,
        matching tools: [ToolDefinition]
    ) -> Set<String> {
        lock.withLock {
            let grants = grantsByClientTrustID[clientTrustID] ?? []
            return Set(tools.compactMap { tool in
                !tool.refusesAlwaysAllow && grants.contains(Grant(toolID: tool.id, fingerprint: tool.securityFingerprint))
                    ? tool.id
                    : nil
            })
        }
    }

    /// Returns the number of Always Allow rules actually removed alongside the
    /// new snapshot — sign-out reports that count to the user, so it has to be
    /// measured rather than assumed.
    @discardableResult
    func removeClientTrustID(
        _ clientTrustID: String
    ) -> (removedRules: Int, snapshot: [String: Set<String>]) {
        lock.withLock {
            let removed = grantsByClientTrustID.removeValue(forKey: clientTrustID)?.count ?? 0
            persistLocked()
            return (removed, snapshotLocked())
        }
    }

    @discardableResult
    func removeToolIDFromAllClients(_ toolID: String) -> [String: Set<String>] {
        removeToolIDsFromAllClients([toolID])
    }

    /// Clears every app's Always Allow grants for these tools with one save.
    @discardableResult
    func removeToolIDsFromAllClients(_ toolIDs: Set<String>) -> [String: Set<String>] {
        lock.withLock {
            for trustID in Array(grantsByClientTrustID.keys) {
                let remaining = Set((grantsByClientTrustID[trustID] ?? []).filter {
                    !toolIDs.contains($0.toolID)
                })
                if remaining.isEmpty {
                    grantsByClientTrustID.removeValue(forKey: trustID)
                } else {
                    grantsByClientTrustID[trustID] = remaining
                }
            }
            persistLocked()
            return snapshotLocked()
        }
    }

    @discardableResult
    func clear() -> (removedRules: Int, snapshot: [String: Set<String>]) {
        lock.withLock {
            let removed = grantsByClientTrustID.values.reduce(0) { $0 + $1.count }
            grantsByClientTrustID.removeAll()
            persistLocked()
            return (removed, [:])
        }
    }

    /// UI projection only. Execution must always call `isAllowed` with the
    /// current ToolDefinition so stale fingerprints remain inactive.
    func snapshot() -> [String: Set<String>] {
        lock.withLock { snapshotLocked() }
    }

    func snapshot(matching tools: [ToolDefinition]) -> [String: Set<String>] {
        snapshot(matching: Self.grantableFingerprintsByToolID(tools))
    }

    /// The grants that still match each tool's current fingerprint. Callers
    /// that refresh often pass fingerprints they computed once per tool list
    /// with `grantableFingerprintsByToolID`, so a tool that refuses Always
    /// Allow never shows a grant.
    func snapshot(matching fingerprintsByToolID: [String: String]) -> [String: Set<String>] {
        lock.withLock {
            grantsByClientTrustID.compactMapValues { grants in
                let matchingIDs = Set(grants.compactMap { grant in
                    fingerprintsByToolID[grant.toolID] == grant.fingerprint ? grant.toolID : nil
                })
                return matchingIDs.isEmpty ? nil : matchingIDs
            }
        }
    }

    /// One fingerprint per tool ID. On a duplicate ID the first tool wins, as
    /// it does when the server looks a tool up.
    static func fingerprintsByToolID(_ tools: [ToolDefinition]) -> [String: String] {
        Dictionary(tools.map { ($0.id, $0.securityFingerprint) }, uniquingKeysWith: { first, _ in first })
    }

    /// The fingerprints a grant can match: every tool except those that
    /// refuse Always Allow (SPEC D90), whose grants the store never keeps
    /// and never reports, even one written before that rule.
    static func grantableFingerprintsByToolID(_ tools: [ToolDefinition]) -> [String: String] {
        fingerprintsByToolID(tools.filter { !$0.refusesAlwaysAllow })
    }

    // MARK: - Persistence

    private func snapshotLocked() -> [String: Set<String>] {
        grantsByClientTrustID.mapValues { Set($0.map(\.toolID)) }
    }

    private func persistLocked() {
        let encoded = grantsByClientTrustID.mapValues { grants in
            grants.sorted {
                if $0.toolID != $1.toolID { return $0.toolID < $1.toolID }
                return $0.fingerprint < $1.fingerprint
            }
        }
        let state = PersistedState(version: 2, grantsByClientTrustID: encoded)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(state) else { return }
        userDefaults.set(data, forKey: Self.storageKey)
    }

    private static func load(from userDefaults: UserDefaults) -> [String: Set<Grant>] {
        guard let data = userDefaults.data(forKey: storageKey),
              let state = try? JSONDecoder().decode(PersistedState.self, from: data),
              state.version == 2 else {
            return [:]
        }
        return state.grantsByClientTrustID.mapValues(Set.init)
    }
}
