import Foundation

/// A SKILL.md frontmatter block, read exactly (SPEC D84).
///
/// MacRemote serves a skill's frontmatter as JSON next to the file, so the two
/// must agree. It reads a small, documented part of YAML and refuses
/// everything else with a sentence the owner can read, rather than guess:
///
/// - The block opens with a `---` line at the very start of the file and ends
///   at the next `---` line that starts in the first column. Lines end in
///   `\n` or `\r\n`.
/// - Top-level `key: value` entries, one per key. A key is plain or quoted,
///   and may have spaces before its colon.
/// - A value is a plain, single-quoted, or double-quoted scalar on one line,
///   with an optional `# comment`; a `|` or `>` block scalar with an optional
///   `-` or `+` chomping indicator; a block map or a `- ` list below it, more
///   indented, whose values are any of these (a list item may open a map:
///   `- pattern: …`; a key's list may also start at the key's own indent,
///   as YAML writers put it); or a flow list or map on one line (`["a", "b"]`,
///   `{key: value}`) of scalars and flow collections. Lines are indented with
///   spaces; YAML readers refuse a tab there, so this reader does too. Values
///   nest at most `maximumNesting` deep.
/// - A `# comment` line may sit at any indent, inside a value too. One
///   indented less than a block scalar ends it.
/// - Spaces and tabs separate; any other space, such as a no-break space,
///   is part of a key or value.
/// - A plain `true` or `false` is a boolean, `null` or `~` is null, and a
///   decimal integer is a number, as YAML reads them. A plain value that YAML
///   versions read differently (floats, `yes`, `0755`, dates) is refused.
///
/// The reader also keeps the block's boundaries and where each entry sits, so
/// MacRemote inserts its note after the real closing line, renames a skill by
/// replacing its `name` entry, and the skill editor (SPEC D90) changes one
/// value by replacing that entry alone, never by searching the text.
struct SkillFrontmatter: Equatable, Sendable {
    /// Why a header cannot be read exactly, as one sentence for the owner.
    struct Refusal: Error, Equatable, Sendable {
        let reason: String

        /// The text doesn't start with a `---` line.
        static let missingHeader = Refusal(reason: "It has no header.")
        /// It starts with one, and no closing `---` line follows.
        static let neverEnds = Refusal(reason: "Its header never ends.")
        /// The skill editor's header text doesn't start with a `---` line.
        static let noOpeningLine = Refusal(reason: "Its first line must be ---.")
        /// The skill editor's header text goes on past its closing line.
        static let textAfterClosingLine = Refusal(reason: "Its closing --- line must be its last line. Move anything after it to the text below.")
    }

    /// Where one top-level entry sits in the text, and how its value is
    /// written, so an edit can keep that style.
    struct Entry: Equatable, Sendable {
        /// From the key to the end of the value's last line, without the
        /// line ending. Comment lines after the value are not in it; the
        /// blank lines a `|+` or `>+` block keeps are.
        let range: Range<String.Index>
        /// The key as written, through its colon (`description:`).
        let keyText: String
        /// `|` or `>` with its chomping indicator, for a block scalar.
        let blockIndicator: String?
        /// The spaces before a block scalar's content lines.
        let blockIndent: Int
        /// `"` or `'` for a quoted scalar.
        let quote: Character?
    }

    let fields: [String: JSONValue]
    /// Where the line after the closing `---` starts.
    let bodyStart: String.Index
    /// Where the closing `---` line starts: a new entry goes just before it.
    let closingLineStart: String.Index
    /// The closing line's own line ending, used for inserted lines.
    let lineEnding: String
    /// Every top-level entry, by key.
    let entries: [String: Entry]

    /// The whole `name` entry, from its key to the end of its value.
    var nameEntry: Range<String.Index>? { entries["name"]?.range }

    var name: String? {
        if case .string(let name) = fields["name"] { return name }
        return nil
    }

    var description: String? {
        if case .string(let description) = fields["description"] { return description }
        return nil
    }

    // MARK: Edits

    /// `text` with `paragraph` as the first paragraph after the block.
    /// `text` must be the text this header was read from.
    func insertingParagraph(_ paragraph: String, into text: String) -> String {
        var head = String(text[..<bodyStart])
        let body = text[bodyStart...]
        // By byte: Swift reads `\r\n` as one Character, which is not "\n".
        if head.utf8.last != UInt8(ascii: "\n") {
            head += lineEnding
        }
        let separator = body.utf8.first == UInt8(ascii: "\n") || body.hasPrefix("\r\n") ? "" : lineEnding
        return head + lineEnding + paragraph + lineEnding + separator + body
    }

