import Foundation

/// Reading photos and videos that sit as files on the NAS (SPEC 9.1, 4c): which files count
/// and when they were taken, without Apple frameworks.
public enum NASMedia {
    static let photoExtensions: Set<String> = ["jpg", "jpeg", "heic", "heif", "png", "dng", "cr2", "cr3", "nef",
                                               "arw", "raf", "orf", "rw2"]
    static let videoExtensions: Set<String> = ["mov", "mp4", "m4v"]

    /// true for a video, false for a photo, nil for anything else or a hidden file.
    public static func isVideo(_ name: String) -> Bool? {
        guard !name.hasPrefix("."), !name.hasPrefix("@"), !name.hasPrefix("#") else { return nil }
        let ext = (name as NSString).pathExtension.lowercased()
        if photoExtensions.contains(ext) { return false }
        if videoExtensions.contains(ext) { return true }
        return nil
    }

    /// Folders not worth walking into: Synology's thumbnails, recycle bins, hidden ones.
    public static func isSkippedFolder(_ name: String) -> Bool {
        name.hasPrefix(".") || name.hasPrefix("@") || name.hasPrefix("#")
    }

    /// The moment in a file name: "IMG_20260807_123456", "PXL_20260807_123456789",
    /// "20260807_123456", "2026-08-07 12.34.56", "DJI_20260807123456"; a date alone
    /// ("IMG-20260807-WA0001") gives noon. Local time in `timeZone`.
    public static func date(fromFileName name: String, timeZone: TimeZone) -> Date? {
        let base = (name as NSString).deletingPathExtension
        let full = #"(20\d{2}|19\d{2})[-_.]?(\d{2})[-_.]?(\d{2})[ _T.-]?(\d{2})[-_.:h]?(\d{2})[-_.:m]?(\d{2})"#
        if let m = match(full, in: base), let d = make(m, timeZone: timeZone) { return d }
        let day = #"(20\d{2}|19\d{2})-?(\d{2})-?(\d{2})"#
        if let m = match(day, in: base), let d = make(m + [12, 0, 0], timeZone: timeZone) { return d }
        return nil
    }

    /// EXIF "2026:08:07 12:34:56", with its offset ("+02:00") when the camera wrote one,
    /// else in `timeZone`.
    public static func date(exif: String, offset: String?, timeZone: TimeZone) -> Date? {
        let digits = exif.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard digits.count >= 6 else { return nil }
        var zone = timeZone
        if let offset, let z = Self.zone(offset) { zone = z }
        return make(Array(digits.prefix(6)), timeZone: zone)
    }

    /// The creation time in a QuickTime/MP4 header ("mvhd", seconds since 1904, UTC), if the
    /// movie box is within `data` (it often is at the start; else the end of the file).
    public static func movieDate(in data: Data) -> Date? {
        let tag: [UInt8] = Array("mvhd".utf8)
        let bytes = [UInt8](data)
        guard bytes.count > 24 else { return nil }
        var i = 0
        while i + 4 + 13 <= bytes.count {
            if bytes[i] == tag[0], bytes[i + 1] == tag[1], bytes[i + 2] == tag[2], bytes[i + 3] == tag[3] {
                let version = bytes[i + 4]
                let start = i + 8
                var seconds: UInt64 = 0
                let width = version == 1 ? 8 : 4
                guard start + width <= bytes.count else { return nil }
                for k in 0..<width { seconds = seconds << 8 | UInt64(bytes[start + k]) }
                guard seconds > 0 else { return nil }
                let date = Date(timeIntervalSince1970: Double(seconds) - 2_082_844_800)
                // A camera without a set clock writes 1904 or 1970.
                return date.timeIntervalSince1970 > 946_684_800 ? date : nil
            }
            i += 1
        }
        return nil
    }

    private static func match(_ pattern: String, in s: String) -> [Int]? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (1..<m.numberOfRanges).compactMap { i in
            Range(m.range(at: i), in: s).flatMap { Int(s[$0]) }
        }
    }

    private static func make(_ v: [Int], timeZone: TimeZone) -> Date? {
        guard v.count >= 6, (1...12).contains(v[1]), (1...31).contains(v[2]), (0...23).contains(v[3]),
              (0...59).contains(v[4]), (0...60).contains(v[5]) else { return nil }
        var c = DateComponents()
        (c.year, c.month, c.day, c.hour, c.minute, c.second) = (v[0], v[1], v[2], v[3], v[4], v[5])
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        guard let d = cal.date(from: c), cal.component(.day, from: d) == v[2] else { return nil }
        return d
    }

    private static func zone(_ offset: String) -> TimeZone? {
        let sign: Int = offset.hasPrefix("-") ? -1 : 1
        let parts = offset.trimmingCharacters(in: CharacterSet(charactersIn: "+-")).split(separator: ":").compactMap { Int($0) }
        guard let h = parts.first, h <= 14 else { return nil }
        return TimeZone(secondsFromGMT: sign * (h * 3600 + (parts.count > 1 ? parts[1] * 60 : 0)))
    }
}
