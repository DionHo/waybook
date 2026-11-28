import Foundation

/// The part of YAML that policy.yaml and places.yaml need: block maps and lists by
/// indentation, `{ a: b }` and `[a, b]` inline, quoted or plain scalars, `#` comments.
/// Not supported: anchors, multi-line strings, tabs for indentation. Scalars stay strings;
/// the schema decides what they mean. Errors carry the line number.
public indirect enum YNode: Equatable, Sendable {
    case scalar(String, line: Int)
    case map([YEntry], line: Int)
    case list([YNode], line: Int)

    public var line: Int {
        switch self {
        case .scalar(_, let l), .map(_, let l), .list(_, let l): return l
        }
    }

    public var string: String? {
        if case .scalar(let s, _) = self { return s }
        return nil
    }

    public var entries: [YEntry] {
        if case .map(let e, _) = self { return e }
        return []
    }

    public var items: [YNode] {
        if case .list(let i, _) = self { return i }
        return []
    }

    public subscript(key: String) -> YNode? {
        entries.first { $0.key == key }?.value
    }
}

public struct YEntry: Equatable, Sendable {
    public var key: String
    public var value: YNode
    public var line: Int
}

public struct YamlError: Error, Equatable, Sendable {
    public var line: Int
    public var message: String
}

public enum YamlLite {
    public static func parse(_ text: String) throws -> YNode {
        var parser = Parser(text: text)
        return try parser.document()
    }

    struct Line {
        var indent: Int
        var text: String
        var number: Int
    }

    struct Parser {
        var lines: [Line] = []
        var i = 0
        var tabLine: Int?

        init(text: String) {
            for (index, raw) in text.components(separatedBy: "\n").enumerated() {
                let stripped = Parser.stripComment(raw.replacingOccurrences(of: "\r", with: ""))
                let trimmed = stripped.trimmingCharacters(in: .whitespaces)
                guard !trimmed.isEmpty, trimmed != "---" else { continue }
                let lead = stripped.prefix(while: { $0 == " " || $0 == "\t" })
                if lead.contains("\t"), tabLine == nil { tabLine = index + 1 }
                let indent = lead.count
                lines.append(Line(indent: indent, text: trimmed, number: index + 1))
            }
        }

        mutating func document() throws -> YNode {
            guard let first = lines.first else { return .map([], line: 1) }
            if let tabLine { throw YamlError(line: tabLine, message: "use spaces, not tabs for indentation") }
            let node = try block(indent: first.indent)
            if i < lines.count {
                throw YamlError(line: lines[i].number, message: "unexpected indentation")
            }
            return node
        }

        static func isListItem(_ text: String) -> Bool { text == "-" || text.hasPrefix("- ") }

        mutating func block(indent: Int) throws -> YNode {
            guard i < lines.count else { return .map([], line: lines.last?.number ?? 1) }
            return Parser.isListItem(lines[i].text) ? try list(indent: indent) : try map(indent: indent)
        }

        mutating func map(indent: Int) throws -> YNode {
            var entries: [YEntry] = []
            let start = lines[i].number
            while i < lines.count, lines[i].indent == indent, !Parser.isListItem(lines[i].text) {
                let line = lines[i]
                guard let (key, rest) = Parser.splitKey(line.text) else {
                    throw YamlError(line: line.number, message: "expected \"key: value\"")
                }
                i += 1
                let value: YNode
                if !rest.isEmpty {
                    value = try Parser.inline(rest, line: line.number)
                } else if i < lines.count, lines[i].indent > indent {
                    value = try block(indent: lines[i].indent)
                } else if i < lines.count, lines[i].indent == indent, Parser.isListItem(lines[i].text) {
                    value = try list(indent: indent)
                } else {
                    value = .scalar("", line: line.number)
                }
                if entries.contains(where: { $0.key == key }) {
                    throw YamlError(line: line.number, message: "\"\(key)\" appears twice")
                }
                entries.append(YEntry(key: key, value: value, line: line.number))
            }
            if i < lines.count, lines[i].indent > indent {
                throw YamlError(line: lines[i].number, message: "unexpected indentation")
            }
            return .map(entries, line: start)
        }

        mutating func list(indent: Int) throws -> YNode {
            var items: [YNode] = []
            let start = lines[i].number
            while i < lines.count, lines[i].indent == indent, Parser.isListItem(lines[i].text) {
                let line = lines[i]
                let rest = String(line.text.dropFirst()).trimmingCharacters(in: .whitespaces)
                if rest.isEmpty {
                    i += 1
                    guard i < lines.count, lines[i].indent > indent else {
                        items.append(.scalar("", line: line.number))
                        continue
                    }
                    items.append(try block(indent: lines[i].indent))
                } else if !rest.hasPrefix("{"), !rest.hasPrefix("["), !rest.hasPrefix("\""), !rest.hasPrefix("'"),
                          Parser.splitKey(rest) != nil {
                    // "- key: value" starts a map whose keys line up with "key".
                    let column = indent + (line.text.count - rest.count)
                    lines[i] = Line(indent: column, text: rest, number: line.number)
                    items.append(try map(indent: column))
                } else {
                    items.append(try Parser.inline(rest, line: line.number))
                    i += 1
                }
            }
            return .list(items, line: start)
        }