    /// `text` with its `name` entry replaced by `name: <name>`, or nil when
    /// the header has none. `text` must be the text this header was read from.
    func renaming(_ text: String, to name: String) -> String? {
        guard let nameEntry else { return nil }
        return text.replacingCharacters(in: nameEntry, with: "name: \(name)")
    }

    /// `text` with the string `value` under `key`: that entry replaced, or a
    /// new entry added as the block's last line. The value keeps the entry's
    /// own style (plain, quoted, or a `|`/`>` block) when that reads back
    /// exactly, and is otherwise written plain or double-quoted. Every other
    /// byte of `text` stays as it was. Nil when no form reads back as this
    /// header with only `key` changed, or for a new key that is not a plain
    /// key. `text` must be the text this header was read from.
    func setting(_ key: String, to value: String, in text: String) -> String? {
        var expected = fields
        expected[key] = .string(value)
        let entry = entries[key]
        if entry == nil, !Self.isPlainKey(key) { return nil }
        for form in Self.forms(of: value, entry: entry, lineEnding: lineEnding) {
            let replaced: String
            if let entry {
                replaced = text.replacingCharacters(in: entry.range, with: entry.keyText + form)
            } else {
                var copy = text
                copy.insert(contentsOf: key + ":" + form + lineEnding, at: closingLineStart)
                replaced = copy
            }
            if case .success(let reread) = Self.parse(replaced), reread.fields == expected {
                return replaced
            }
        }
        return nil
    }

    /// Ways to write `value` after a key's colon, best first: the entry's
    /// own style, then plain, then double-quoted, which can hold any text.
    private static func forms(of value: String, entry: Entry?, lineEnding: String) -> [String] {
        var forms = [String]()
        if let indicator = entry?.blockIndicator.flatMap(\.first),
           let block = blockForm(of: value, folded: indicator == ">", indent: entry?.blockIndent ?? 2, lineEnding: lineEnding) {
            forms.append(block)
        }
        let singleLine = !value.contains("\n") && !value.contains("\r")
        if entry?.quote == "'", singleLine {
            forms.append(" '" + value.replacingOccurrences(of: "'", with: "''") + "'")
        }
        if entry?.quote == "\"" {
            forms.append(" " + doubleQuoted(value))
        }
        if singleLine {
            forms.append(" " + value)
        }
        forms.append(" " + doubleQuoted(value))
        return forms
    }

    /// A `|` or `>` block holding `value`, its chomping indicator chosen by
    /// the value's trailing line breaks. A folded block wraps at about 80
    /// columns. Nil when the value can't be folded (it has line breaks,
    /// tabs, or runs of spaces).
    private static func blockForm(of value: String, folded: Bool, indent: Int, lineEnding: String) -> String? {
        var content = Substring(value)
        var trailing = 0
        while content.hasSuffix("\n") {
            content = content.dropLast()
            trailing += 1
        }
        guard !content.isEmpty else { return nil }
        let chomping = trailing == 0 ? "-" : trailing == 1 ? "" : "+"
        let pad = String(repeating: " ", count: max(indent, 1))
        var lines: [Substring]
        if folded {
            guard !content.contains("\n"), !content.contains("\t"), !content.contains("  "),
                  !content.hasPrefix(" "), !content.hasSuffix(" ") else { return nil }
            let width = max(40, 80 - pad.count)
            lines = []
            var line = ""
            for word in content.split(separator: " ") {
                if !line.isEmpty, line.count + 1 + word.count > width {
                    lines.append(Substring(line))
                    line = ""
                }
                line += (line.isEmpty ? "" : " ") + word
            }
            lines.append(Substring(line))
        } else {
            lines = content.split(separator: "\n", omittingEmptySubsequences: false)
        }
        let extra = Array(repeating: Substring(""), count: max(trailing - 1, 0))
        let body = (lines + extra).map { $0.isEmpty ? "" : pad + $0 }.joined(separator: lineEnding)
        return " " + (folded ? ">" : "|") + chomping + lineEnding + body
    }

