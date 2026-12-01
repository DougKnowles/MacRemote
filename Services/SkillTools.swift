import Foundation

/// The built-in Skills tools (SPEC D90), a family of their own beside File
/// Transfer. Two read what apps get, for apps without the MCP Skills
/// extension; three change the owner's My Skills folder and ask on every
/// call, never taking Always Allow (`ToolDefinition.refusesAlwaysAllow`).
/// Like every built-in tool, each starts Not Shared.
enum SkillToolCatalog {
    static let builtInTools: [ToolDefinition] = [listTool, getTool, createTool, editTool, renameTool]

    /// One file of a skill is at most this many characters in a call: the
    /// size of a file a skill may hold, within what one request carries.
    private static let bodyCharacterLimit = FileTransferToolCatalog.writeFileDataCharacterLimit
    private static let passageCharacterLimit = FileTransferToolCatalog.replaceTextCharacterLimit

    private static let nameParameter = ToolParameter(
        name: "name",
        title: "Name",
        description: "The skill's name, as skills_list gives it.",
        kind: .string,
        maximumLength: 128
    )

    private static let fileParameter = ToolParameter(
        name: "file",
        title: "File",
        description: "SKILL.md (the default) or references/<name>.md, the path skills_get gives.",
        kind: .string,
        required: false,
        defaultValue: Skill.skillFileName,
        maximumLength: 300
    )

    static var listTool: ToolDefinition {
        tool(
            id: "skills_list",
            name: "List Skills",
            summary: """
            List the skills the owner of this Mac shares through MacRemote: each one's name, description, origin, and skill:// address. \
            These are the skills the MCP Skills extension serves. An app without that extension can read one with skills_get. \
            A skill the owner has not shared is never listed.
            """,
            nativeToolID: .skillsList,
            capability: .readOnly,
            parameters: []
        )
    }

    static var getTool: ToolDefinition {
        tool(
            id: "skills_get",
            name: "Get Skill",
            summary: """
            Read a shared skill's files exactly as the MCP Skills extension serves them: SKILL.md first, then its references. \
            name is a name skills_list gives. Pass file to read one file; a large skill reads best one file at a time. \
            Returns name, uri, origin, frontmatter, and files (path, uri, size, digest, text). \
            A file's path is its name in the skill, such as references/Search Options.md, which skills_edit takes as file; its uri is the percent-encoded address. \
            A skill the owner has not shared can't be read.
            """,
            nativeToolID: .skillsGet,
            capability: .readOnly,
            parameters: [
                nameParameter,
                ToolParameter(
                    name: "file",
                    title: "File",
                    description: "One file to read, such as SKILL.md or references/guide.md. Leave it out to read every file.",
                    kind: .string,
                    required: false,
                    maximumLength: 300
                )
            ]
        )
    }

    static var createTool: ToolDefinition {
        tool(
            id: "skills_create",
            name: "Create Skill",
            summary: """
            Create a skill in the owner's My Skills folder on the Mac: <name>/SKILL.md with a header holding name and description, then body. \
            name is 1 to 64 lowercase letters, digits, and single hyphens. description is what an assistant reads to decide when to load the skill, 1 to 1,024 characters. \
            body is the Markdown after the header. The new skill starts Not Shared: apps get it only after the owner shares it in MacRemote. \
            Asks the owner on the Mac every time.
            """,
            nativeToolID: .skillsCreate,
            capability: .write,
            parameters: [
                ToolParameter(name: "name", title: "Name", description: "The new skill's name, such as meeting-notes.", kind: .string, maximumLength: 64),
                ToolParameter(
                    name: "description",
                    title: "Description",
                    description: "When an assistant should use the skill, 1 to 1,024 characters.",
                    kind: .string,
                    maximumLength: Skill.maximumDescriptionCharacters
                ),
                ToolParameter(
                    name: "body",
                    title: "Body",
                    description: "The SKILL.md text after the header, in Markdown.",
                    kind: .string,
                    maximumLength: bodyCharacterLimit
                )
            ]
        )
    }

