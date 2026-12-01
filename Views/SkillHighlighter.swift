import Foundation

/// Reads a skill file the way an assistant will use it (SPEC D90), for the
/// skill editor: the heading outline, code, and the three things only a
/// MacRemote editor can check against the real Mac. A `references/<file>.md`
/// mention either names a file this skill has or one it doesn't. A
/// `skill://` address either is one apps get or isn't. A MacRemote tool id
/// or name is shared, not shared (an app can't call it), or, for an id that
/// looks like one of MacRemote's but matches none, unknown: it starts like
/// a MacRemote id (`filesystem_raed_file`) or is a typo away from one
/// (`filesytem_write_file`), never just any snake_case word.
///
/// One pass over the lines plus three searches over the whole text, so a
/// 100 KB file is read in a few milliseconds. Ranges are UTF-16, as AppKit
/// text views count.
struct SkillHighlighter {
    enum Mode: Sendable {
        /// SKILL.md's body or a reference file.
        case markdown
        /// The raw SKILL.md header, shown when the owner asks for it.
        case header
    }

    /// One MacRemote tool as the editor recognizes it.
    struct Tool: Equatable, Sendable {
        let id: String
        let name: String
        let isShared: Bool
    }

    /// What the text is checked against.
    struct Context: Equatable, Sendable {
        /// Every MacRemote tool, by id.
        var tools: [String: Tool] = [:]
        /// The reference files the skill has, as `references/<name>.md`.
        var references: Set<String> = []
        /// The `skill://` addresses of every file apps get now.
        var servedAddresses: Set<String> = []

        /// The tools by lowercased name, built once per context.
        fileprivate var toolsByName: [String: Tool] {
            Dictionary(tools.values.map { ($0.name.lowercased(), $0) }) { first, _ in first }
        }

        /// Each id's first segment, for telling a mistyped id from a word.
        fileprivate var toolPrefixes: Set<Substring> {
            Set(tools.keys.compactMap { $0.split(separator: "_").first })
        }
    }

    enum ToolState: Equatable, Sendable {
        case shared
        case notShared
        /// Looks like a MacRemote id, matches none. Carries the closest id.
        case unknown(suggestion: String?)
    }

    enum Kind: Equatable, Sendable {
        case headingMarker
        case heading(level: Int)
        case listMarker
        case inlineCode
        case codeFence
        case codeBlock
        case tool(ToolState)
        case reference(exists: Bool)
        case skillAddress(served: Bool)
        case headerDelimiter
        case headerKey
        case headerComment
    }

    struct Span: Equatable, Sendable {
        let range: NSRange
        let kind: Kind
        /// The tooltip: what the editor knows about this mention.
        var note: String? = nil
        /// A reference path a click opens.
        var reference: String? = nil
    }

    struct Heading: Equatable, Sendable, Identifiable {
        let level: Int
        let title: String
        let range: NSRange

        var id: Int { range.location }
    }

    /// A mention worth the owner's attention, for the editor's checks list.
    struct Issue: Equatable, Sendable, Identifiable {
        let message: String
        let range: NSRange

        var id: Int { range.location }
    }

    struct Analysis: Equatable, Sendable {
        var spans: [Span] = []
        var outline: [Heading] = []
        var issues: [Issue] = []
        var sharedToolCount = 0
        var referenceCount = 0
    }

    // MARK: Analysis

    static func analyze(_ text: String, mode: Mode, context: Context) -> Analysis {
        let string = text as NSString
        var analysis = Analysis()
        switch mode {
        case .header:
            analyzeHeader(string, into: &analysis)
        case .markdown:
            let protected = analyzeLines(string, into: &analysis)
            analyzeMentions(string, context: context, fenced: protected.fenced, code: protected.code, into: &analysis)
        }
        analysis.spans.sort { $0.range.location < $1.range.location }
        analysis.issues.sort { $0.range.location < $1.range.location }
        return analysis
    }