    /// `value` as a double-quoted scalar, which this reader reads back
    /// exactly whatever it holds.
    private static func doubleQuoted(_ value: String) -> String {
        var quoted = "\""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\\": quoted += "\\\\"
            case "\"": quoted += "\\\""
            case "\n": quoted += "\\n"
            case "\t": quoted += "\\t"
            case "\r": quoted += "\\r"
            default:
                if scalar.value < 0x20 || scalar.value == 0x7F {
                    quoted += String(format: "\\u%04X", scalar.value)
                } else {
                    quoted.unicodeScalars.append(scalar)
                }
            }
        }
        return quoted + "\""
    }

    /// Where the header block ends, just after its closing `---` line, by
    /// the delimiter rule alone, even when its entries can't be read. Nil
    /// without an opening and a closing line. The skill editor splits a
    /// SKILL.md there, so a header the reader refuses still opens.
    static func headerEnd(in text: String) -> String.Index? {
        let lines = Line.headerLines(text)
        guard let opening = lines.first, opening.isDelimiter,
              let closing = lines.dropFirst().first(where: \.isDelimiter) else { return nil }
        return closing.end
    }

    // MARK: Reading

    /// How deep values may nest, block and flow levels together. A deeper
    /// header is refused, so no header can run the reader out of stack.
    static let maximumNesting = 32

    /// Reads the frontmatter at the start of `text`.
    static func parse(_ text: String) -> Result<SkillFrontmatter, Refusal> {
        let lines = Line.headerLines(text)
        guard let opening = lines.first, opening.isDelimiter else {
            return .failure(.missingHeader)
        }
        guard let closingIndex = lines.indices.dropFirst().first(where: { lines[$0].isDelimiter }) else {
            return .failure(.neverEnds)
        }
        let block = Array(lines[1..<closingIndex])
        // A lone carriage return, and the three other characters YAML 1.1
        // readers end a line at (U+0085, U+2028, U+2029): this reader would
        // see one value where they see more entries.
        let otherLineBreaks: Set<Unicode.Scalar> = ["\u{85}", "\u{2028}", "\u{2029}"]
        if let lone = block.first(where: {
            $0.text.contains("\r") || $0.text.unicodeScalars.contains(where: otherLineBreaks.contains)
        }) {
            return .failure(unreadable(lone))
        }
        do {
            let (fields, entries) = try readEntries(block, in: text)
            let closing = lines[closingIndex]
            return .success(SkillFrontmatter(
                fields: fields,
                bodyStart: closing.end,
                closingLineStart: closing.start,
                lineEnding: closing.hasCRLF ? "\r\n" : "\n",
                entries: entries
            ))
        } catch let refusal as Refusal {
            return .failure(refusal)
        } catch {
            return .failure(Refusal(reason: "Its header can't be read."))
        }
    }

    private static func readEntries(_ block: [Line], in text: String) throws -> ([String: JSONValue], [String: Entry]) {
        var fields = [String: JSONValue]()
        var entries = [String: Entry]()
        var index = 0
        while index < block.count {
            let line = block[index]
            if line.isBlank || line.isComment {
                index += 1
                continue
            }
            guard !line.isIndented else { throw unreadable(line) }
            let (key, rest) = try splitEntry(line)
            guard fields[key] == nil else {
                throw Refusal(reason: "Its header names \(key) twice.")
            }
            // The entry's value may continue on the indented and blank lines
            // below, and past comment lines at the left edge when more of it follows.
            var end = index + 1
            while end < block.count {
                if block[end].isBlank || block[end].isIndented || isListItem(block[end].text) {
                    end += 1
                    continue
                }
                guard block[end].isComment,
                      let next = block[end...].firstIndex(where: { !$0.isBlank && !$0.isComment }),
                      block[next].isIndented || isListItem(block[next].text) else { break }
                end = next
            }
            let children = Array(block[(index + 1)..<end])
            fields[key] = try value(after: rest, children: children, line: line)
            let valueHeader = rest.drop { $0 == " " || $0 == "\t" }
            let isBlock = valueHeader.first == "|" || valueHeader.first == ">"
            let indicator = isBlock ? String(valueHeader.prefix { $0 != " " && $0 != "\t" }) : nil
            // The entry ends with its value: a block's last content line, or
            // with `+` its last kept blank line; any other value's last line
            // that is not a comment, so an edit keeps the comments below it.
            let last: Line
            if let indicator {
                // A comment indented less than the block ends it.
                let blockIndent = children.first { !$0.isBlank }?.indent ?? 0
                let body = children.prefix { $0.isBlank || $0.indent >= blockIndent }
                last = (indicator.contains("+") ? body.last : body.last { !$0.isBlank }) ?? line
            } else {
                last = children.last { !$0.isBlank && !$0.isComment } ?? line
            }
            entries[key] = Entry(
                range: line.start..<last.contentEnd,
                keyText: String(text[line.start..<rest.startIndex]),
                blockIndicator: indicator,
                blockIndent: children.first { !$0.isBlank }?.indent ?? 0,
                quote: valueHeader.first.flatMap { $0 == "\"" || $0 == "'" ? $0 : nil }
            )
            index = end
        }
        return (fields, entries)
    }

    private static func value(after rest: Substring, children: [Line], line: Line) throws -> JSONValue {
        try value(rest.drop { $0 == " " || $0 == "\t" }, children: children, parent: 0, line: line, depth: 1)
    }

    /// The value that starts at `header` on `line` and may go on in
    /// `children`, the lines below it (blank and comment lines included).
    /// `parent` is the indent of the key or `-` it belongs to: anything
    /// below must be indented further.
    private static func value(_ header: Substring, children: [Line], parent: Int, line: Line, depth: Int) throws -> JSONValue {
        guard depth <= maximumNesting else { throw tooDeep(line) }
        if let style = header.first, style == "|" || style == ">" {
            return .string(try blockScalar(header: header, children: children, parent: parent, line: line))
        }
        let meaningful = children.filter { !$0.isBlank && !$0.isComment }
        if let first = header.first, first == "[" || first == "{" {
            var rest = header
            let collection = try flowCollection(&rest, line: line, depth: depth)
            guard isEndOfValue(rest) else { throw unreadable(line) }
            guard meaningful.isEmpty else { throw unreadable(meaningful[0]) }
            return collection
        }
        if let scalar = try scalar(header, line: line) {
            // A plain or quoted value that runs on below is outside the subset.
            guard meaningful.isEmpty else { throw unreadable(meaningful[0]) }
            return scalar
        }
        guard !meaningful.isEmpty else {
            throw Refusal(reason: "Line \(line.number) of its header has no value.")
        }
        // YAML writers put a key's list at the key's own indent.
        if meaningful[0].indent == parent, isListItem(meaningful[0].text.dropFirst(parent)) {
            return .array(try list(children, indent: parent, depth: depth + 1))
        }
        return try blockCollection(children, parent: parent, depth: depth + 1)
    }

    // MARK: Block collections

    /// A block map or list made of `rows`, indented past `parent`. Its first
    /// line sets its indent; every line of it starts there or further in.
    private static func blockCollection(_ rows: [Line], parent: Int, depth: Int) throws -> JSONValue {
        guard let first = rows.first(where: { !$0.isBlank && !$0.isComment }) else {
            throw Refusal(reason: "Its header can't be read.")
        }
        guard depth <= maximumNesting else { throw tooDeep(first) }
        let indent = first.indent
        guard indent > parent else { throw unreadable(first) }
        if isListItem(first.text.dropFirst(indent)) {
            return .array(try list(rows, indent: indent, depth: depth))
        }
        return .object(try map(opening: nil, rows: rows, indent: indent, depth: depth))
    }

    /// `- ` or a lone `-`: a block list item.
    private static func isListItem(_ text: Substring) -> Bool {
        text.first == "-" && (text.dropFirst().first.map { $0 == " " } ?? true)
    }

    /// `rows` split at each line indented exactly `indent` that is not blank
    /// or a comment: the rows before the first, and each such line with the
    /// rows under it. Such a line indented less, or by a tab, is refused.
    private static func siblings(_ rows: [Line], at indent: Int) throws -> (lead: [Line], groups: [(line: Line, children: [Line])]) {
        var lead = [Line]()
        var groups = [(line: Line, children: [Line])]()
        for row in rows {
            if row.isBlank || row.isComment || row.indent > indent {
                if groups.isEmpty {
                    lead.append(row)
                } else {
                    groups[groups.count - 1].children.append(row)
                }
                continue
            }
            guard row.indent == indent, row.text.dropFirst(indent).first != "\t" else { throw unreadable(row) }
            groups.append((row, []))
        }
        return (lead, groups)
    }

    /// A block list whose `-` lines are indented `indent`.
    private static func list(_ rows: [Line], indent: Int, depth: Int) throws -> [JSONValue] {
        var items = [JSONValue]()
        for (line, children) in try siblings(rows, at: indent).groups {
            let body = line.text.dropFirst(indent)
            guard isListItem(body) else { throw unreadable(line) }
            let afterDash = body.dropFirst()
            let spaces = afterDash.prefix { $0 == " " }.count
            let item = afterDash.dropFirst(spaces)
            // A tab after the dash, or a list item that opens a list.
            if item.first == "\t" || isListItem(item) { throw unreadable(line) }
            if item.isEmpty || item.first == "#" {
                // The item is the block below the dash.
                guard children.contains(where: { !$0.isBlank && !$0.isComment }) else {
                    throw Refusal(reason: "Line \(line.number) of its header has no value.")
                }
                items.append(try blockCollection(children, parent: indent, depth: depth + 1))
            } else if let (key, rest) = try? splitEntry(line, from: item) {
                // `- key: value` opens a map whose keys line up with `key`.
                let opening = (line: line, key: key, rest: rest)
                items.append(.object(try map(opening: opening, rows: children, indent: indent + 1 + spaces, depth: depth + 1)))
            } else {
                items.append(try value(item, children: children, parent: indent, line: line, depth: depth + 1))
            }
        }
        return items
    }

    /// A block map whose keys are indented `indent`. `opening` is the first
    /// entry when it sits on a list item's line, with `rows` then the lines
    /// below that item.
    private static func map(
        opening: (line: Line, key: String, rest: Substring)?,
        rows: [Line],
        indent: Int,
        depth: Int
    ) throws -> [String: JSONValue] {
        let (lead, groups) = try siblings(rows, at: indent)
        var entries = [(line: Line, key: String, rest: Substring, children: [Line])]()
        if let opening {
            entries.append((opening.line, opening.key, opening.rest, lead))
        }
        for (line, children) in groups {
            let body = line.text.dropFirst(indent)
            if isListItem(body) {
                // A list at its key's own indent belongs to the key above.
                guard !entries.isEmpty else { throw unreadable(line) }
                entries[entries.count - 1].children += [line] + children
                continue
            }
            let (key, rest) = try splitEntry(line, from: body)
            entries.append((line, key, rest, children))
        }
        var map = [String: JSONValue]()
        for entry in entries {
            guard map[entry.key] == nil else {
                throw Refusal(reason: "Its header names \(entry.key) twice.")
            }
            let header = entry.rest.drop { $0 == " " || $0 == "\t" }
            map[entry.key] = try value(header, children: entry.children, parent: indent, line: entry.line, depth: depth)
        }
        return map
    }

    // MARK: Flow collections

    /// A flow list or map that opens at the start of `text` and closes on
    /// the same line, with `text` left just after it. Items are quoted or
    /// plain scalars and flow collections; a trailing comma, an empty item,
    /// and a plain item YAML would read as a key are refused.
    private static func flowCollection(_ text: inout Substring, line: Line, depth: Int) throws -> JSONValue {
        guard depth <= maximumNesting else { throw tooDeep(line) }
        let isList = text.first == "["
        let close: Character = isList ? "]" : "}"
        text = text.dropFirst()
        var items = [JSONValue]()
        var map = [String: JSONValue]()
        skipSeparators(&text)
        if text.first == close {
            text = text.dropFirst()
            return isList ? .array([]) : .object([:])
        }
        while true {
            skipSeparators(&text)
            if isList {
                items.append(try flowItem(&text, line: line, depth: depth))
            } else {
                let key = try flowKey(&text, line: line)
                guard map[key] == nil else { throw Refusal(reason: "Its header names \(key) twice.") }
                guard text.first == ":", text.dropFirst().first.map({ $0 == " " || $0 == "\t" }) ?? false else {
                    throw unreadable(line)
                }
                text = text.dropFirst()
                skipSeparators(&text)
                map[key] = try flowItem(&text, line: line, depth: depth)
            }
            skipSeparators(&text)
            guard let next = text.first else { throw unreadable(line) }
            text = text.dropFirst()
            if next == close { break }
            guard next == "," else { throw unreadable(line) }
        }
        return isList ? .array(items) : .object(map)
    }

    private static func flowItem(_ text: inout Substring, line: Line, depth: Int) throws -> JSONValue {
        guard let first = text.first else { throw unreadable(line) }
        if first == "[" || first == "{" {
            return try flowCollection(&text, line: line, depth: depth + 1)
        }
        if first == "\"" || first == "'" {
            guard let (value, after) = quoted(text) else { throw unreadable(line) }
            text = after
            return .string(value)
        }
        let end = text.firstIndex { ",[]{}".contains($0) } ?? text.endIndex
        let raw = text[..<end]
        let plain = trimmingSeparators(raw)
        // Indicators, a comment, or a colon YAML reads as a key.
        guard let start = plain.first, !"&*!|>%@`#'\"?:".contains(start),
              start != "-" || (plain.dropFirst().first.map { $0 != " " && $0 != "\t" } ?? false),
              !plain.contains(": "), !plain.contains(":\t"), !plain.hasSuffix(":"),
              !raw.contains(" #"), !raw.contains("\t#") else {
            throw unreadable(line)
        }
        text = text[end...]
        return try resolved(plain, line: line)
    }

    /// A flow map's key, quoted or plain, with `text` left at its colon.
    private static func flowKey(_ text: inout Substring, line: Line) throws -> String {
        if let first = text.first, first == "\"" || first == "'" {
            guard let (key, after) = quoted(text) else { throw unreadable(line) }
            text = after.drop { $0 == " " || $0 == "\t" }
            return key
        }
        guard let colon = text.firstIndex(of: ":") else { throw unreadable(line) }
        let key = trimmingSeparators(text[..<colon])
        guard !key.isEmpty, isPlainKey(key) else { throw unreadable(line) }
        text = text[colon...]
        return key
    }

    private static func skipSeparators(_ text: inout Substring) {
        text = text.drop { $0 == " " || $0 == "\t" }
    }

    // MARK: Keys

    /// The key and what follows its colon. A plain key ends at the first colon
    /// followed by a space, a tab, or the end of the line.
    private static func splitEntry(_ line: Line, from start: Substring? = nil) throws -> (String, Substring) {
        let text = start ?? line.text
        guard let first = text.first else { throw unreadable(line) }
        if first == "\"" || first == "'" {
            guard let (key, afterKey) = quoted(text) else { throw unreadable(line) }
            let rest = afterKey.drop { $0 == " " || $0 == "\t" }
            guard rest.first == ":", rest.dropFirst().first.map({ $0 == " " || $0 == "\t" }) ?? true else {
                throw unreadable(line)
            }
            return (key, rest.dropFirst())
        }
        var cursor = text.startIndex
        while cursor < text.endIndex {
            if text[cursor] == ":" {
                let next = text.index(after: cursor)
                if next == text.endIndex || text[next] == " " || text[next] == "\t" {
                    let key = trimmingSeparators(text[..<cursor])
                    guard !key.isEmpty, isPlainKey(key) else { throw unreadable(line) }
                    return (key, text[next...])
                }
            }
            cursor = text.index(after: cursor)
        }
        throw unreadable(line)
    }

    private static func isPlainKey(_ key: String) -> Bool {
        guard let first = key.unicodeScalars.first,
              CharacterSet.alphanumerics.contains(first) || first == "_" else { return false }
        return !key.contains { "#'\"{}[],&*!|>%@`".contains($0) }
    }

    // MARK: Scalars

    /// A one-line scalar, or nil when the value is empty (a comment alone
    /// counts as empty).
    private static func scalar(_ value: Substring, line: Line) throws -> JSONValue? {
        guard let first = value.first, first != "#" else { return nil }
        if first == "\"" || first == "'" {
            guard let (text, after) = quoted(value), isEndOfValue(after) else { throw unreadable(line) }
            return .string(text)
        }
        // Indicators that start something other than a plain scalar.
        if "[]{}&*!|>%@`,".contains(first) { throw unreadable(line) }
        if "-?:".contains(first), value.dropFirst().first.map({ $0 == " " || $0 == "\t" }) ?? true {
            throw unreadable(line)
        }
        var plain = value
        if let comment = plain.indices.first(where: { index in
            plain[index] == "#" && index > plain.startIndex
                && (plain[plain.index(before: index)] == " " || plain[plain.index(before: index)] == "\t")
        }) {
            plain = plain[..<comment]
        }
        let text = trimmingSeparators(plain)
        if text.contains(": ") || text.contains(":\t") || text.hasSuffix(":") {
            throw unreadable(line)
        }
        return try resolved(text, line: line)
    }

    /// `text` without the spaces and tabs around it. YAML separates with
    /// those two alone, so any other space (a no-break space) is text.
    private static func trimmingSeparators(_ text: Substring) -> String {
        let isSeparator: (Character) -> Bool = { $0 == " " || $0 == "\t" }
        return String(text.drop(while: isSeparator).reversed().drop(while: isSeparator).reversed())
    }

    /// The plain-scalar forms YAML types as something other than text, built
    /// once: building a pattern costs far more than matching it.
    private enum Pattern {
        nonisolated(unsafe) static let integer = /[-+]?(0|[1-9][0-9]{0,14})/
        nonisolated(unsafe) static let float = /[-+]?(\.[0-9]+|[0-9][0-9_]*(\.[0-9_]*)?)([eE][-+]?[0-9]+)?/
        nonisolated(unsafe) static let special = /[-+]?\.(inf|Inf|INF)|\.(nan|NaN|NAN)/
        nonisolated(unsafe) static let radix = /[-+]?0([xX][0-9a-fA-F_]+|[oO][0-7_]+|[bB][01_]+)/
        nonisolated(unsafe) static let sexagesimal = /[-+]?[0-9][0-9_]*(:[0-5]?[0-9])+(\.[0-9_]*)?/
        /// A date or timestamp as YAML 1.1 reads it; a date followed by other
        /// words is text.
        nonisolated(unsafe) static let timestamp =
            /[0-9]{4}-[0-9]{1,2}-[0-9]{1,2}(([Tt]|[ \t]+)[0-9]{1,2}:[0-9]{2}:[0-9]{2}(\.[0-9]*)?([ \t]*(Z|[-+][0-9]{1,2}(:[0-9]{2})?))?)?/
    }

    /// A plain scalar as YAML types it, refusing the forms YAML versions disagree on.
    private static func resolved(_ text: String, line: Line) throws -> JSONValue {
        switch text {
        case "true", "True", "TRUE":
            return .bool(true)
        case "false", "False", "FALSE":
            return .bool(false)
        case "null", "Null", "NULL", "~":
            return .null
        case "yes", "Yes", "YES", "no", "No", "NO", "on", "On", "ON", "off", "Off", "OFF", "y", "Y", "n", "N":
            throw unreadable(line)
        default:
            break
        }
        // Every number, date, and time form has a digit, or starts with a
        // dot (`.inf`, `.nan`); anything else is text, without the patterns.
        let utf8 = text.utf8
        let dot = UInt8(ascii: ".")
        guard utf8.contains(where: { $0 >= UInt8(ascii: "0") && $0 <= UInt8(ascii: "9") })
            || utf8.first == dot || utf8.dropFirst().first == dot else {
            return .string(text)
        }
        if text.wholeMatch(of: Pattern.integer) != nil, let number = Double(text) {
            return .number(number)
        }
        let numberLike = text.wholeMatch(of: Pattern.float) != nil
            || text.wholeMatch(of: Pattern.special) != nil
            || text.wholeMatch(of: Pattern.radix) != nil
            || text.wholeMatch(of: Pattern.sexagesimal) != nil
            || text.wholeMatch(of: Pattern.timestamp) != nil
        if numberLike { throw unreadable(line) }
        return .string(text)
    }

    /// A quoted scalar at the start of `value` and what follows it, or nil
    /// when it does not close on this line or uses an escape outside the subset.
    private static func quoted(_ value: Substring) -> (String, Substring)? {
        guard let quote = value.first else { return nil }
        var result = String.UnicodeScalarView()
        var scalars = value.unicodeScalars.dropFirst()
        while let scalar = scalars.first {
            scalars = scalars.dropFirst()
            if quote == "'" {
                if scalar == "'" {
                    guard scalars.first == "'" else { return (String(result), Substring(scalars)) }
                    scalars = scalars.dropFirst()
                }
                result.append(scalar)
                continue
            }
            if scalar == "\"" { return (String(result), Substring(scalars)) }
            guard scalar == "\\" else {
                result.append(scalar)
                continue
            }
            guard let escape = scalars.first else { return nil }
            scalars = scalars.dropFirst()
            let simple: [Unicode.Scalar: Unicode.Scalar] = [
                "\\": "\\", "\"": "\"", "/": "/", "n": "\n", "t": "\t", "\t": "\t",
                "r": "\r", "0": "\0", "b": "\u{08}", "f": "\u{0C}", " ": " "
            ]
            if let replacement = simple[escape] {
                result.append(replacement)
                continue
            }
            let lengths: [Unicode.Scalar: Int] = ["x": 2, "u": 4, "U": 8]
            // `prefix(_:).count`, not `count`: counting the rest is O(n).
            guard let digits = lengths[escape], scalars.prefix(digits).count == digits,
                  scalars.prefix(digits).allSatisfy(\.properties.isASCIIHexDigit),
                  let code = UInt32(String(String.UnicodeScalarView(scalars.prefix(digits))), radix: 16),
                  let decoded = Unicode.Scalar(code) else { return nil }
            scalars = scalars.dropFirst(digits)
            result.append(decoded)
        }
        return nil
    }

    /// Nothing but spaces, or spaces and a comment, follows a quoted value.
    private static func isEndOfValue(_ rest: Substring) -> Bool {
        let trimmed = rest.drop { $0 == " " || $0 == "\t" }
        return trimmed.isEmpty || (trimmed.first == "#" && trimmed.startIndex != rest.startIndex)
    }

    // MARK: Block scalars

    /// A `|` (literal) or `>` (folded) block scalar. Its content is every
    /// following line indented at least as far as its first non-empty line,
    /// which must be indented past `parent` with spaces: YAML readers refuse
    /// a tab there.
    private static func blockScalar(header: Substring, children: [Line], parent: Int, line: Line) throws -> String {
        let isFolded = header.first == ">"
        var indicator = header.dropFirst()
        var chomping: Character?
        if let first = indicator.first, first == "-" || first == "+" {
            chomping = first
            indicator = indicator.dropFirst()
        }
        guard isEndOfValue(indicator) || indicator.isEmpty else { throw unreadable(line) }

        let texts = children.map { String($0.text) }
        let isEmpty: (String) -> Bool = { $0.allSatisfy { $0 == " " } }
        guard let firstContent = texts.firstIndex(where: { !isEmpty($0) }) else {
            throw Refusal(reason: "Line \(line.number) of its header has no value.")
        }
        let indent = texts[firstContent].prefix { $0 == " " }.count
        guard indent > parent, texts[firstContent].dropFirst(indent).first != "\t" else {
            throw unreadable(children[firstContent])
        }
        var content = [String?]()
        var isEnded = false
        for (offset, text) in texts.enumerated() {
            if isEnded {
                // Only blank and comment lines follow the comment that ended
                // it, indented with spaces: YAML readers refuse a tab there.
                guard isEmpty(text) || text.drop(while: { $0 == " " }).first == "#" else {
                    throw unreadable(children[offset])
                }
                continue
            }
            if isEmpty(text) {
                if text.count <= indent {
                    content.append(nil)
                } else if !isFolded, offset > firstContent {
                    // Spaces past the indent are text in a literal block.
                    content.append(String(text.dropFirst(indent)))
                } else {
                    throw unreadable(children[offset])
                }
                continue
            }
            let spaces = text.prefix { $0 == " " }.count
            if spaces < indent, text.dropFirst(spaces).first == "#" {
                // A comment indented less than the block ends it.
                isEnded = true
                continue
            }
            guard text.prefix(indent).allSatisfy({ $0 == " " }) else {
                throw unreadable(children[offset])
            }
            let body = String(text.dropFirst(indent))
            // A folded line that starts with white space keeps its line
            // breaks in YAML; that rule is outside the subset.
            if isFolded, let first = body.first, first == " " || first == "\t" {
                throw unreadable(children[offset])
            }
            content.append(body)
        }

        let lastContent = content.lastIndex { $0 != nil } ?? 0
        let trailingEmpty = content.count - lastContent - 1
        let lines = content[...lastContent]
        var value: String
        if isFolded {
            value = ""
            var pendingBreaks = 0
            var started = false
            for line in lines {
                guard let line else {
                    pendingBreaks += 1
                    continue
                }
                if started {
                    value += pendingBreaks == 0 ? " " : String(repeating: "\n", count: pendingBreaks)
                } else {
                    value += String(repeating: "\n", count: pendingBreaks)
                    started = true
                }
                pendingBreaks = 0
                value += line
            }
        } else {
            value = lines.map { $0 ?? "" }.joined(separator: "\n")
        }
        switch chomping {
        case "-": return value
        case "+": return value + "\n" + String(repeating: "\n", count: trailingEmpty)
        default: return value + "\n"
        }
    }

    private static func tooDeep(_ line: Line) -> Refusal {
        Refusal(reason: "Line \(line.number) of its header nests deeper than MacRemote reads.")
    }

    private static func unreadable(_ line: Line) -> Refusal {
        Refusal(reason: "Line \(line.number) of its header uses YAML that MacRemote doesn't read.")
    }
}