    static var editTool: ToolDefinition {
        tool(
            id: "skills_edit",
            name: "Edit Skill",
            summary: """
            Change one passage of a skill in the owner's My Skills folder, like filesystem_replace_in_file: find must appear exactly once in the file. \
            The match is exact and case-sensitive, with no patterns. When find appears zero times or more than once, nothing changes and the error says how many times it appeared. \
            replace takes its place; an empty replace deletes the passage. file is SKILL.md (the default) or references/<name>.md; \
            to add a reference file, name a new one, pass an empty find, and pass its whole text as replace. \
            SKILL.md must keep a header MacRemote reads, the same name (use skills_rename), and a description of 1 to 1,024 characters; each file stays within 100,000 bytes and the skill within 400,000. \
            Only the owner's My Skills can change, never a built-in, MCP server, or found skill. Asks the owner on the Mac every time.
            """,
            nativeToolID: .skillsEdit,
            capability: .write,
            parameters: [
                nameParameter,
                fileParameter,
                ToolParameter(
                    name: "find",
                    title: "Find",
                    description: "The exact text to change. It must appear exactly once in the file. Empty only to add a new reference file.",
                    kind: .string,
                    required: false,
                    defaultValue: "",
                    maximumLength: passageCharacterLimit
                ),
                ToolParameter(
                    name: "replace",
                    title: "Replace With",
                    description: "The text to put in its place; an empty string deletes the passage.",
                    kind: .string,
                    maximumLength: passageCharacterLimit
                )
            ]
        )
    }

    static var renameTool: ToolDefinition {
        tool(
            id: "skills_rename",
            name: "Rename Skill",
            summary: """
            Rename a skill in the owner's My Skills folder: its folder and the name in its SKILL.md header both become new_name. \
            It keeps the owner's Shared choice. new_name is 1 to 64 lowercase letters, digits, and single hyphens, and must not be taken. \
            Asks the owner on the Mac every time.
            """,
            nativeToolID: .skillsRename,
            capability: .write,
            parameters: [
                nameParameter,
                ToolParameter(name: "new_name", title: "New Name", description: "The skill's new name.", kind: .string, maximumLength: 64)
            ]
        )
    }

    private static func tool(
        id: String,
        name: String,
        summary: String,
        nativeToolID: NativeToolIdentifier,
        capability: ToolCapability,
        parameters: [ToolParameter]
    ) -> ToolDefinition {
        ToolDefinition(
            id: id,
            name: name,
            summary: summary,
            executablePath: "/usr/bin/true",
            argumentPattern: [],
            parameters: parameters,
            capability: capability,
            timeoutSeconds: 30,
            outputByteLimit: 512 * 1024,
            origin: .builtIn,
            category: .ai,
            permissionRequirements: [],
            backend: .native,
            nativeToolID: nativeToolID,
            approvalPolicy: nativeToolID.isSkillsWrite ? .everyCall : .standard,
            // Lookups: a card would only repeat the text.
            widgetPresentation: nativeToolID.isSkillsWrite ? nil : ToolWidgetPresentation(profile: .semanticResult, automatic: false)
        )
    }
}

/// What the Skills tools read and change (SPEC D90). AppModel supplies it to
/// the tool runtime; every closure may be called from any thread.
struct SkillToolContext: Sendable {
    /// The My Skills folder the owner chose, or nil.
    let mySkills: @Sendable () -> MySkillsFolder?
    /// What apps get right now: the catalog the server serves.
    let servedCatalog: @Sendable () -> ServedSkillCatalog
    /// Runs after a tool changed My Skills and before it answers: the app
    /// reads the folder again, applies the sharing rule, and logs the change,
    /// so the next request already sees it.
    let didChange: @Sendable (SkillToolChange) async -> Void
}