    /// Fences, headings, list markers, and inline code, line by line.
    /// Returns the fenced ranges and the inline code contents, which the
    /// mention searches treat specially.
    private static func analyzeLines(_ text: NSString, into analysis: inout Analysis) -> (fenced: [NSRange], code: [NSRange]) {
        var fenced = [NSRange]()
        var code = [NSRange]()
        var fenceStart: Int?
        var fenceMarker: unichar = 0
        let length = text.length
        var lineStart = 0
        while lineStart < length {
            var lineEnd = 0
            var contentsEnd = 0
            text.getLineStart(nil, end: &lineEnd, contentsEnd: &contentsEnd, for: NSRange(location: lineStart, length: 0))
            let line = NSRange(location: lineStart, length: contentsEnd - lineStart)
            let indent = leadingSpaces(text, line)
            let first = indent < line.length ? text.character(at: line.location + indent) : 0
            let isFence = indent <= 3 && (first == 0x60 || first == 0x7E) && repeats(text, at: line.location + indent, of: first, atLeast: 3, before: NSMaxRange(line))

            if let start = fenceStart {
                if isFence, first == fenceMarker {
                    analysis.spans.append(Span(range: line, kind: .codeFence))
                    fenced.append(NSRange(location: start, length: NSMaxRange(line) - start))
                    fenceStart = nil
                } else if line.length > 0 {
                    analysis.spans.append(Span(range: line, kind: .codeBlock))
                }
            } else if isFence {
                analysis.spans.append(Span(range: line, kind: .codeFence))
                fenceStart = line.location
                fenceMarker = first
            } else {
                analyzeLine(text, line: line, indent: indent, into: &analysis, code: &code)
            }
            lineStart = lineEnd
        }
        if let start = fenceStart {
            fenced.append(NSRange(location: start, length: length - start))
        }
        return (fenced, code)
    }

    private static func analyzeLine(_ text: NSString, line: NSRange, indent: Int, into analysis: inout Analysis, code: inout [NSRange]) {
        guard line.length > 0 else { return }
        let start = line.location + indent
        let end = NSMaxRange(line)
        // ATX heading: one to six #, then a space or the end of the line.
        var hashes = 0
        while start + hashes < end, text.character(at: start + hashes) == 0x23 { hashes += 1 }
        if indent <= 3, (1...6).contains(hashes), start + hashes == end || text.character(at: start + hashes) == 0x20 {
            let marker = NSRange(location: line.location, length: min(indent + hashes + 1, line.length))
            analysis.spans.append(Span(range: marker, kind: .headingMarker))
            let titleRange = NSRange(location: NSMaxRange(marker), length: end - NSMaxRange(marker))
            if titleRange.length > 0 {
                analysis.spans.append(Span(range: titleRange, kind: .heading(level: hashes)))
            }
            let title = text.substring(with: titleRange).trimmingCharacters(in: .whitespaces)
            analysis.outline.append(Heading(level: hashes, title: title.isEmpty ? "Untitled" : title, range: line))
        } else if start + 1 < end {
            // A list item: -, *, or + and a space, or digits, a period, and a space.
            let character = text.character(at: start)
            if (character == 0x2D || character == 0x2A || character == 0x2B), text.character(at: start + 1) == 0x20 {
                analysis.spans.append(Span(range: NSRange(location: start, length: 1), kind: .listMarker))
            } else {
                var digits = 0
                while start + digits < end, (0x30...0x39).contains(text.character(at: start + digits)) { digits += 1 }
                if digits > 0, start + digits + 1 < end, text.character(at: start + digits) == 0x2E,
                   text.character(at: start + digits + 1) == 0x20 {
                    analysis.spans.append(Span(range: NSRange(location: start, length: digits + 1), kind: .listMarker))
                }
            }
        }
        // Inline code: a run of backticks closed by a run of the same length.
        var index = line.location
        while index < end {
            guard text.character(at: index) == 0x60 else {
                index += 1
                continue
            }
            var run = 0
            while index + run < end, text.character(at: index + run) == 0x60 { run += 1 }
            var search = index + run
            var closed = false
            while search < end {
                if text.character(at: search) == 0x60 {
                    var closing = 0
                    while search + closing < end, text.character(at: search + closing) == 0x60 { closing += 1 }
                    if closing == run {
                        analysis.spans.append(Span(range: NSRange(location: index, length: search + run - index), kind: .inlineCode))
                        code.append(NSRange(location: index + run, length: search - index - run))
                        index = search + run
                        closed = true
                        break
                    }
                    search += closing
                } else {
                    search += 1
                }
            }
            if !closed { index += run }
        }
    }

    // MARK: Mentions

