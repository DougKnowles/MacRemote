import Darwin
import Foundation

/// The owner's skills folder, My Skills (SPEC D90): one folder on this Mac
/// that the owner chose, holding one skill per subfolder in the Agent Skills
/// layout (`SKILL.md` plus Markdown files directly in `references/`).
///
/// The folder is trusted: whatever the owner (or another app) writes there is
/// what apps get once a skill is shared, with no MacRemote note and no
/// review. Reading follows the found-skill rules (`FoundSkillScanner
/// .readSkillFolder`), minus the tool-family match. Every write, from the
/// Skills page or a Skills tool, goes through the same held-folder save
/// Replace in File uses, with a path policy that reaches this folder alone,
/// so a link in a skill's path is refused and nothing lands outside it.
struct MySkillsFolder: Sendable {
    /// The folder as the owner chose it.
    let root: String
    let homeDirectory: String

    /// The name of the folder the Skills page offers to create in the home
    /// folder when none is chosen yet.
    static let defaultFolderName = "MacRemote Skills"
    static let referencesFolder = "references"

    /// The folder's real path, links resolved, or nil when it is gone.
    var realRoot: String? {
        FoundSkillScanner.realDirectory(root)
    }

    /// Where each link in the folder that leads nowhere would lead, such as
    /// a linked skill on a drive that isn't mounted yet. Each path is made
    /// real as far as it exists, the way the skill's id was made when it
    /// was there (`/var` becomes `/private/var`).
    var danglingLinkTargets: Set<String> {
        guard let realRoot else { return [] }
        var targets = Set<String>()
        for entry in FoundSkillScanner.entries(in: realRoot) {
            let path = realRoot + "/" + entry
            var info = stat()
            guard lstat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFLNK,
                  FoundSkillScanner.realDirectory(path) == nil,
                  let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: path) else { continue }
            let absolute = destination.hasPrefix("/") ? destination : realRoot + "/" + destination
            targets.insert(Self.realAsFarAsItExists((absolute as NSString).standardizingPath))
        }
        return targets
    }

    /// `path` with its longest existing prefix resolved through links.
    static func realAsFarAsItExists(_ path: String) -> String {
        var head = path
        var tail = [String]()
        while head != "/", !head.isEmpty {
            if let real = realpath(head, nil) {
                defer { free(real) }
                return ([String(cString: real)] + tail.reversed()).joined(separator: "/")
            }
            tail.append((head as NSString).lastPathComponent)
            head = (head as NSString).deletingLastPathComponent
        }
        return path
    }

    /// Whether a saved Shared choice belongs to an owner skill that is gone,
    /// given the ids of the skills a read of this folder found. Nil when the
    /// folder itself is missing: nothing is known to be gone. The choice of
    /// a skill behind a link here that leads nowhere is kept, so a drive
    /// mounted late keeps it; a link the owner removed keeps nothing.
    func staleChoice(present: Set<String>) -> ((String) -> Bool)? {
        guard realRoot != nil else { return nil }
        let waiting = Set(danglingLinkTargets.map(Skill.mySkillsID(folder:)))
        return { id in !present.contains(id) && !waiting.contains(id) }
    }

    // MARK: Choosing the folder

    /// Why `path` can't be My Skills, or nil when it can: it must be a
    /// folder that exists, and never a protected location.
    static func reasonCannotUse(_ path: String, homeDirectory: String) -> String? {
        guard let real = FoundSkillScanner.realDirectory(path) else {
            return "Choose a folder that exists."
        }
        let policy = FileTransferPathPolicy(homeDirectory: homeDirectory, allowedFolders: [])
        if policy.isProtected(path: real) {
            return "MacRemote never reads skills from this folder."
        }
        return nil
    }

    // MARK: Reading

    /// Every subfolder with a SKILL.md, in name order, read by the found-skill
    /// rules. A skill folder that is a link is read where it leads, like a
    /// found one; a subfolder without SKILL.md is not a skill. Protected
    /// locations are skipped. A refused skill keeps its reason.
    func scan() -> [Skill] {
        guard let realRoot else { return [] }
        let policy = FileTransferPathPolicy(homeDirectory: homeDirectory, allowedFolders: [])
        var seen = Set<String>()
        var skills = [Skill]()
        for entry in FoundSkillScanner.entries(in: realRoot) {
            guard let folder = FoundSkillScanner.realDirectory(realRoot + "/" + entry),
                  !seen.contains(folder),
                  !policy.isProtected(path: folder) else { continue }
            var info = stat()
            guard lstat(folder + "/" + Skill.skillFileName, &info) == 0 else { continue }
            seen.insert(folder)
            let contents = FoundSkillScanner.readSkillFolder(folder, entry: entry)
            skills.append(Skill(
                origin: .mySkills(folder: folder),
                name: contents.name,
                frontmatter: contents.frontmatter,
                files: contents.files,
                refusal: contents.refusal
            ))
        }
        return skills
    }

    /// One file of a skill as the editor opens it: the text on disk, read
    /// without following a link, even when the skill is refused, so the
    /// owner can fix what is wrong. Nil when it can't be read as UTF-8 text.
    static func readTextFile(_ path: String) -> String? {
        // Larger than a skill may be, so an oversized file still opens to be trimmed.
        guard let file = FoundSkillScanner.readRegularFile(path, limit: 2 * Skill.maximumSkillBytes),
              file.size == file.data.count else { return nil }
        return String(validating: file.data, as: UTF8.self)
    }

    /// The reference file names in a skill's folder, as the reader takes them.
    static func referenceNames(in folder: String) -> [String] {
        FoundSkillScanner.referenceFileNames(in: folder)
    }

    // MARK: Paths

    /// A file a skill can hold, relative to its folder: `SKILL.md`, or one
    /// Markdown file directly in `references/` with a visible name. Nil for
    /// anything else, so no path leaves the skill.
    static func normalizedFile(_ file: String) -> String? {
        if file == Skill.skillFileName { return file }
        let parts = file.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0] == referencesFolder,
              let name = parts.last.map(String.init), !name.hasPrefix("."),
              name.lowercased().hasSuffix(".md"), name.count > 3,
              !name.contains("\0"), name.utf8.count <= 255 else { return nil }
        return file
    }

    /// Where a skill named `name` sits in this folder, by its real path, or
    /// nil when the folder is gone.
    func folder(named name: String) -> String? {
        realRoot.map { $0 + "/" + name }
    }

    /// The writer: an executor whose path policy reaches only this folder.
    private func writer(_ realRoot: String) -> NativeToolExecutor {
        NativeToolExecutor(pathPolicy: FileTransferPathPolicy(homeDirectory: homeDirectory, allowedFolders: [realRoot]))
    }

    /// The real path of `file` in the skill folder `folder`, refusing a
    /// folder that is not directly inside this one (a linked skill folder
    /// leads elsewhere) and a file the skill can't hold.
    private func checkedPath(folder: String, file: String) -> Result<(root: String, path: String), MySkillsError> {
        guard let realRoot else { return .failure(.folderMissing) }
        guard (folder as NSString).deletingLastPathComponent == realRoot else {
            return .failure(.linkedSkill)
        }
        guard let file = Self.normalizedFile(file) else { return .failure(.invalidFile) }
        return .success((realRoot, folder + "/" + file))
    }

    // MARK: Writing

    /// Creates `<name>/SKILL.md` with `text`, refusing a name that is taken.
    /// Returns the new skill's real folder.
    func create(name: String, text: String, commit: () -> Bool = { true }) -> Result<String, MySkillsError> {
        guard Skill.isValidName(name) else { return .failure(.invalidName) }
        guard let realRoot else { return .failure(.folderMissing) }
        let folder = realRoot + "/" + name
        guard mkdir(folder, 0o755) == 0 else {
            return .failure(errno == EEXIST ? .nameTaken(name) : .io(String(cString: strerror(errno))))
        }
        if let failure = writer(realRoot).createTextFile(
            at: folder + "/" + Skill.skillFileName,
            contents: Data(text.utf8),
            commit: commit
        ) {
            rmdir(folder)
            return .failure(Self.error(failure))
        }
        return .success(folder)
    }

    /// A save's failure in My Skills' own words. The executor's messages
    /// are written for the File Transfer tools and may name one, so only
    /// failures with nothing to add pass through.
    private static func error(_ failure: NativeToolExecutor.NativeExecutionFailure) -> MySkillsError {
        switch failure.code {
        case "not_found": .fileMissing
        case "already_exists", "file_changed": .changedOnDisk
        default: .write(failure.message)
        }
    }

    /// Replaces one file of a skill. `change` gets the bytes on disk and
    /// returns the new bytes, or why there are none; it runs inside the
    /// folder's edit lock, so it sees what the last save left.
    func rewrite(
        folder: String,
        file: String,
        commit: () -> Bool = { true },
        change: (Data) -> Result<Data, MySkillsError>
    ) -> MySkillsError? {
        let checked: (root: String, path: String)
        switch checkedPath(folder: folder, file: file) {
        case .success(let path): checked = path
        case .failure(let failure): return failure
        }
        var refusal: MySkillsError?
        let failure = writer(checked.root).rewriteTextFile(at: checked.path, commit: commit) { data in
            switch change(data) {
            case .success(let changed): return .success(changed)
            case .failure(let reason):
                refusal = reason
                return .failure(.init(code: "refused", message: reason.message, stderr: reason.message))
            }
        }
        if let refusal { return refusal }
        return failure.map(Self.error)
    }

    /// Saves `text` as `file` of a skill when the file on disk still holds
    /// `expected`: the editor's save, which never writes over a change it
    /// has not seen. A nil `expected` creates the file, refusing one that
    /// is already there (`changedOnDisk`).
    func save(folder: String, file: String, text: String, expected: String?, commit: () -> Bool = { true }) -> MySkillsError? {
        guard let expected else {
            let checked: (root: String, path: String)
            switch checkedPath(folder: folder, file: file) {
            case .success(let path): checked = path
            case .failure(let failure): return failure
            }
            // A first reference makes references/, which a failed save
            // (a refusal, or a call that timed out) takes away again.
            let references = folder + "/" + Self.referencesFolder
            var madeReferences = false
            if file != Skill.skillFileName {
                var info = stat()
                if lstat(references, &info) != 0 {
                    if mkdir(references, 0o755) == 0 {
                        madeReferences = true
                    } else if errno != EEXIST {
                        return .io(String(cString: strerror(errno)))
                    }
                }
            }
            let failure = writer(checked.root).createTextFile(at: checked.path, contents: Data(text.utf8), commit: commit)
            if failure != nil, madeReferences { rmdir(references) }
            return failure.map(Self.error)
        }
        return rewrite(folder: folder, file: file, commit: commit) { data in
            data == Data(expected.utf8) ? .success(Data(text.utf8)) : .failure(.changedOnDisk)
        }
    }

    /// Why the skill in `folder` can't be renamed `newName`, or nil: a
    /// valid name, a folder directly in My Skills, a header MacRemote can
    /// rename, and a renamed SKILL.md within Claude's limits, so a rename
    /// never turns a skill apps get into one they can't. Nothing changes.
    func reasonCannotRename(folder: String, to newName: String) -> MySkillsError? {
        guard Skill.isValidName(newName) else { return .invalidName }
        guard let realRoot else { return .folderMissing }
        guard (folder as NSString).deletingLastPathComponent == realRoot else { return .linkedSkill }
        var info = stat()
        guard lstat(folder, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return .linkedSkill }
        guard let text = Self.readTextFile(folder + "/" + Skill.skillFileName),
              case .success(let header) = SkillFrontmatter.parse(text),
              let renamed = header.setting("name", to: newName, in: text) else {
            return .unreadableHeader
        }
        let size = renamed.utf8.count
        guard size <= Skill.maximumFileBytes else {
            return .refused("Renamed, SKILL.md would be \(size.formatted()) bytes; a skill file holds at most \(Skill.maximumFileBytes.formatted()). Nothing changed.")
        }
        let total = Self.referenceNames(in: folder).reduce(size) { total, name in
            total + ((try? FileManager.default.attributesOfItem(atPath: folder + "/references/" + name))?[.size] as? Int ?? 0)
        }
        guard total <= Skill.maximumSkillBytes else {
            return .refused("Renamed, the skill would be \(total.formatted()) bytes; a skill holds at most \(Skill.maximumSkillBytes.formatted()). Nothing changed.")
        }
        return nil
    }

    /// Renames a skill: its folder becomes `newName`, never over a folder
    /// that exists, and the `name` entry of its SKILL.md becomes `newName`.
    /// The new SKILL.md is checked before anything moves
    /// (`reasonCannotRename`); if saving it fails, the folder gets its old
    /// name back. Returns the new real folder.
    func rename(folder: String, to newName: String, commit: () -> Bool = { true }) -> Result<String, MySkillsError> {
        if let reason = reasonCannotRename(folder: folder, to: newName) { return .failure(reason) }
        guard let realRoot else { return .failure(.folderMissing) }
        let newFolder = realRoot + "/" + newName
        if newFolder != folder {
            guard renamex_np(folder, newFolder, UInt32(RENAME_EXCL)) == 0 else {
                return .failure(errno == EEXIST ? .nameTaken(newName) : .io(String(cString: strerror(errno))))
            }
        }
        let failure = rewrite(folder: newFolder, file: Skill.skillFileName, commit: commit) { data in
            guard let current = String(validating: data, as: UTF8.self),
                  case .success(let header) = SkillFrontmatter.parse(current),
                  let renamed = header.setting("name", to: newName, in: current) else {
                return .failure(.unreadableHeader)
            }
            return .success(Data(renamed.utf8))
        }
        if let failure {
            if newFolder != folder { renamex_np(newFolder, folder, UInt32(RENAME_EXCL)) }
            return .failure(failure)
        }
        return .success(newFolder)
    }

    // MARK: New skills

    /// The SKILL.md a new skill starts with: its header, then `body`, or a
    /// short outline when there is none. Nil when the header can't hold
    /// these values exactly.
    static func newSkillText(name: String, description: String, body: String? = nil) -> String? {
        // Both values go through the header writer, which quotes a name YAML
        // would read as something else (`123`, `true`, `2026-11-28`).
        let skeleton = "---\nname: x\ndescription: x\n---\n"
        guard case .success(let header) = SkillFrontmatter.parse(skeleton),
              let named = header.setting("name", to: name, in: skeleton),
              case .success(let namedHeader) = SkillFrontmatter.parse(named),
              let text = namedHeader.setting("description", to: description, in: named) else { return nil }
        let title = name.split(separator: "-").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        let outline = "\n# \(title)\n\n## When to use this skill\n\n## Steps\n\n1. \n"
        guard let body, !body.isEmpty else { return text + outline }
        return text + (body.hasPrefix("\n") ? "" : "\n") + body
    }
}