/// A change a Skills tool made to My Skills.
enum SkillToolChange: Equatable, Sendable {
    /// A new skill, which starts Not Shared.
    case created(folder: String, name: String)
    case edited(folder: String, name: String, file: String)
    /// The skill keeps its Shared choice under its new folder.
    case renamed(from: String, to: String, name: String)
}

// MARK: - Running the tools

extension NativeToolExecutor {
    /// Runs one Skills tool. The read tools answer from the served catalog
    /// only, so a skill the owner has not shared is never revealed. The write
    /// tools change My Skills alone, check everything again here, after the
    /// owner approved, and save through the held-folder save.
    func skillsOperation(
        _ toolID: NativeToolIdentifier,
        parameters: [String: ToolArgumentValue],
        deadline: Date
    ) async -> NativeOperationResult {
        guard let skills else {
            return .failure(.skillsUnavailable)
        }
        switch toolID {
        case .skillsList:
            return .success(Self.listPayload(skills.servedCatalog()))
        case .skillsGet:
            return Self.getPayload(skills.servedCatalog(), parameters: parameters)
        case .skillsCreate, .skillsEdit, .skillsRename:
            guard let folder = skills.mySkills() else { return .failure(.noMySkillsFolder) }
            let catalog = skills.servedCatalog()
            let outcome = await offloaded(until: deadline) { gate in
                Self.skillsWrite(toolID, parameters: parameters, folder: folder, catalog: catalog, commit: gate.commit)
            }
            guard case .success(let payload) = outcome, let change = payload[Self.changeKey] as? SkillToolChange else {
                return outcome
            }
            await skills.didChange(change)
            var result = payload
            result[Self.changeKey] = nil
            let skillID = Skill.mySkillsID(folder: change.folder)
            result["shared"] = skills.servedCatalog().entries.contains { $0.skillID == skillID }
            return .success(result)
        default:
            return .failure(.skillsUnavailable)
        }
    }

    /// Checks a Skills write before the owner is asked: its arguments, and,
    /// for a skill apps get, the change itself, as the call will make it.
    /// Before approval a call reveals nothing about a skill apps don't get,
    /// whether it exists or what it holds: those checks wait until after.
    func validateSkillsCall(of tool: ToolDefinition, parameters: [String: ToolArgumentValue]) throws {
        guard let toolID = tool.nativeToolID, toolID.isSkillsWrite else { return }
        guard let skills else { throw ToolValidationError.constraintViolation(NativeExecutionFailure.skillsUnavailable.message) }
        guard let folder = skills.mySkills() else {
            throw ToolValidationError.constraintViolation(NativeExecutionFailure.noMySkillsFolder.message)
        }
        let catalog = skills.servedCatalog()
        var refusal: String?
        switch toolID {
        case .skillsCreate:
            let name = parameters["name"]?.stringValue ?? ""
            if !Skill.isValidName(name) {
                refusal = MySkillsError.invalidName.message
            } else if Self.servedOwnerSkill(named: name, in: catalog) != nil {
                refusal = MySkillsError.nameTaken(name).message
            } else if case .failure(let failure) = Self.newSkillText(parameters) {
                refusal = failure.message
            }
        case .skillsEdit:
            let name = parameters["name"]?.stringValue ?? ""
            guard let file = MySkillsFolder.normalizedFile(parameters["file"]?.stringValue ?? Skill.skillFileName) else {
                refusal = MySkillsError.invalidFile.message
                break
            }
            if (parameters["find"]?.stringValue ?? "").isEmpty, file == Skill.skillFileName {
                refusal = "find is empty. Pass the exact text to change; only a new reference file starts from an empty find."
            } else if let served = Self.servedOwnerSkill(named: name, in: catalog) {
                if (served as NSString).deletingLastPathComponent != folder.realRoot {
                    refusal = MySkillsError.linkedSkill.message
                } else if case .failure(let failure) = Self.planEdit(
                    skillFolder: served, file: file, parameters: parameters, folder: folder
                ) {
                    refusal = failure.message
                }
            }
        case .skillsRename:
            let name = parameters["name"]?.stringValue ?? ""
            let newName = parameters["new_name"]?.stringValue ?? ""
            if !Skill.isValidName(newName) {
                refusal = MySkillsError.invalidName.message
            } else if catalog.entries.contains(where: { $0.frontmatter["name"] == .string(newName) && $0.skillID.hasPrefix(Skill.mySkillsIDPrefix) }) {
                refusal = MySkillsError.nameTaken(newName).message
            } else if let served = Self.servedOwnerSkill(named: name, in: catalog) {
                refusal = folder.reasonCannotRename(folder: served, to: newName)?.message
            }
        default:
            break
        }
        if let refusal {
            throw ToolValidationError.constraintViolation(refusal)
        }
    }

