import Foundation

/// Changes an existing policy.yaml to new rules while keeping the file as written: only the
/// lines of values that differ are rewritten, each keeping its trailing comment; comment
/// lines, blank lines, key order and spellings that read the same stay. Like a round-trip
/// YAML editor, but for the layout policy.yaml uses (keys, inline `{…}`/`[…]` values, block
/// lists). Every result is read back and must give exactly the new rules; otherwise there
/// is no patch (nil), and the caller can write the file anew with `PolicyWriter`.
public enum PolicyPatcher {
    public static func patch(_ text: String, to new: PolicySet) -> String? {
        let (old, issues) = PolicySet.parse(text)
        guard issues.isEmpty else { return nil }
        if old == new { return text }
        var doc = Doc(text)
        guard doc.apply(old: old, new: new) else { return nil }
        let result = doc.text
        let (back, problems) = PolicySet.parse(result)
        return problems.isEmpty && back == new ? result : nil
    }
}

private struct Doc {
    var lines: [String]
    let crlf: Bool

    init(_ text: String) {
        crlf = text.contains("\r\n")
        lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
    }

    var text: String { lines.joined(separator: crlf ? "\r\n" : "\n") }

    enum Value {
        /// A scalar, or an inline `[…]`/`{…}` written as it should appear.
        case scalar(String)
        /// A mapping of scalars: inline in the file, or as child keys.
        case map([(String, String)])
        /// The items of a block list ("- …").
        case list([String])
    }

    // MARK: reading lines

    struct Info {
        var indent: Int
        var isItem: Bool
        /// Column where the key (or the item's first key) starts.
        var keyColumn: Int
        var key: String?
        /// Blank or comment only.
        var isNote: Bool
    }