/// One line of a SKILL.md, without its line ending.
private struct Line {
    let start: String.Index
    let contentEnd: String.Index
    let end: String.Index
    let text: Substring
    /// 1-based, counting the opening `---` as line 1.
    let number: Int
    let hasCRLF: Bool

    var isDelimiter: Bool {
        text.hasPrefix("---") && text.dropFirst(3).allSatisfy { $0 == " " || $0 == "\t" }
    }

    var isBlank: Bool { text.allSatisfy { $0 == " " || $0 == "\t" } }

    var isComment: Bool { text.drop { $0 == " " || $0 == "\t" }.first == "#" }

    var isIndented: Bool { text.first == " " || text.first == "\t" }

    var indent: Int { text.prefix { $0 == " " }.count }

    /// The lines a header reader needs: through the closing `---` line, or
    /// only the first line when it doesn't open a header. A long body is
    /// never split, so reading a header costs the header's length.
    static func headerLines(_ text: String) -> [Line] {
        split(text) { lines in
            guard let first = lines.first, first.isDelimiter else { return true }
            return lines.count > 1 && lines[lines.count - 1].isDelimiter
        }
    }

    /// Splits on `\n` in the UTF-8 bytes, dropping a `\r` before it, so a
    /// `\r\n` pair (one Character in Swift) still ends a line. Stops once
    /// `isDone` says the lines so far are enough.
    static func split(_ text: String, isDone: ([Line]) -> Bool = { _ in false }) -> [Line] {
        var lines = [Line]()
        let utf8 = text.utf8
        var start = utf8.startIndex
        while start < utf8.endIndex {
            let newline = utf8[start...].firstIndex(of: UInt8(ascii: "\n"))
            let end = newline.map { utf8.index(after: $0) } ?? utf8.endIndex
            var contentEnd = newline ?? utf8.endIndex
            var hasCRLF = false
            if let newline, newline > start, utf8[utf8.index(before: newline)] == UInt8(ascii: "\r") {
                contentEnd = utf8.index(before: newline)
                hasCRLF = true
            }
            lines.append(Line(
                start: start,
                contentEnd: contentEnd,
                end: end,
                text: text[start..<contentEnd],
                number: lines.count + 1,
                hasCRLF: hasCRLF
            ))
            if isDone(lines) { break }
            start = end
        }
        return lines
    }
}