    // MARK: Reading

    private static func listPayload(_ catalog: ServedSkillCatalog) -> [String: Any] {
        let skills: [[String: Any]] = catalog.entries.map { entry in
            [
                "name": entry.name,
                "description": entry.description,
                "origin": entry.origin ?? "Built into MacRemote",
                "uri": entry.uri,
                "files": entry.files.count,
                "size_bytes": entry.files.reduce(0) { $0 + $1.size }
            ]
        }
        return ["skills": skills, "count": skills.count]
    }

    private static func getPayload(_ catalog: ServedSkillCatalog, parameters: [String: ToolArgumentValue]) -> NativeOperationResult {
        let name = parameters["name"]?.stringValue ?? ""
        guard let entry = catalog.entries.first(where: { $0.name == name }) else {
            return .failure(.noSharedSkill(name))
        }
        let root = String(entry.uri.dropLast(Skill.skillFileName.count))
        // The path is the file's name in the skill, as skills_edit takes it;
        // the address is percent-encoded (`Search%20Options.md`).
        var files = entry.files.map { file in
            let address = String(file.uri.dropFirst(root.count))
            return (path: address.removingPercentEncoding ?? address, address: address, file: file)
        }
        let allPaths = files.map(\.path)
        if let wanted = parameters["file"]?.stringValue, !wanted.isEmpty {
            files = files.filter { $0.path == wanted || $0.address == wanted }
            guard !files.isEmpty else {
                return .failure(NativeExecutionFailure(
                    code: "not_found",
                    message: "\(name) has no file \(wanted). Its files are: \(allPaths.joined(separator: ", ")).",
                    stderr: "No such skill file."
                ))
            }
        }
        return .success([
            "name": entry.name,
            "uri": entry.uri,
            "origin": entry.origin ?? "Built into MacRemote",
            "frontmatter": entry.frontmatter.mapValues(\.anyValue),
            "files": files.map { item -> [String: Any] in
                [
                    "path": item.path,
                    "uri": item.file.uri,
                    "media_type": item.file.mediaType,
                    "size": item.file.size,
                    "digest": item.file.digest,
                    "text": item.file.text
                ]
            }
        ])
    }

    // MARK: Writing

    /// The key a write's payload carries its change under, removed before
    /// the payload is returned.
    private static let changeKey = "_change"

    /// The real folder of the owner skill apps get under `name`, or nil.
    private static func servedOwnerSkill(named name: String, in catalog: ServedSkillCatalog) -> String? {
        catalog.entries.first { $0.name == name && $0.skillID.hasPrefix(Skill.mySkillsIDPrefix) }
            .map { String($0.skillID.dropFirst(Skill.mySkillsIDPrefix.count)) }
    }

    /// The real folder of the owner skill named `name`: one whose name or
    /// folder is `name`, or the one apps get under that name after a clash.
    private static func ownerSkillFolder(
        named name: String,
        in folder: MySkillsFolder,
        catalog: ServedSkillCatalog
    ) -> Result<String, NativeExecutionFailure> {
        if let served = servedOwnerSkill(named: name, in: catalog) { return .success(served) }
        let matches = folder.scan().filter { $0.name == name }
        let byFolder = matches.first { skill in
            skill.mySkillsFolder.map { ($0 as NSString).lastPathComponent == name } ?? false
        }
        if let chosen = byFolder ?? (matches.count == 1 ? matches[0] : nil), let real = chosen.mySkillsFolder {
            return .success(real)
        }
        if matches.count > 1 {
            return .failure(NativeExecutionFailure(
                code: "ambiguous",
                message: "More than one skill in My Skills is named \(name). The owner can rename one in MacRemote.",
                stderr: "Ambiguous skill name."
            ))
        }
        return .failure(.noMySkill(name))
    }