    func info(_ i: Int) -> Info {
        let line = lines[i]
        let indent = line.prefix { $0 == " " }.count
        let content = line.dropFirst(indent)
        if content.isEmpty || content.hasPrefix("#") {
            return Info(indent: indent, isItem: false, keyColumn: indent, key: nil, isNote: true)
        }
        let isItem = content.hasPrefix("- ") || content == "-"
        let rest = isItem ? content.dropFirst(1).drop { $0 == " " } : content
        let column = indent + (content.count - rest.count)
        var key: String?
        if let colon = rest.firstIndex(of: ":") {
            let name = rest[..<colon]
            if let first = name.first, first.isLetter || first == "_",
               name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) {
                key = String(name)
            }
        }
        return Info(indent: indent, isItem: isItem, keyColumn: column, key: key, isNote: false)
    }

    /// One past the last line that belongs to the block starting at `i` (deeper indented
    /// lines); comment lines at its end belong to whatever follows.
    func end(of i: Int) -> Int {
        let base = info(i).indent
        var last = i
        var j = i + 1
        while j < lines.count {
            let inf = info(j)
            if !inf.isNote {
                if inf.indent <= base { break }
                last = j
            }
            j += 1
        }
        return last + 1
    }

    func find(_ key: String, in range: Range<Int>, column: Int) -> Int? {
        range.first { i in
            let inf = info(i)
            return !inf.isNote && inf.key == key && inf.keyColumn == column
        }
    }

    /// The child lines of a key line and their column, if it has a block below it.
    func children(of i: Int) -> (range: Range<Int>, column: Int)? {
        let range = (i + 1)..<end(of: i)
        guard let first = range.first(where: { !info($0).isNote }) else { return nil }
        return (range, info(first).keyColumn)
    }

    /// The value after "key:" and the trailing comment, if any.
    func split(_ i: Int) -> (head: String, value: String, comment: String?, commentColumn: Int?) {
        let line = lines[i]
        let inf = info(i)
        guard let key = inf.key, let range = line.range(of: key + ":") else { return (line, "", nil, nil) }
        let head = String(line[..<range.upperBound])
        let after = String(line[range.upperBound...])
        var quote: Character?
        var depth = 0
        var previous: Character = " "
        for (offset, c) in after.enumerated() {
            if let q = quote {
                if c == q { quote = nil }
            } else if c == "\"" || c == "'" {
                quote = c
            } else if c == "{" || c == "[" {
                depth += 1
            } else if c == "}" || c == "]" {
                depth -= 1
            } else if c == "#" && previous == " " && depth <= 0 {
                let idx = after.index(after.startIndex, offsetBy: offset)
                return (head, after[..<idx].trimmingCharacters(in: .whitespaces), String(after[idx...]),
                        head.count + offset)
            }
            previous = c
        }
        return (head, after.trimmingCharacters(in: .whitespaces), nil, nil)
    }

    // MARK: writing lines

    /// Puts `value` after the key on line `i`, keeping its comment where it was.
    mutating func setInline(_ i: Int, _ value: String) {
        let parts = split(i)
        var line = parts.head + (value.isEmpty ? "" : " " + value)
        if let comment = parts.comment {
            let column = max(parts.commentColumn ?? 0, line.count + 2)
            line += String(repeating: " ", count: column - line.count) + comment
        }
        lines[i] = line
    }

    /// Removes the non-comment lines in `range`; returns where the first of them was.
    mutating func removeContent(_ range: Range<Int>) -> Int? {
        let doomed = range.filter { !info($0).isNote }
        for i in doomed.reversed() { lines.remove(at: i) }
        return doomed.first
    }

    func lines(for key: String, _ value: Value, column: Int) -> [String] {
        let pad = String(repeating: " ", count: column)
        switch value {
        case .scalar(let s): return [pad + key + ": " + s]
        case .map(let pairs): return [pad + key + ": " + Self.inlineMap(pairs)]
        case .list(let items): return [pad + key + ":"] + items.map { pad + "  - " + $0 }
        }
    }

    static func inlineMap(_ pairs: [(String, String)]) -> String {
        "{ " + pairs.map { "\($0.0): \($0.1)" }.joined(separator: ", ") + " }"
    }

    /// Sets `path` (its last key gets `value`) inside the mapping on the lines `range` whose
    /// keys start at `column`; missing keys are added at the end of the range. false where
    /// the layout is beyond this (the caller then writes the file anew).
    mutating func set(_ path: [String], _ value: Value, in range: Range<Int>, column: Int) -> Bool {
        guard let key = path.first else { return false }
        guard let i = find(key, in: range, column: column) else {
            let insertAt = (range.last(where: { !info($0).isNote }) ?? (range.lowerBound - 1)) + 1
            lines.insert(contentsOf: nested(path, leaf: value, column: column), at: insertAt)
            return true
        }
        if path.count > 1 {
            if let kids = children(of: i) {
                return set(Array(path.dropFirst()), value, in: kids.range, column: kids.column)
            }
            guard split(i).value.isEmpty else { return false } // an inline map; rare, not patched
            lines.insert(contentsOf: nested(Array(path.dropFirst()), leaf: value, column: info(i).keyColumn + 2),
                         at: i + 1)
            return true
        }
        let current = split(i).value
        switch value {
        case .scalar(let s):
            if let kids = children(of: i) { _ = removeContent(kids.range) }
            setInline(i, s)
        case .map(let pairs):
            if current.isEmpty, let kids = children(of: i) {
                for (k, v) in pairs {
                    guard let again = children(of: i),
                          set([k], .scalar(v), in: again.range, column: kids.column) else { return false }
                }
            } else {
                setInline(i, Self.inlineMap(pairs))
            }
        case .list(let items):
            // Items line up with the existing ones: their dash, not their content.
            let column = children(of: i).flatMap { kids in kids.range.first { !info($0).isNote }.map { info($0).indent } }
                ?? (info(i).keyColumn + 2)
            var at = i + 1
            if let kids = children(of: i), let first = removeContent(kids.range) { at = first }
            setInline(i, "")
            lines.insert(contentsOf: items.map { String(repeating: " ", count: column) + "- " + $0 }, at: at)
        }
        return true
    }

    func nested(_ path: [String], leaf: Value, column: Int) -> [String] {
        guard path.count > 1 else { return lines(for: path[0], leaf, column: column) }
        return [String(repeating: " ", count: column) + path[0] + ":"]
            + nested(Array(path.dropFirst()), leaf: leaf, column: column + 2)
    }

    // MARK: the rules

    /// Lines of the items under `policies:` and the column of their keys.
    func policyItems() -> (items: [Int], column: Int)? {
        guard let top = find("policies", in: 0..<lines.count, column: 0) else { return nil }
        let range = (top + 1)..<end(of: top)
        let items = range.filter { info($0).isItem && !info($0).isNote }
        guard let first = items.first else { return nil }
        let itemIndent = info(first).indent
        let mine = items.filter { info($0).indent == itemIndent }
        return (mine, info(first).keyColumn)
    }

    mutating func apply(old: PolicySet, new: PolicySet) -> Bool {
        if old.absenceTypes != new.absenceTypes, !applyAbsences(old: old.absenceTypes, new: new.absenceTypes) {
            return false
        }
        return applyPolicies(old: old.policies, new: new.policies)
    }

    mutating func applyPolicies(old: [Policy], new: [Policy]) -> Bool {
        var pairs: [(Int, Policy)] = []
        var added: [Policy] = []
        var removed: [Int] = []
        if old.count == new.count {
            pairs = new.enumerated().map { ($0.offset, $0.element) }
        } else {
            var free = Array(old.indices)
            for p in new {
                if let k = free.first(where: { old[$0].validFrom == p.validFrom }) {
                    pairs.append((k, p))
                    free.removeAll { $0 == k }
                } else {
                    added.append(p)
                }
            }
            removed = free
        }
        for (k, p) in pairs where old[k] != p {
            for (path, oldValue, newValue) in Self.fields(old[k], p) where oldValue.text != newValue.text {
                guard let found = policyItems(), found.items.indices.contains(k) else { return false }
                let item = found.items[k]
                guard set(path, newValue.value, in: item..<end(of: item), column: found.column) else { return false }
            }
        }
        for k in removed.sorted(by: >) {
            guard let found = policyItems(), found.items.indices.contains(k) else { return false }
            let item = found.items[k]
            lines.removeSubrange(item..<end(of: item))
        }
        if !added.isEmpty {
            guard let found = policyItems(), let last = found.items.last else { return false }
            let shift = info(last).indent - 2
            var at = end(of: last)
            for p in added.sorted(by: { $0.validFrom < $1.validFrom }) {
                var block = PolicyWriter.policy(p).components(separatedBy: "\n")
                while block.last == "" { block.removeLast() }
                block = block.map { line in
                    shift >= 0 ? String(repeating: " ", count: shift) + line : String(line.dropFirst(min(-shift, line.prefix { $0 == " " }.count)))
                }
                lines.insert(contentsOf: block, at: at)
                at += block.count
            }
        }
        return true
    }

    /// Every rule as the writer spells it, so equal spellings mean no change.
    static func fields(_ a: Policy, _ b: Policy) -> [([String], (text: String, value: Value), (text: String, value: Value))] {
        func entries(_ p: Policy) -> [([String], Value)] {
            let w = PolicyWriter.self
            let days = [2, 3, 4, 5, 6, 7, 1].filter { p.workdays.contains($0) }
                .map { ["", "sun", "mon", "tue", "wed", "thu", "fri", "sat"][$0] }
            let travel: String
            var factor = 0.5
            switch p.travelTime {
            case .full: travel = "full"
            case .withinNormalHours: travel = "within_normal_hours"
            case .passiveFactor(let f): travel = "passive_factor"; factor = f
            }
            return [
                (["valid_from"], .scalar("\(p.validFrom)")),
                (["week", "target_hours"], .scalar(w.number(p.weeklyTarget / 3600))),
                (["week", "workdays"], .scalar("[\(days.joined(separator: ", "))]")),
                (["public_holidays"], .scalar(p.publicHolidays)),
                (["window"], .map([("start", "\"\(w.clock(p.windowStart))\""), ("end", "\"\(w.clock(p.windowEnd))\"")])),
                (["min_night_rest"], .scalar(w.duration(p.minNightRest))),
                (["daily_cap", "default"], .scalar(w.duration(p.dailyCap))),
                (["daily_cap", "trip_without_own_driving"], .scalar(w.duration(p.tripCapWithoutDriving))),
                (["breaks"], .list(p.breaks.sorted { $0.after < $1.after }
                    .map { "{ after: \(w.duration($0.after)), min: \(w.duration($0.min)) }" })),
                (["travel_time"], .scalar(travel)),
                (["passive_factor"], .scalar(w.number(factor))),
                (["normal_hours"], .map([("start", "\"\(w.clock(p.normalHoursStart))\""), ("end", "\"\(w.clock(p.normalHoursEnd))\"")])),
                (["rounding"], .map([("step", w.duration(p.roundingStep)), ("mode", p.rounding.rawValue)])),
                (["padding_break", "placement"], .scalar("[\(p.placement.map(\.rawValue).joined(separator: ", "))]")),
                (["padding_break", "avoid"], .scalar(p.avoidMeetings ? "[calendar_meetings]" : "[]")),
                (["separate_balance", "draw_down"], .map([("prefer", p.drawDown.rawValue)])),
                (["balances_start"], .map([("date", "\(p.balancesStart)"), ("overtime", w.duration(p.overtimeStart)),
                                           ("separate", w.duration(p.separateStart))])),
            ]
        }
        func text(_ v: Value) -> String {
            switch v {
            case .scalar(let s): return s
            case .map(let pairs): return inlineMap(pairs)
            case .list(let items): return items.joined(separator: "\n")
            }
        }
        return zip(entries(a), entries(b)).map { ($0.0, (text($0.1), $0.1), (text($1.1), $1.1)) }
    }

    /// The item lines under `absence_types:` follow the parsed kinds one to one (a file with
    /// problems isn't patched), so kinds are matched to their lines by position, then by id.
    mutating func applyAbsences(old: [AbsenceType], new: [AbsenceType]) -> Bool {
        guard let top = find("absence_types", in: 0..<lines.count, column: 0) else {
            // Not in the file: put the writer's block in front of `policies:`.
            guard let policies = find("policies", in: 0..<lines.count, column: 0) else { return false }
            var block = PolicyWriter.write(PolicySet([Policy()], absenceTypes: new)).components(separatedBy: "\n")
            guard let start = block.firstIndex(where: { $0.hasPrefix("# Kinds of absence") }),
                  let stop = block.firstIndex(where: { $0.hasPrefix("policies:") }) else { return false }
            block = Array(block[start..<stop])
            lines.insert(contentsOf: block, at: policies)
            return true
        }
        let range = (top + 1)..<end(of: top)
        let items = range.filter { !info($0).isNote && info($0).isItem }
        guard items.count == old.count, let first = items.first else { return false }
        let pad = String(repeating: " ", count: info(first).indent)
        var byID: [String: (line: String, type: AbsenceType)] = [:]
        for (k, i) in items.enumerated() { byID[old[k].id] = (lines[i], old[k]) }
        let fresh: [String] = new.map { type in
            if let existing = byID[type.id] {
                if existing.type == type { return existing.line }
                return Self.replacingValue(of: existing.line, with: Self.absence(type), pad: pad)
            }
            return pad + "- " + Self.absence(type)
        }
        for i in items.reversed() { lines.remove(at: i) }
        lines.insert(contentsOf: fresh, at: first)
        return true
    }

    static func absence(_ type: AbsenceType) -> String {
        var fields = ["id: \(type.id)"]
        if let name = type.name, !name.isEmpty { fields.append("name: \(PolicyWriter.quoted(name))") }
        let assumed = AbsenceType.defaults.first { $0.id == type.id }?.creditsTarget ?? true
        if type.creditsTarget != assumed { fields.append("credits_target: \(type.creditsTarget)") }
        return "{ " + fields.joined(separator: ", ") + " }"
    }

    /// An item line with a new `{…}`, keeping a comment after it.
    static func replacingValue(of line: String, with value: String, pad: String) -> String {
        guard let close = line.lastIndex(of: "}") else { return pad + "- " + value }
        let rest = line[line.index(after: close)...]
        return pad + "- " + value + rest
    }
}