/// Why a My Skills change did not happen, as one sentence for the owner or
/// the calling app.
enum MySkillsError: Error, Equatable, Sendable {
    case folderMissing
    case invalidName
    case invalidFile
    case nameTaken(String)
    case linkedSkill
    case unreadableHeader
    case changedOnDisk
    /// The file, or its skill's folder, is no longer on disk.
    case fileMissing
    case refused(String)
    case write(String)
    case io(String)

    var message: String {
        switch self {
        case .folderMissing:
            "The My Skills folder is missing. Choose it again in MacRemote › Skills."
        case .invalidName:
            "A skill name is 1 to 64 lowercase letters, digits, and single hyphens, such as meeting-notes."
        case .invalidFile:
            "file must be SKILL.md or references/<name>.md."
        case .nameTaken(let name):
            "My Skills already has a folder named \(name)."
        case .linkedSkill:
            "This skill's folder is a link. MacRemote changes only skills whose folder is in My Skills itself."
        case .unreadableHeader:
            "Its SKILL.md header can't be read, so MacRemote can't change its name."
        case .changedOnDisk:
            "The file changed on disk since it was opened. Nothing was saved."
        case .fileMissing:
            "The file was removed on disk since it was opened. Nothing was saved."
        case .refused(let reason), .write(let reason):
            reason
        case .io(let reason):
            "Could not change My Skills: \(reason)."
        }
    }
}
