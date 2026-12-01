import Foundation
import Observation

/// What the skill editor holds for one of the owner's skills (SPEC D90):
/// every file's draft beside the text on disk, so a change made in another
/// editor while the owner types is caught instead of written over.
///
/// SKILL.md is kept as two parts, its header block and its body, so the
/// structured header edits touch the header alone (`SkillFrontmatter
/// .setting`), and typing in a long body never reparses it. The text is
/// split once, when it is read (opening, a change on disk, a save, Revert),
/// and never while the owner types, so text never moves between the two
/// panes under the cursor. Joined, a header always ends with a line break.
///
/// AppModel keeps one per skill while MacRemote runs (`skillEditor(for:)`),
/// so unsaved edits survive switching skills or pages. It reads the disk
/// again after every read of My Skills, so a clean editor always shows the
/// text on disk, and moves with a rename MacRemote makes.
@MainActor
@Observable
final class SkillEditorModel {
    struct File: Identifiable, Equatable {
        /// `SKILL.md`, or `references/<name>.md` with the name as on disk.
        let path: String
        /// SKILL.md's header block through its closing line, as split when
        /// read; empty for a reference, or for a SKILL.md whose header, if
        /// any, is at the start of the body (one that never ended when read).
        var header: String
        var body: String
        /// The text on disk when this file was last read or saved; nil for
        /// a file not saved yet.
        var disk: String?
        /// Text that reached the disk while this file had unsaved edits.
        var conflict: String?

        var id: String { path }
        /// What a save writes. A header the owner left without a line break
        /// after its closing line gets one, so the body never runs into it.
        var text: String {
            header.isEmpty || body.isEmpty || header.utf8.last == UInt8(ascii: "\n")
                ? header + body
                : header + "\n" + body
        }
        var isDirty: Bool { disk != text }
        var byteCount: Int { text.utf8.count }
        var isSkillFile: Bool { path == Skill.skillFileName }
    }

    private(set) var skillID: String
    private(set) var folder: String
    private(set) var files: [File] = []
    var selectedPath = Skill.skillFileName
    var showsRawHeader = false
    /// Why the last save failed, in one sentence.
    var saveMessage: String?

    /// True for a skill MacRemote never writes (built in, bridged, found):
    /// its files are what apps read, held in memory, with no folder.
    let isReadOnly: Bool

    init(folder: String, skillID: String) {
        self.folder = folder
        self.skillID = skillID
        isReadOnly = false
        files = Self.readFiles(in: folder)
        settleHeaderMode()
    }

    /// A read-only model over text MacRemote holds, such as a skill's
    /// preview (`AppModel.skillPreview`). Nothing in it is ever saved.
    init(skillID: String, files: [(path: String, text: String)]) {
        folder = ""
        self.skillID = skillID
        isReadOnly = true
        load(files)
    }

    /// Replaces a read-only model's text, keeping the open file when it is
    /// still there.
    func load(_ newFiles: [(path: String, text: String)]) {
        guard isReadOnly else { return }
        files = newFiles.map { file in
            let parts = Self.parts(of: file.text, isSkillFile: file.path == Skill.skillFileName)
            return File(path: file.path, header: parts.header, body: parts.body, disk: file.text)
        }
        if !files.contains(where: { $0.path == selectedPath }) {
            selectedPath = Skill.skillFileName
        }
        settleHeaderMode()
    }

    /// Picks fields or YAML for the header after SKILL.md is read, never
    /// while the owner types, so the pane under the cursor stays put: a
    /// header the reader refuses opens as YAML, no header part shows the
    /// fields' notices, and otherwise the owner's choice stands.
    private func settleHeaderMode() {
        if skillFile.header.isEmpty {
            showsRawHeader = false
        } else if !headerIsReadable {
            showsRawHeader = true
        }
    }

    // MARK: Files

    /// SKILL.md and every reference file, as on disk.
    private static func readFiles(in folder: String) -> [File] {
        let paths = [Skill.skillFileName] + MySkillsFolder.referenceNames(in: folder).map { "references/" + $0 }
        return paths.map { path in
            let text = MySkillsFolder.readTextFile(folder + "/" + path)
            let parts = parts(of: text ?? "", isSkillFile: path == Skill.skillFileName)
            return File(path: path, header: parts.header, body: parts.body, disk: text)
        }
    }

    /// The text of each skill file in a folder, read as the editor reads
    /// them (no link followed); files that can't be read are left out.
    static func textOnDisk(in folder: String) -> [(path: String, text: String)] {
        readFiles(in: folder).compactMap { file in file.disk.map { (path: file.path, text: $0) } }
    }

    /// A file's header and body: SKILL.md splits; a reference is all body.
    private static func parts(of text: String, isSkillFile: Bool) -> (header: String, body: String) {
        isSkillFile ? split(text) : ("", text)
    }

