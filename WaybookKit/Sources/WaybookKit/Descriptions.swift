import Foundation

/// A part of a description with the time it refers to: "Die letzte halbe Stunde X, davor
/// 2 Stunden Y" written at 17:00 gives X 16:30–17:00 and Y 14:30–16:30.
public struct DescriptionPiece: Equatable, Sendable {
    /// nil when the description leaves it open ("davor Doku").
    public var start: Date?
    public var end: Date?
    public var text: String
}

/// Resolves time references in descriptions. Mirrors companion/src-tauri/src/describe.rs;
/// both must pass fixtures/descriptions/cases.json.
///
/// A description is split into clauses (commas, sentences, "davor", "danach" …). Each clause
/// may carry a range ("von 9 bis 11"), a start ("seit 14 Uhr") or a duration ("2 Stunden");
/// "die letzten …" ties a duration to the time written. Clauses are put in time order by
/// their markers, then placed around the fixed ones; a story without any fixed point ends
/// when it was written. A description without any time has no pieces.
public enum DescriptionTimes {
    static let duration = #"(?i)(?<last>\b(?:(?:die|in der|in den|während der|während den|the|in the|for the|over the|during the)\s+)?(?:letzten|letzte|vergangenen|vergangene|seit|last|past)\s+)?(?:(?<hh>\d+)\s*(?:h|std\.?|stunden?)\s*(?:und\s+)?(?<mm>\d+)\s*(?:min\.?|minuten?|minutes?|mins?)\b|(?<halfhour>\b(?:a\s+)?half\s+an\s+hour\b)|(?<hourhalf>\ban\s+hour\s+and\s+a\s+half\b)|(?<quarter>\b(?:a\s+)?quarter\s+of\s+an\s+hour\b)|(?:(?<amt>\b(?:eine\s+halbe|einer\s+halben|eine\s+dreiviertel|\d+(?:[.,]\d+)?|anderthalb|eineinhalb|zweieinhalb|dreieinhalb|dreiviertel|halben|halber|halbe|half|einen|einer|eine|eins|ein|one|an|a|zwei|two|drei|three|vier|four|fünf|five|sechs|six|sieben|seven|acht|eight|neun|nine|zehn|ten))\s*)?(?<unit>\b(?:viertelstunden|viertelstunde|stunden|stunde|std\.?|hours|hour|hrs|hr|h|minuten|minute|min\.?|minutes|mins)\b))"#
    static let range = #"(?i)(?<from>\b(?:von|from|zwischen|between)\s+)?(?<t1>\b\d{1,2}(?:[:.]\d{2})?)\s*(?<u1>uhr|am|pm)?\s*(?<conn>bis|until|to|und|and|-|–|—)\s*(?<t2>\d{1,2}(?:[:.]\d{2})?)\s*(?<u2>uhr|am|pm)?\b"#
    static let since = #"(?i)\b(?<kw>seit|ab|since|from)\s+(?<t>\d{1,2}(?:[:.]\d{2})?)\s*(?<u>uhr|am|pm)?\b"#
    static let marker = #"(?i)^\s*(?:und\s+|and\s+)?(?<m>davor|vorher|zuvor|danach|dann|anschließend|anschliessend|später|before that|after that|afterwards|earlier|then|later)\b"#
    static let splitMarker = #"(?i)\s(?:und\s+|and\s+)?(?:davor|vorher|zuvor|danach|dann|anschließend|anschliessend|before that|after that|afterwards|then)\b"#
    static let fillers = ["habe ich", "hab ich", "hatte ich", "war ich", "bin ich", "ich habe", "ich hab", "ich war", "ich",
                          "i have been", "i've been", "i was", "i", "worked on", "working on", "für", "for"]

