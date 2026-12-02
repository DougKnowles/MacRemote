import Testing
@testable import MacRemote

/// D92: the counts and words for several selected tools.
struct ToolMultiSelectionTests {
    @Test func countsAndWordingFollowTheSelection() {
        typealias Member = ToolMultiSelection.Member
        let mixed = ToolMultiSelection(members: [
            Member(id: "a", isRemovable: true, isShared: true),
            Member(id: "builtin_x", isRemovable: false, isShared: true),
            Member(id: "b", isRemovable: true, isShared: false),
            Member(id: "builtin_y", isRemovable: false, isShared: true),
        ])
        #expect(mixed.removableIDs == ["a", "b"])
        #expect(mixed.title == "4 tools selected")
        #expect(mixed.builtInNote == "2 built-in tools can't be removed.")
        #expect(mixed.shareTitle == "Share 1 Tool")
        #expect(mixed.stopSharingTitle == "Stop Sharing 3 Tools")
        #expect(mixed.removeTitle == "Remove 2 Tools…")
        #expect(mixed.removalTitle == "Remove 2 tools?")
        #expect(mixed.removalConfirmTitle == "Remove 2 Tools")
        #expect(mixed.removalMessage == "Apps lose access immediately; their Always Allow settings are cleared. 2 built-in tools you selected stay.")

        let oneBuiltIn = ToolMultiSelection(members: [
            Member(id: "a", isRemovable: true, isShared: true),
            Member(id: "b", isRemovable: true, isShared: true),
            Member(id: "builtin_x", isRemovable: false, isShared: true),
        ])
        #expect(oneBuiltIn.shareTitle == nil)
        #expect(oneBuiltIn.builtInNote == "1 built-in tool can't be removed.")
        #expect(oneBuiltIn.removalMessage.hasSuffix(" 1 built-in tool you selected stays."))

        let mineOnly = ToolMultiSelection(members: [
            Member(id: "a", isRemovable: true, isShared: false),
            Member(id: "b", isRemovable: true, isShared: false),
        ])
        #expect(mineOnly.builtInNote == nil)
        #expect(mineOnly.stopSharingTitle == nil)
        #expect(mineOnly.removalMessage == "Apps lose access immediately; their Always Allow settings are cleared.")

        let builtInsOnly = ToolMultiSelection(members: [
            Member(id: "builtin_x", isRemovable: false, isShared: true),
            Member(id: "builtin_y", isRemovable: false, isShared: false),
        ])
        #expect(builtInsOnly.removeTitle == nil)
        #expect(builtInsOnly.removableIDs.isEmpty)
    }

    /// A selected tool that is filtered out or in a collapsed section is
    /// never part of what the bulk verbs act on.
    @Test func onlySelectedToolsDrawnOnThePageAreInView() {
        let sections: [(id: String, isFlat: Bool, tools: [String])] = [
            (id: "open", isFlat: false, tools: ["a", "b"]),
            (id: "folded", isFlat: false, tools: ["c"]),
            // A flat page has no header to collapse, whatever its id says.
            (id: "flat", isFlat: true, tools: ["d", "a"]),
        ]
        let inView = ToolMultiSelection.inView(
            selected: ["a", "c", "d", "filtered-out"],
            sections: sections,
            collapsedSectionIDs: ["folded", "flat"],
            id: { $0 }
        )
        #expect(inView == ["a", "d"])

        // One selected tool follows the same rule: out of view, no key acts on it.
        let loneHidden = ToolMultiSelection.inView(
            selected: ["c"],
            sections: sections,
            collapsedSectionIDs: ["folded"],
            id: { $0 }
        )
        #expect(loneHidden.isEmpty)
    }
}