    /// SKILL.md's header block and its body. A text whose header never ends
    /// is all body: it opens in the text pane, and the header pane says so
    /// until the owner closes it there and saves, which splits it again.
    static func split(_ text: String) -> (header: String, body: String) {
        guard let end = SkillFrontmatter.headerEnd(in: text) else { return ("", text) }
        return (String(text[..<end]), String(text[end...]))
    }

    var skillFile: File {
        files.first { $0.isSkillFile } ?? File(path: Skill.skillFileName, header: "", body: "", disk: nil)
    }

    var selectedFile: File {
        files.first { $0.path == selectedPath } ?? skillFile
    }

    var references: [File] {
        files.filter { !$0.isSkillFile }
    }

    var hasUnsavedChanges: Bool {
        files.contains(where: \.isDirty)
    }

    /// Every file's bytes, as the drafts stand.
    var totalBytes: Int {
        files.reduce(0) { $0 + $1.byteCount }
    }

    /// Typing changes one part only; nothing is split again until a read.
    func setBody(_ body: String, of path: String) {
        guard let index = files.firstIndex(where: { $0.path == path }), files[index].body != body else { return }
        files[index].body = body
    }

    func setHeader(_ header: String) {
        guard let index = files.firstIndex(where: \.isSkillFile), files[index].header != header else { return }
        files[index].header = header
    }

    // MARK: Header

    /// The header as the exact reader reads it, or why it can't. It reads
    /// the header part alone, which must end at its closing line: joined,
    /// that line always ends in a line break, so the body can't change how
    /// it reads. With no header part, the header (if any) is at the start
    /// of the body, which is then the whole saved text.
    var parsedHeader: Result<SkillFrontmatter, SkillFrontmatter.Refusal> {
        let file = skillFile
        guard !file.header.isEmpty else { return SkillFrontmatter.parse(file.body) }
        switch SkillFrontmatter.parse(file.header) {
        case .failure(.missingHeader):
            return .failure(.noOpeningLine)
        case .success(let header) where header.bodyStart != file.header.endIndex:
            return .failure(.textAfterClosingLine)
        case let read:
            return read
        }
    }

    /// True when SKILL.md doesn't start a header at all, so one can be
    /// added: no header part, and no `---` line opening the body. A header
    /// part the reader refuses stays in the YAML with its reason instead.
    var lacksHeader: Bool {
        skillFile.header.isEmpty && parsedHeader == .failure(.missingHeader)
    }

    /// The header is at the start of the body, so it is edited there until
    /// a save splits it off.
    var headerIsInBody: Bool {
        skillFile.header.isEmpty && !lacksHeader
    }

    var headerIsReadable: Bool {
        if case .success = parsedHeader { return true }
        return false
    }

    var name: String {
        (try? parsedHeader.get())?.name ?? ""
    }

    var descriptionText: String {
        (try? parsedHeader.get())?.description ?? ""
    }

    /// Sets one header value, changing that entry alone, in whichever part
    /// holds the header. False when the header can't be read or can't hold
    /// the value exactly.
    @discardableResult
    func setHeaderValue(_ key: String, to value: String) -> Bool {
        let file = skillFile
        let source = headerIsInBody ? file.body : file.header
        guard case .success(let parsed) = parsedHeader,
              let updated = parsed.setting(key, to: value, in: source) else { return false }
        if headerIsInBody {
            setBody(updated, of: file.path)
        } else {
            setHeader(updated)
        }
        return true
    }

    /// Gives a SKILL.md without a header one, named after its folder, the
    /// name written so it reads back as text (a folder named `2026` too).
    func addHeader() {
        guard lacksHeader else { return }
        let folderName = (folder as NSString).lastPathComponent
        let skeleton = "---\nname: my-skill\ndescription: \"\"\n---\n"
        let header = Skill.isValidName(folderName)
            ? (try? SkillFrontmatter.parse(skeleton).get())?.setting("name", to: folderName, in: skeleton)
            : nil
        setHeader(header ?? skeleton)
        showsRawHeader = false
    }

    // MARK: References

    /// Adds a new, unsaved reference file and opens it. Returns why it
    /// can't be added, or nil.
    func addReference(named rawName: String) -> String? {
        var name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.lowercased().hasSuffix(".md") { name += ".md" }
        let path = MySkillsFolder.referencesFolder + "/" + name
        guard MySkillsFolder.normalizedFile(path) != nil else {
            return "Use a name like guide.md, without slashes."
        }
        guard !files.contains(where: { $0.path.lowercased() == path.lowercased() }) else {
            return "This skill already has \(path)."
        }
        let title = (name as NSString).deletingPathExtension
        files.append(File(path: path, header: "", body: "# \(title)\n\n", disk: nil))
        selectedPath = path
        return nil
    }

    // MARK: Saving