    nonisolated(unsafe) static let durationRE = try! NSRegularExpression(pattern: duration)
    nonisolated(unsafe) static let rangeRE = try! NSRegularExpression(pattern: range)
    nonisolated(unsafe) static let sinceRE = try! NSRegularExpression(pattern: since)
    nonisolated(unsafe) static let markerRE = try! NSRegularExpression(pattern: marker)
    nonisolated(unsafe) static let splitRE = try! NSRegularExpression(pattern: splitMarker)

    enum Marker { case none, before, after }

    enum Time: Equatable {
        case none
        case duration(minutes: Int, last: Bool)
        case range(Int, Int)   // minutes after midnight
        case since(Int)
    }

    struct Clause {
        var text: String
        var marker: Marker
        var time: Time
    }

    public static func pieces(_ text: String, at: Date, calendar: WaybookCalendar) -> [DescriptionPiece] {
        var clauses: [Clause] = []
        for raw in split(text) {
            let c = clause(raw)
            if c.time == .none && c.marker == .none, !clauses.isEmpty {
                // No time and no "davor": it belongs to the clause before it.
                clauses[clauses.count - 1].text = join(clauses[clauses.count - 1].text, c.text)
                continue
            }
            if !c.text.isEmpty || c.time != .none || c.marker != .none { clauses.append(c) }
        }
        guard clauses.contains(where: { $0.time != .none }) else { return [] }

        // Time order from the markers; the first clause sets the direction.
        var order = [0]
        var pos = 0
        var backward: Bool
        switch clauses[0].time {
        case .range, .since: backward = false
        default: backward = true
        }
        for i in 1..<clauses.count {
            let back: Bool
            switch clauses[i].marker {
            case .before: back = true
            case .after: back = false
            case .none: back = backward
            }
            if back {
                order.insert(i, at: pos)
            } else {
                pos += 1
                order.insert(i, at: pos)
            }
            backward = back
        }

        // Fixed pieces; only the first "die letzten …" is tied to the time written.
        var start = [Date?](repeating: nil, count: clauses.count)
        var end = [Date?](repeating: nil, count: clauses.count)
        var fixed = [Bool](repeating: false, count: clauses.count)
        var lastUsed = false
        let day = calendar.dayKey(at)
        func onDay(_ minutes: Int) -> Date {
            let d = calendar.date(day, hour: minutes / 60, minute: minutes % 60)
            return d > at ? calendar.date(calendar.adding(days: -1, to: day), hour: minutes / 60, minute: minutes % 60) : d
        }
        for (i, c) in clauses.enumerated() {
            switch c.time {
            case .range(let a, let b):
                let s = onDay(a)
                let sDay = calendar.dayKey(s)
                var e = calendar.date(sDay, hour: b / 60, minute: b % 60)
                if e <= s { e = calendar.date(calendar.adding(days: 1, to: sDay), hour: b / 60, minute: b % 60) }
                start[i] = s
                end[i] = e
                fixed[i] = true
            case .since(let a):
                start[i] = onDay(a)
                fixed[i] = true
            case .duration(let minutes, true) where !lastUsed:
                lastUsed = true
                start[i] = at.addingTimeInterval(TimeInterval(-minutes * 60))
                end[i] = at
                fixed[i] = true
            default:
                break
            }
        }

        // Runs between fixed pieces: forward from the one before, else backward from the one
        // after, else backward from the time written.
        let n = order.count
        var k = 0
        while k < n {
            if fixed[order[k]] {
                k += 1
                continue
            }
            let runStart = k
            while k < n && !fixed[order[k]] { k += 1 }
            let run = Array(order[runStart..<k])
            let left = runStart > 0 ? order[runStart - 1] : nil
            let right = k < n ? order[k] : nil
            if let l = left, let anchor = end[l] ?? start[l] {
                var cursor = anchor
                for i in run {
                    start[i] = cursor
                    if case .duration(let minutes, _) = clauses[i].time {
                        cursor = cursor.addingTimeInterval(TimeInterval(minutes * 60))
                        end[i] = cursor
                    }
                }
            } else {
                var cursor = right.flatMap { start[$0] } ?? at
                for i in run.reversed() {
                    end[i] = cursor
                    if case .duration(let minutes, _) = clauses[i].time {
                        cursor = cursor.addingTimeInterval(TimeInterval(-minutes * 60))
                        start[i] = cursor
                    } else {
                        break
                    }
                }
            }
        }

        // Open ends reach the next piece, or the time written.
        for (j, i) in order.enumerated() where end[i] == nil {
            let next = j + 1 < order.count ? start[order[j + 1]] : nil
            end[i] = next ?? at
        }

        var out: [DescriptionPiece] = []
        for i in order {
            // Clock times stand as given; computed ends never pass the time written.
            let explicit: Bool
            if case .range = clauses[i].time { explicit = true } else { explicit = false }
            let e = explicit ? end[i] : end[i].map { min($0, at) }
            let s = start[i]
            if let s, let e, e <= s { continue }
            if clauses[i].text.isEmpty { continue }
            out.append(DescriptionPiece(start: s, end: e, text: clauses[i].text))
        }
        return out
    }