        /// "key: value" → (key, value); the colon must be followed by a space or end the line.
        static func splitKey(_ text: String) -> (String, String)? {
            var quote: Character?
            var depth = 0
            let chars = Array(text)
            for (k, c) in chars.enumerated() {
                if let q = quote {
                    if c == q { quote = nil }
                    continue
                }
                switch c {
                case "\"", "'": quote = c
                case "{", "[": depth += 1
                case "}", "]": depth -= 1
                case ":" where depth == 0 && (k + 1 == chars.count || chars[k + 1] == " "):
                    let key = unquote(String(chars[..<k]).trimmingCharacters(in: .whitespaces))
                    let value = String(chars[(k + 1)...]).trimmingCharacters(in: .whitespaces)
                    return key.isEmpty ? nil : (key, value)
                default: break
                }
            }
            return nil
        }

        static func stripComment(_ s: String) -> String {
            var quote: Character?
            var prev: Character = " "
            var out = ""
            for c in s {
                if let q = quote {
                    if c == q { quote = nil }
                } else if c == "\"" || c == "'" {
                    quote = c
                } else if c == "#" && (prev == " " || out.isEmpty) {
                    break
                }
                out.append(c)
                prev = c
            }
            return out
        }

        static func unquote(_ s: String) -> String {
            if s.count >= 2, let f = s.first, f == "\"" || f == "'", s.last == f {
                return String(s.dropFirst().dropLast())
            }
            return s
        }

        static func inline(_ text: String, line: Int) throws -> YNode {
            var flow = Flow(chars: Array(text), line: line)
            let node = try flow.value()
            flow.skipSpaces()
            if flow.k < flow.chars.count {
                throw YamlError(line: line, message: "unexpected \"\(String(flow.chars[flow.k...]))\"")
            }
            return node
        }
    }

    /// `{ a: b, c: [1, 2] }`, `[x, y]`, scalars.
    struct Flow {
        let chars: [Character]
        let line: Int
        var k = 0

        mutating func skipSpaces() {
            while k < chars.count, chars[k] == " " { k += 1 }
        }

        mutating func value() throws -> YNode {
            skipSpaces()
            guard k < chars.count else { return .scalar("", line: line) }
            switch chars[k] {
            case "{":
                k += 1
                var entries: [YEntry] = []
                while true {
                    skipSpaces()
                    if k < chars.count, chars[k] == "}" { k += 1; break }
                    let key = try scalar(stopAt: [":"])
                    skipSpaces()
                    guard k < chars.count, chars[k] == ":" else { throw YamlError(line: line, message: "expected \":\" after \"\(key)\"") }
                    k += 1
                    let v = try value()
                    entries.append(YEntry(key: key, value: v, line: line))
                    skipSpaces()
                    if k < chars.count, chars[k] == "," { k += 1; continue }
                    if k < chars.count, chars[k] == "}" { k += 1; break }
                    throw YamlError(line: line, message: "expected \",\" or \"}\"")
                }
                return .map(entries, line: line)
            case "[":
                k += 1
                var items: [YNode] = []
                while true {
                    skipSpaces()
                    if k < chars.count, chars[k] == "]" { k += 1; break }
                    items.append(try value())
                    skipSpaces()
                    if k < chars.count, chars[k] == "," { k += 1; continue }
                    if k < chars.count, chars[k] == "]" { k += 1; break }
                    throw YamlError(line: line, message: "expected \",\" or \"]\"")
                }
                return .list(items, line: line)
            default:
                return .scalar(try scalar(stopAt: [",", "}", "]"]), line: line)
            }
        }

        mutating func scalar(stopAt: Set<Character>) throws -> String {
            skipSpaces()
            guard k < chars.count else { return "" }
            if chars[k] == "\"" || chars[k] == "'" {
                let q = chars[k]
                k += 1
                var s = ""
                while k < chars.count, chars[k] != q {
                    s.append(chars[k])
                    k += 1
                }
                guard k < chars.count else { throw YamlError(line: line, message: "missing closing quote") }
                k += 1
                return s
            }
            var s = ""
            while k < chars.count, !stopAt.contains(chars[k]) {
                // ": " ends a plain key inside a flow map, but "06:00" stays one value.
                if chars[k] == ":" && stopAt.contains(":") { break }
                s.append(chars[k])
                k += 1
            }
            return s.trimmingCharacters(in: .whitespaces)
        }
    }
}