    /// The text each unsaved file should be saved with, and what it expects
    /// on disk.
    var unsaved: [(path: String, text: String, expected: String?)] {
        files.filter(\.isDirty).map { ($0.path, $0.text, $0.disk) }
    }

    /// Records a successful save of `path` with `text`, split again as the
    /// reader now finds it.
    func didSave(_ path: String, text: String) {
        guard let index = files.firstIndex(where: { $0.path == path }) else { return }
        files[index].disk = text
        files[index].conflict = nil
        let parts = Self.parts(of: text, isSkillFile: files[index].isSkillFile)
        files[index].header = parts.header
        files[index].body = parts.body
        if files[index].isSkillFile { settleHeaderMode() }
    }

    /// Follows a rename MacRemote made: the drafts stay, now for `folder`.
    /// The next read of the disk shows the renamed SKILL.md, as a conflict
    /// when SKILL.md has unsaved edits.
    func move(to folder: String) {
        let oldName = (self.folder as NSString).lastPathComponent
        self.folder = folder
        skillID = Skill.mySkillsID(folder: folder)
        // A draft still naming the old folder would rename it back on save,
        // so it takes the new name; the conflict then holds only real edits.
        let newName = (folder as NSString).lastPathComponent
        if skillFile.isDirty, name == oldName, oldName != newName {
            setHeaderValue("name", to: newName)
        }
    }

    /// Puts every file back as it is on disk now, including text that
    /// arrived as a conflict; unsaved new files and references removed on
    /// disk go.
    func revert() {
        files = files.compactMap { file in
            var source = file.conflict ?? file.disk
            if file.conflict == "", !FileManager.default.fileExists(atPath: folder + "/" + file.path) {
                source = file.isSkillFile ? file.disk : nil
            }
            guard let disk = source else { return nil }
            var reverted = file
            reverted.disk = disk
            let parts = Self.parts(of: disk, isSkillFile: file.isSkillFile)
            reverted.header = parts.header
            reverted.body = parts.body
            reverted.conflict = nil
            return reverted
        }
        if !files.contains(where: { $0.path == selectedPath }) { selectedPath = Skill.skillFileName }
        saveMessage = nil
        settleHeaderMode()
    }

    // MARK: Changes on disk

    /// Reads the files again after My Skills changed. A file without unsaved
    /// edits takes the new text; one with edits keeps them and records the
    /// disk's text as a conflict for the owner to settle. Reference files
    /// that appeared are added; ones that left go unless they have edits.
    func syncWithDisk() {
        let onDisk = Self.readFiles(in: folder)
        var synced = [File]()
        for var file in files {
            guard let fresh = onDisk.first(where: { $0.path == file.path }) else {
                // Gone from disk. Unsaved work stays, as a new file.
                if file.isDirty || file.disk == nil || file.isSkillFile {
                    if file.disk != nil, file.isDirty { file.conflict = "" }
                    synced.append(file)
                }
                continue
            }
            if fresh.disk == file.disk {
                synced.append(file)
            } else if !file.isDirty || fresh.disk == file.text {
                synced.append(fresh)
            } else {
                file.conflict = fresh.disk ?? ""
                synced.append(file)
            }
        }
        for fresh in onDisk where !synced.contains(where: { $0.path == fresh.path }) {
            synced.append(fresh)
        }
        files = synced
        if !files.contains(where: { $0.path == selectedPath }) { selectedPath = Skill.skillFileName }
        settleHeaderMode()
    }

    /// Settles a conflict by keeping the draft: the next save writes it
    /// over what is on disk now.
    func keepDraft(_ path: String) {
        guard let index = files.firstIndex(where: { $0.path == path }), let conflict = files[index].conflict else { return }
        files[index].disk = conflict.isEmpty && !FileManager.default.fileExists(atPath: folder + "/" + path) ? nil : conflict
        files[index].conflict = nil
    }

    /// Settles a conflict by taking the disk's text. A reference removed on
    /// disk leaves the editor with its draft.
    func useDisk(_ path: String) {
        guard let index = files.firstIndex(where: { $0.path == path }), let conflict = files[index].conflict else { return }
        if conflict.isEmpty, !files[index].isSkillFile, !FileManager.default.fileExists(atPath: folder + "/" + path) {
            files.remove(at: index)
            if selectedPath == path { selectedPath = Skill.skillFileName }
            return
        }
        let parts = Self.parts(of: conflict, isSkillFile: files[index].isSkillFile)
        files[index].header = parts.header
        files[index].body = parts.body
        files[index].disk = conflict
        files[index].conflict = nil
        if files[index].isSkillFile { settleHeaderMode() }
    }

    /// Records that a save found the file changed on disk.
    func markConflict(_ path: String) {
        guard let index = files.firstIndex(where: { $0.path == path }) else { return }
        files[index].conflict = MySkillsFolder.readTextFile(folder + "/" + path) ?? ""
    }
}
