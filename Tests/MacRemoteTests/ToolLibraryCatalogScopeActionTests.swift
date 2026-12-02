import Testing
@testable import MacRemote

struct ToolLibraryCatalogScopeActionTests {
    @Test func freshScopeOffersAdd() {
        #expect(
            ToolLibraryCatalogScopeAction.resolve(
                remainingCount: 16,
                updateCount: 0
            ) == .add
        )
    }

    /// Update never adds, so a partly added scope shows Update while an added
    /// tool has changes, then its counted Add.
    @Test func partlyAddedScopeOffersUpdateBeforeAdd() {
        #expect(
            ToolLibraryCatalogScopeAction.resolve(
                remainingCount: 15,
                updateCount: 1
            ) == .update
        )
        #expect(
            ToolLibraryCatalogScopeAction.resolve(
                remainingCount: 15,
                updateCount: 0
            ) == .add
        )
    }

    @Test func currentScopeReportsAllAdded() {
        #expect(
            ToolLibraryCatalogScopeAction.resolve(
                remainingCount: 0,
                updateCount: 0
            ) == .current
        )
    }
}