    static func join(_ a: String, _ b: String) -> String {
        if a.isEmpty { return b }
        if b.isEmpty { return a }
        return "\(a), \(b)"
    }

    /// Commas, semicolons, line breaks and sentence ends; also before "davor", "danach" ….
    static func split(_ text: String) -> [String] {
        var parts: [String] = []
        var current = ""
        let chars = Array(text)
        for (i, c) in chars.enumerated() {
            let sentenceEnd = c == "." && (i + 1 == chars.count || chars[i + 1].isWhitespace)
            if c == "," || c == ";" || c == "\n" || sentenceEnd {
                parts.append(current)
                current = ""
            } else {
                current.append(c)
            }
        }
        parts.append(current)
        var out: [String] = []
        for part in parts {
            let ns = part as NSString
            var last = 0
            for m in splitRE.matches(in: part, range: NSRange(location: 0, length: ns.length)) {
                out.append(ns.substring(with: NSRange(location: last, length: m.range.location - last)))
                last = m.range.location
            }
            out.append(ns.substring(from: last))
        }
        return out.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    static func group(_ m: NSTextCheckingResult, _ name: String, in text: String) -> String? {
        let r = m.range(withName: name)
        guard r.location != NSNotFound else { return nil }
        return (text as NSString).substring(with: r)
    }

    static func clause(_ raw: String) -> Clause {
        var text = raw
        var marker = Marker.none
        if let m = markerRE.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)),
           let word = group(m, "m", in: text)?.lowercased() {
            marker = ["davor", "vorher", "zuvor", "before that", "earlier"].contains(word) ? .before : .after
            text = (text as NSString).substring(from: m.range.location + m.range.length)
        }
        var time = Time.none
        if let (t, r) = findRange(text) ?? findDuration(text) ?? findSince(text) {
            time = t
            text = (text as NSString).replacingCharacters(in: r, with: " ")
        }
        return Clause(text: clean(text), marker: marker, time: time)
    }

    static func clock(_ t: String, _ unit: String?) -> Int? {
        let p = t.split(whereSeparator: { $0 == ":" || $0 == "." })
        guard let first = p.first, var h = Int(first) else { return nil }
        let m = p.count > 1 ? Int(p[1]) : 0
        guard let m else { return nil }
        switch unit?.lowercased() {
        case "pm" where h < 12: h += 12
        case "am" where h == 12: h = 0
        default: break
        }
        guard (0...23).contains(h), (0...59).contains(m) else { return nil }
        return h * 60 + m
    }

    static func findRange(_ text: String) -> (Time, NSRange)? {
        let ns = text as NSString
        for c in rangeRE.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let from = group(c, "from", in: text)?.trimmingCharacters(in: .whitespaces).lowercased()
            guard let t1 = group(c, "t1", in: text), let t2 = group(c, "t2", in: text),
                  let conn = group(c, "conn", in: text)?.lowercased() else { continue }
            let u1 = group(c, "u1", in: text), u2 = group(c, "u2", in: text)
            let between = from == "zwischen" || from == "between"
            if (conn == "und" || conn == "and") && !between { continue }
            let clocky = t1.contains(where: { ":.".contains($0) }) || t2.contains(where: { ":.".contains($0) }) || u1 != nil || u2 != nil
            if from == nil && !clocky { continue }
            // "2-4pm": the unit of the end applies to the start too.
            guard let a = clock(t1, u1 ?? u2), let b = clock(t2, u2) else { continue }
            return (.range(a, b), c.range)
        }
        return nil
    }

    static func amount(_ word: String) -> Double? {
        let w = word.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        switch w {
        case "eine halbe", "einer halben", "halbe", "halben", "halber", "half": return 0.5
        case "eine dreiviertel", "dreiviertel": return 0.75
        case "anderthalb", "eineinhalb": return 1.5
        case "zweieinhalb": return 2.5
        case "dreieinhalb": return 3.5
        case "ein", "eine", "einen", "einer", "eins", "one", "an", "a": return 1
        case "zwei", "two": return 2
        case "drei", "three": return 3
        case "vier", "four": return 4
        case "fünf", "five": return 5
        case "sechs", "six": return 6
        case "sieben", "seven": return 7
        case "acht", "eight": return 8
        case "neun", "nine": return 9
        case "zehn", "ten": return 10
        default: return Double(w.replacingOccurrences(of: ",", with: "."))
        }
    }

    static func findDuration(_ text: String) -> (Time, NSRange)? {
        let ns = text as NSString
        for c in durationRE.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let last = group(c, "last", in: text) != nil
            var minutes: Int
            if let h = group(c, "hh", in: text).flatMap({ Int($0) }), let m = group(c, "mm", in: text).flatMap({ Int($0) }) {
                minutes = h * 60 + m
            } else if group(c, "halfhour", in: text) != nil {
                minutes = 30
            } else if group(c, "hourhalf", in: text) != nil {
                minutes = 90
            } else if group(c, "quarter", in: text) != nil {
                minutes = 15
            } else {
                guard let unit = group(c, "unit", in: text)?.lowercased() else { continue }
                let per: Double = unit.hasPrefix("viertel") ? 15 : (unit.hasPrefix("h") || unit.hasPrefix("st") ? 60 : 1)
                let amt: Double
                if let a = group(c, "amt", in: text) {
                    guard let v = amount(a) else { return nil }
                    amt = v
                } else if last || unit.hasPrefix("viertel") {
                    // "die letzte Stunde", "eine Viertelstunde": one unit; "Stunde" alone: no time.
                    amt = 1
                } else {
                    continue
                }
                minutes = Int((amt * per).rounded())
            }
            if minutes <= 0 || minutes > 24 * 60 { continue }
            return (.duration(minutes: minutes, last: last), c.range)
        }
        return nil
    }

    static func findSince(_ text: String) -> (Time, NSRange)? {
        let ns = text as NSString
        for c in sinceRE.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            guard let t = group(c, "t", in: text) else { continue }
            let u = group(c, "u", in: text)
            guard let time = clock(t, u) else { continue }
            let bare = !t.contains(where: { ":.".contains($0) }) && u == nil
            if bare && !(5...23).contains(time / 60) { continue }
            return (.since(time), c.range)
        }
        return nil
    }

    static func clean(_ text: String) -> String {
        let junk = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;:.-–—"))
        func trim(_ s: String) -> String { s.trimmingCharacters(in: junk) }
        var s = trim(text.split(whereSeparator: \.isWhitespace).joined(separator: " "))
        while true {
            let lower = s.lowercased()
            guard let f = fillers.first(where: { f in
                lower.hasPrefix(f) && !(lower.dropFirst(f.count).first.map { $0.isLetter || $0.isNumber } ?? false)
            }) else { break }
            s = trim(String(s.dropFirst(f.count)))
        }
        return s
    }
}
