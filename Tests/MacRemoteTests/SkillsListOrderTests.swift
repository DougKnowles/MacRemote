import Foundation
import Testing
@testable import MacRemote

/// The Skills column's Issues chip, source filter, and sort (SPEC D90).
struct SkillsListOrderTests {
    private func skill(_ name: String, _ origin: Skill.Origin) -> Skill {
        Skill(origin: origin, name: name, frontmatter: ["description": .string("Test.")], files: [])
    }

    @Test func issuesAreTheRowsWithAWarning() {
        #expect(SkillsFilter.issues.includes(.refused("Bad header.")))
        #expect(SkillsFilter.issues.includes(.leftOut("None of its tools are shared.")))
        #expect(!SkillsFilter.issues.includes(.served))
        #expect(!SkillsFilter.issues.includes(.notShared))
    }

    @Test func sourcesMatchTheColumnsSections() {
        let bridged = Skill.Origin.bridgedServer(familyID: "f", serverName: "RemCTL", uri: "skill://remctl/a/SKILL.md")
        let found = Skill.Origin.foundOnDisk(familyID: "f", source: .claudeSkills, folder: "/x")
        #expect(SkillsSource.mcpServers.includes(bridged) && !SkillsSource.mcpServers.includes(found))
        #expect(SkillsSource.thisMac.includes(found) && !SkillsSource.thisMac.includes(.mySkills(folder: "/x")))
        #expect(SkillsSource.all.includes(.builtIn))
    }

    @Test func dateOrderPutsUndatedSkillsLastByNameEitherWay() {
        let old = skill("old", .mySkills(folder: "/old"))
        let new = skill("new", .mySkills(folder: "/new"))
        let b = skill("b", .builtIn)
        let a = skill("a", .builtIn)
        let dates = [old.id: Date(timeIntervalSince1970: 1), new.id: Date(timeIntervalSince1970: 2)]
        let skills = [b, old, a, new]
        #expect(SkillsSort.dateModified.ordered(skills, reversed: false, dates: dates).map(\.name) == ["new", "old", "a", "b"])
        #expect(SkillsSort.dateModified.ordered(skills, reversed: true, dates: dates).map(\.name) == ["old", "new", "a", "b"])
        #expect(SkillsSort.name.ordered([skill("skill-10", .builtIn), skill("skill-9", .builtIn)], reversed: false, dates: [:]).map(\.name) == ["skill-9", "skill-10"])
    }

    @Test func lastModifiedIsTheNewestFileInTheSkill() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        defer { try? FileManager.default.removeItem(atPath: folder) }
        try FileManager.default.createDirectory(atPath: folder + "/references", withIntermediateDirectories: true)
        try Data("---\nname: demo\n---\n".utf8).write(to: URL(fileURLWithPath: folder + "/SKILL.md"))
        try Data("# Guide\n".utf8).write(to: URL(fileURLWithPath: folder + "/references/guide.md"))
        let older = Date(timeIntervalSince1970: 1_000_000)
        let newer = Date(timeIntervalSince1970: 2_000_000)
        try FileManager.default.setAttributes([.modificationDate: older], ofItemAtPath: folder + "/SKILL.md")
        try FileManager.default.setAttributes([.modificationDate: newer], ofItemAtPath: folder + "/references/guide.md")

        #expect(skill("demo", .mySkills(folder: folder)).lastModified() == newer)
        #expect(skill("demo", .builtIn).lastModified() == nil)
    }
}