    private static func newSkillText(_ parameters: [String: ToolArgumentValue]) -> Result<String, NativeExecutionFailure> {
        let name = parameters["name"]?.stringValue ?? ""
        let description = parameters["description"]?.stringValue ?? ""
        let body = parameters["body"]?.stringValue ?? ""
        guard (1...Skill.maximumDescriptionCharacters).contains(description.count) else {
            return .failure(.refused("description must be 1 to 1,024 characters."))
        }
        guard let text = MySkillsFolder.newSkillText(name: name, description: description, body: body) else {
            return .failure(.refused("MacRemote can't write that description into a SKILL.md header."))
        }
        guard text.utf8.count <= Skill.maximumFileBytes else {
            return .failure(.refused("SKILL.md would be \(text.utf8.count.formatted()) bytes; a skill file holds at most \(Skill.maximumFileBytes.formatted())."))
        }
        return .success(text)
    }

    /// Works out a skills_edit against the files on disk without changing
    /// anything: the new bytes of `file`, or why there are none.
    private static func planEdit(
        skillFolder: String,
        file: String,
        parameters: [String: ToolArgumentValue],
        folder: MySkillsFolder
    ) -> Result<Data?, NativeExecutionFailure> {
        let find = parameters["find"]?.stringValue ?? ""
        let path = skillFolder + "/" + file
        // Never through a link, as the save refuses one: `references` can
        // lead anywhere, and an answer here, before the owner is asked,
        // would tell an app what a file there holds.
        guard MySkillsFolder.realAsFarAsItExists(path) == path else {
            return .failure(.linkedSkillPath)
        }
        if find.isEmpty {
            // A new reference file.
            guard MySkillsFolder.readTextFile(path) == nil, !FileManager.default.fileExists(atPath: path) else {
                return .failure(.refused("\(file) already exists, so find can't be empty. Pass the exact text to change."))
            }
            let contents = Data((parameters["replace"]?.stringValue ?? "").utf8)
            return checkedSkillFile(contents, file: file, previous: nil, skillFolder: skillFolder).map { nil }
        }
        guard let text = MySkillsFolder.readTextFile(path) else {
            return .failure(.refused("The skill has no readable \(file)."))
        }
        return editedBytes(Data(text.utf8), file: file, skillFolder: skillFolder, parameters: parameters).map { Optional($0) }
    }

    /// `original` with the one passage replaced, checked as a skill file:
    /// exactly one match, a readable header with the same name and a valid
    /// description for SKILL.md, and the size limits.
    private static func editedBytes(
        _ original: Data,
        file: String,
        skillFolder: String,
        parameters: [String: ToolArgumentValue]
    ) -> Result<Data, NativeExecutionFailure> {
        let find = Data((parameters["find"]?.stringValue ?? "").utf8)
        let replacement = Data((parameters["replace"]?.stringValue ?? "").utf8)
        var contents = original
        if !find.isEmpty {
            let found = occurrences(of: find, in: original)
            guard found.count == 1, let range = found.first else {
                return .failure(.matchCount(found.count))
            }
            contents.replaceSubrange(range, with: replacement)
        } else {
            contents = replacement
        }
        return checkedSkillFile(contents, file: file, previous: original, skillFolder: skillFolder).map { contents }
    }