    /// `references/<name>.md`, directly in `references/` as the reader takes
    /// them, so a subfolder never counts; a sentence's period may follow.
    private static let referencePattern = try! NSRegularExpression(
        pattern: #"(?<![\w/.-])references/[^\s`'"()\[\]<>|/]+?\.[mM][dD](?![\w/]|\.\w)"#
    )
    private static let addressPattern = try! NSRegularExpression(pattern: #"skill://[^\s`'"()\[\]<>|]+"#)
    private static let identifierPattern = try! NSRegularExpression(pattern: #"(?<![\w-])[a-z][a-z0-9]*(?:_[a-z0-9]+)+(?![\w-])"#)

    private static func analyzeMentions(
        _ text: NSString,
        context: Context,
        fenced: [NSRange],
        code: [NSRange],
        into analysis: inout Analysis
    ) {
        let whole = NSRange(location: 0, length: text.length)
        func isFenced(_ range: NSRange) -> Bool {
            fenced.contains { NSLocationInRange(range.location, $0) }
        }
        var claimed = [NSRange]()

        for match in referencePattern.matches(in: text as String, range: whole) where !isFenced(match.range) {
            let path = text.substring(with: match.range)
            let decoded = path.removingPercentEncoding ?? path
            let exists = context.references.contains(decoded) || context.references.contains(path)
            analysis.referenceCount += 1
            analysis.spans.append(Span(
                range: match.range,
                kind: .reference(exists: exists),
                note: exists ? "Read on demand. Click to open it." : "This skill has no \(decoded). Click to create it.",
                reference: decoded
            ))
            if !exists {
                analysis.issues.append(Issue(message: "\(decoded) is missing", range: match.range))
            }
            claimed.append(match.range)
        }

        for match in addressPattern.matches(in: text as String, range: whole) where !isFenced(match.range) {
            var address = text.substring(with: match.range)
            var range = match.range
            // Sentence punctuation after an address is not part of it.
            while let last = address.last, ".,;:!?".contains(last) {
                address.removeLast()
                range.length -= 1
            }
            let root = address.hasSuffix("/") ? address + Skill.skillFileName : address
            let served = context.servedAddresses.contains(address) || context.servedAddresses.contains(root)
            analysis.spans.append(Span(
                range: range,
                kind: .skillAddress(served: served),
                note: served ? "Apps get this skill." : "No skill apps get now has this address."
            ))
            if !served {
                analysis.issues.append(Issue(message: "\(address) isn't a skill apps get", range: range))
            }
            claimed.append(range)
        }

        // Inline code that is exactly a tool's id or name.
        let byName = context.toolsByName
        var codeTools = Set<Int>()
        for range in code where range.length > 0 {
            let content = text.substring(with: range).trimmingCharacters(in: .whitespaces)
            if let tool = context.tools[content] ?? byName[content.lowercased()] {
                record(tool, range: range, into: &analysis)
                codeTools.insert(range.location)
            }
        }

        // Ids anywhere outside fences: a known id, or one that looks like a
        // MacRemote id but matches none. It starts like one
        // (`filesystem_raed_file`), or it is a typo away from one
        // (`filesytem_write_file`); any other snake_case word is left alone.
        let prefixes = context.toolPrefixes
        let ids = Array(context.tools.keys)
        var nearMisses = [String: String?]()
        for match in identifierPattern.matches(in: text as String, range: whole) where !isFenced(match.range) {
            let range = match.range
            guard !codeTools.contains(range.location), !claimed.contains(where: { NSIntersectionRange($0, range).length > 0 }) else { continue }
            let id = text.substring(with: range)
            if let tool = context.tools[id] {
                record(tool, range: range, into: &analysis)
                continue
            }
            let suggestion: String?
            if let prefix = id.split(separator: "_").first, prefixes.contains(prefix) {
                suggestion = closestID(to: id, among: ids.filter { $0.hasPrefix(prefix + "_") }, within: 3)
            } else {
                if nearMisses[id] == nil { nearMisses[id] = .some(nearMiss(id, among: ids)) }
                guard let near = nearMisses[id] ?? nil else { continue }
                suggestion = near
            }
            analysis.spans.append(Span(
                range: range,
                kind: .tool(.unknown(suggestion: suggestion)),
                note: "No MacRemote tool has this id." + (suggestion.map { " Did you mean \($0)?" } ?? "")
            ))
            analysis.issues.append(Issue(
                message: "\(id) is not a MacRemote tool" + (suggestion.map { ". Did you mean \($0)?" } ?? ""),
                range: range
            ))
        }
    }

    /// The id `word` is a typo of, if any: one or two edits from a long id,
    /// one from a shorter one, so a word only shaped like an id is no match.
    private static func nearMiss(_ word: String, among ids: [String]) -> String? {
        let length = word.utf8.count
        var best: (id: String, distance: Int)?
        for id in ids {
            let allowed = max(1, min(2, id.utf8.count / 8))
            guard abs(id.utf8.count - length) <= allowed else { continue }
            let distance = editDistance(Array(word.utf8), Array(id.utf8))
            if distance <= allowed, best.map({ distance < $0.distance || (distance == $0.distance && id < $0.id) }) ?? true {
                best = (id, distance)
            }
        }
        return best?.id
    }

    private static func record(_ tool: Tool, range: NSRange, into analysis: inout Analysis) {
        if tool.isShared {
            analysis.sharedToolCount += 1
            analysis.spans.append(Span(range: range, kind: .tool(.shared), note: "\(tool.name) (\(tool.id)) is shared."))
        } else {
            analysis.spans.append(Span(
                range: range,
                kind: .tool(.notShared),
                note: "\(tool.name) (\(tool.id)) is Not Shared, so an app can't call it."
            ))
            analysis.issues.append(Issue(message: "\(tool.id) is Not Shared", range: range))
        }
    }

    /// The id closest to `id` by edit distance, if close enough to be a typo.
    private static func closestID(to id: String, among candidates: [String], within limit: Int) -> String? {
        let target = Array(id.utf8)
        var best: (String, Int)?
        for candidate in candidates {
            let distance = editDistance(target, Array(candidate.utf8))
            if distance <= limit, best.map({ distance < $0.1 || (distance == $0.1 && candidate < $0.0) }) ?? true {
                best = (candidate, distance)
            }
        }
        return best?.0
    }

    private static func editDistance(_ lhs: [UInt8], _ rhs: [UInt8]) -> Int {
        guard !lhs.isEmpty else { return rhs.count }
        guard !rhs.isEmpty else { return lhs.count }
        var previous = Array(0...rhs.count)
        for (i, left) in lhs.enumerated() {
            var current = [i + 1] + Array(repeating: 0, count: rhs.count)
            for (j, right) in rhs.enumerated() {
                current[j + 1] = min(previous[j + 1] + 1, current[j] + 1, previous[j] + (left == right ? 0 : 1))
            }
            previous = current
        }
        return previous[rhs.count]
    }

    // MARK: Header

    private static func analyzeHeader(_ text: NSString, into analysis: inout Analysis) {
        let length = text.length
        var lineStart = 0
        while lineStart < length {
            var lineEnd = 0
            var contentsEnd = 0
            text.getLineStart(nil, end: &lineEnd, contentsEnd: &contentsEnd, for: NSRange(location: lineStart, length: 0))
            let line = NSRange(location: lineStart, length: contentsEnd - lineStart)
            let content = text.substring(with: line)
            let trimmed = content.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("---") {
                analysis.spans.append(Span(range: line, kind: .headerDelimiter))
            } else if trimmed.hasPrefix("#") {
                analysis.spans.append(Span(range: line, kind: .headerComment))
            } else if let colon = content.range(of: ":"), !content.hasPrefix(" ") || content.hasPrefix("  ") {
                let keyLength = (content[..<colon.upperBound] as Substring).utf16.count
                analysis.spans.append(Span(range: NSRange(location: line.location, length: keyLength), kind: .headerKey))
            }
            lineStart = lineEnd
        }
    }

    // MARK: Helpers

    private static func leadingSpaces(_ text: NSString, _ line: NSRange) -> Int {
        var count = 0
        while count < line.length, text.character(at: line.location + count) == 0x20 { count += 1 }
        return count
    }

    private static func repeats(_ text: NSString, at index: Int, of character: unichar, atLeast count: Int, before end: Int) -> Bool {
        guard index + count <= end else { return false }
        for offset in 0..<count where text.character(at: index + offset) != character {
            return false
        }
        return true
    }
}