    /// Why `contents` can't be `file` of the skill in `skillFolder`, or
    /// success.
    private static func checkedSkillFile(
        _ contents: Data,
        file: String,
        previous: Data?,
        skillFolder: String
    ) -> Result<Void, NativeExecutionFailure> {
        guard contents.count <= Skill.maximumFileBytes else {
            return .failure(.refused("\(file) would be \(contents.count.formatted()) bytes; a skill file holds at most \(Skill.maximumFileBytes.formatted()). Nothing changed."))
        }
        if file == Skill.skillFileName {
            guard let text = String(validating: contents, as: UTF8.self) else {
                return .failure(.refused("SKILL.md would not be UTF-8 text. Nothing changed."))
            }
            let header: SkillFrontmatter
            switch SkillFrontmatter.parse(text) {
            case .success(let parsed): header = parsed
            case .failure(let refusal):
                return .failure(.refused("After this change MacRemote couldn't read the SKILL.md header: \(refusal.reason) Nothing changed."))
            }
            let previousName = previous.flatMap { String(validating: $0, as: UTF8.self) }
                .flatMap { try? SkillFrontmatter.parse($0).get().name }
            if let previousName, header.name != previousName {
                return .failure(.refused("This change renames the skill. Use skills_rename for that. Nothing changed."))
            }
            guard let description = header.description,
                  (1...Skill.maximumDescriptionCharacters).contains(description.count) else {
                return .failure(.refused("SKILL.md needs a description of 1 to 1,024 characters. Nothing changed."))
            }
        }
        let others = ([Skill.skillFileName] + MySkillsFolder.referenceNames(in: skillFolder).map { "references/" + $0 })
            .filter { $0 != file }
            .reduce(0) { total, other in
                let size = (try? FileManager.default.attributesOfItem(atPath: skillFolder + "/" + other))?[.size] as? Int
                return total + (size ?? 0)
            }
        guard others + contents.count <= Skill.maximumSkillBytes else {
            return .failure(.refused("The skill would be \((others + contents.count).formatted()) bytes; a skill holds at most \(Skill.maximumSkillBytes.formatted()). Nothing changed."))
        }
        return .success(())
    }

    /// Runs a write tool against My Skills after the owner approved, on a
    /// file-system thread. A success carries its `SkillToolChange` under
    /// `changeKey`.
    private static func skillsWrite(
        _ toolID: NativeToolIdentifier,
        parameters: [String: ToolArgumentValue],
        folder: MySkillsFolder,
        catalog: ServedSkillCatalog,
        commit: () -> Bool
    ) -> NativeOperationResult {
        let name = parameters["name"]?.stringValue ?? ""
        switch toolID {
        case .skillsCreate:
            guard Skill.isValidName(name) else { return .failure(.refused(MySkillsError.invalidName.message)) }
            let text: String
            switch newSkillText(parameters) {
            case .success(let made): text = made
            case .failure(let failure): return .failure(failure)
            }
            switch folder.create(name: name, text: text, commit: commit) {
            case .success(let created):
                return .success([
                    "name": name,
                    "file": Skill.skillFileName,
                    "size_bytes": text.utf8.count,
                    "message": "Created \(name) in My Skills. It starts Not Shared: apps get it only after the owner shares it in MacRemote.",
                    changeKey: SkillToolChange.created(folder: created, name: name)
                ])
            case .failure(let failure):
                return .failure(.refused(failure.message))
            }

        case .skillsEdit:
            guard let file = MySkillsFolder.normalizedFile(parameters["file"]?.stringValue ?? Skill.skillFileName) else {
                return .failure(.refused(MySkillsError.invalidFile.message))
            }
            let skillFolder: String
            switch ownerSkillFolder(named: name, in: folder, catalog: catalog) {
            case .success(let found): skillFolder = found
            case .failure(let failure): return .failure(failure)
            }
            let find = parameters["find"]?.stringValue ?? ""
            var size = 0
            let failure: MySkillsError?
            if find.isEmpty {
                let contents = Data((parameters["replace"]?.stringValue ?? "").utf8)
                if file == Skill.skillFileName {
                    return .failure(.refused("find is empty. Pass the exact text to change; only a new reference file starts from an empty find."))
                }
                if case .failure(let refused) = checkedSkillFile(contents, file: file, previous: nil, skillFolder: skillFolder) {
                    return .failure(refused)
                }
                size = contents.count
                switch folder.save(folder: skillFolder, file: file, text: String(decoding: contents, as: UTF8.self), expected: nil, commit: commit) {
                case .changedOnDisk:
                    return .failure(.refused("\(file) already exists, so find can't be empty. Pass the exact text to change."))
                case let other:
                    failure = other
                }
            } else {
                failure = folder.rewrite(folder: skillFolder, file: file, commit: commit) { original in
                    switch editedBytes(original, file: file, skillFolder: skillFolder, parameters: parameters) {
                    case .success(let contents):
                        size = contents.count
                        return .success(contents)
                    case .failure(let refused):
                        return .failure(.refused(refused.message))
                    }
                }
            }
            if let failure {
                return .failure(.refused(failure == .fileMissing ? "The skill has no readable \(file)." : failure.message))
            }
            let header = MySkillsFolder.readTextFile(skillFolder + "/" + Skill.skillFileName)
                .flatMap { try? SkillFrontmatter.parse($0).get() }
            let skillName = header?.name ?? name
            return .success([
                "name": skillName,
                "file": file,
                "replacements": find.isEmpty ? 0 : 1,
                "size_bytes": size,
                changeKey: SkillToolChange.edited(folder: skillFolder, name: skillName, file: file)
            ])

        case .skillsRename:
            let newName = parameters["new_name"]?.stringValue ?? ""
            let skillFolder: String
            switch ownerSkillFolder(named: name, in: folder, catalog: catalog) {
            case .success(let found): skillFolder = found
            case .failure(let failure): return .failure(failure)
            }
            switch folder.rename(folder: skillFolder, to: newName, commit: commit) {
            case .success(let renamed):
                return .success([
                    "name": newName,
                    "previous_name": name,
                    changeKey: SkillToolChange.renamed(from: skillFolder, to: renamed, name: newName)
                ])
            case .failure(let failure):
                return .failure(.refused(failure.message))
            }

        default:
            return .failure(.skillsUnavailable)
        }
    }
}

extension SkillToolChange {
    /// The skill's real folder after the change.
    var folder: String {
        switch self {
        case .created(let folder, _), .edited(let folder, _, _): folder
        case .renamed(_, let folder, _): folder
        }
    }

    var name: String {
        switch self {
        case .created(_, let name), .edited(_, let name, _), .renamed(_, _, let name): name
        }
    }
}

extension ServedSkillCatalog.Entry {
    /// The name apps get the skill under.
    var name: String {
        if case .string(let name) = frontmatter["name"] { return name }
        return ""
    }

    var description: String {
        if case .string(let text) = frontmatter["description"] { return text }
        return ""
    }
}

extension NativeToolExecutor.NativeExecutionFailure {
    static let skillsUnavailable = Self(
        code: "unavailable",
        message: "The Skills tools aren't available right now. Nothing changed.",
        stderr: "No skills context."
    )

    static let noMySkillsFolder = Self(
        code: "unavailable",
        message: "The owner hasn't chosen a My Skills folder yet. They can choose one in MacRemote › Skills. Nothing changed.",
        stderr: "No My Skills folder."
    )

    /// The same words whether the skill is missing or not shared, so a
    /// read never tells an app that a skill it can't read exists.
    static func noSharedSkill(_ name: String) -> Self {
        Self(
            code: "not_found",
            message: "No shared skill is named \(name). skills_list lists the skills apps get.",
            stderr: "No shared skill with that name."
        )
    }

    static func noMySkill(_ name: String) -> Self {
        Self(
            code: "not_found",
            message: "My Skills has no skill named \(name). Only the owner's My Skills can change.",
            stderr: "No such skill in My Skills."
        )
    }

    static func refused(_ message: String) -> Self {
        Self(code: "refused", message: message, stderr: message)
    }
}
