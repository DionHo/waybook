import Foundation

/// Readers for the offline data built by tools/build_geodata.py. Lookups run on the device;
/// nothing is sent anywhere.

/// Railway lines as a set of grid cells (~55 × 52 m). "Near a railway" means the position's
/// cell or one of its eight neighbours is a rail cell, i.e. within roughly 50–100 m.
public final class RailIndex: @unchecked Sendable {
    public let latStep: Double
    public let lonStep: Double
    private let keys: [UInt64]
    static let latOffset: Int64 = 200_000
    static let lonOffset: Int64 = 500_000

    public var count: Int { keys.count }

    public init?(data: Data) {
        let bytes = [UInt8](data)
        guard bytes.count >= 25, bytes[0..<4] == [0x57, 0x42, 0x52, 0x47], bytes[4] == 1 else { return nil } // "WBRG"
        latStep = Self.double(bytes, 5)
        lonStep = Self.double(bytes, 13)
        let count = Int(Self.uint32(bytes, 21))
        var keys: [UInt64] = []
        keys.reserveCapacity(count)
        var i = 29
        var prev: UInt64 = 0
        while keys.count < count && i < bytes.count {
            var value: UInt64 = 0
            var shift: UInt64 = 0
            while i < bytes.count {
                let b = bytes[i]
                i += 1
                value |= UInt64(b & 0x7F) << shift
                if b & 0x80 == 0 { break }
                shift += 7
            }
            prev += value
            keys.append(prev)
        }
        guard keys.count == count else { return nil }
        self.keys = keys
    }

    /// For tests: cells along the given polylines.
    public init(lines: [[(Double, Double)]], latStep: Double = 0.0005, lonStep: Double = 0.00075) {
        self.latStep = latStep
        self.lonStep = lonStep
        var set = Set<UInt64>()
        for line in lines {
            for (a, b) in zip(line, line.dropFirst()) {
                let n = max(1, Int((Geo.distance(a.0, a.1, b.0, b.1) / 20).rounded(.up)))
                for k in 0...n {
                    let t = Double(k) / Double(n)
                    set.insert(Self.key(a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t, latStep, lonStep))
                }
            }
        }
        keys = set.sorted()
    }

    static func key(_ lat: Double, _ lon: Double, _ latStep: Double, _ lonStep: Double) -> UInt64 {
        let ilat = Int64((lat / latStep).rounded(.down)) + latOffset
        let ilon = Int64((lon / lonStep).rounded(.down)) + lonOffset
        return UInt64(ilat << 21 | ilon)
    }

    public func isNear(lat: Double, lon: Double) -> Bool {
        let ilat = Int64((lat / latStep).rounded(.down)) + Self.latOffset
        let ilon = Int64((lon / lonStep).rounded(.down)) + Self.lonOffset
        for dy in -1...1 {
            for dx in -1...1 where contains(UInt64((ilat + Int64(dy)) << 21 | (ilon + Int64(dx)))) {
                return true
            }
        }
        return false
    }

    private func contains(_ key: UInt64) -> Bool {
        var lo = 0, hi = keys.count - 1
        while lo <= hi {
            let mid = (lo + hi) / 2
            if keys[mid] == key { return true }
            if keys[mid] < key { lo = mid + 1 } else { hi = mid - 1 }
        }
        return false
    }

    static func double(_ b: [UInt8], _ o: Int) -> Double {
        var bits: UInt64 = 0
        for k in 0..<8 { bits |= UInt64(b[o + k]) << (8 * UInt64(k)) }
        return Double(bitPattern: bits)
    }

    static func uint32(_ b: [UInt8], _ o: Int) -> UInt32 {
        UInt32(b[o]) | UInt32(b[o + 1]) << 8 | UInt32(b[o + 2]) << 16 | UInt32(b[o + 3]) << 24
    }
}

public struct GeoPlace: Equatable, Sendable {
    public var lat: Double
    public var lon: Double
    public var country: String
    public var name: String

    public init(lat: Double, lon: Double, country: String, name: String) {
        self.lat = lat
        self.lon = lon
        self.country = country
        self.name = name
    }
}

/// Named points (stations, airports, towns), sorted by latitude for band searches.
public final class GeoPoints: @unchecked Sendable {
    private let places: [GeoPlace]

    public var count: Int { places.count }

    public init?(data: Data) {
        let b = [UInt8](data)
        guard b.count >= 9, b[0..<4] == [0x57, 0x42, 0x50, 0x54], b[4] == 1 else { return nil } // "WBPT"
        let count = Int(RailIndex.uint32(b, 5))
        var list: [GeoPlace] = []
        list.reserveCapacity(count)
        var o = 9
        while list.count < count && o + 11 <= b.count {
            let lat = Double(Int32(bitPattern: RailIndex.uint32(b, o))) / 1e6
            let lon = Double(Int32(bitPattern: RailIndex.uint32(b, o + 4))) / 1e6
            let cc = String(decoding: b[(o + 8)..<(o + 10)], as: UTF8.self)
            let n = Int(b[o + 10])
            guard o + 11 + n <= b.count else { return nil }
            let name = String(decoding: b[(o + 11)..<(o + 11 + n)], as: UTF8.self)
            list.append(GeoPlace(lat: lat, lon: lon, country: cc, name: name))
            o += 11 + n
        }
        guard list.count == count else { return nil }
        places = list
    }

    public init(places: [GeoPlace]) {
        self.places = places.sorted { $0.lat < $1.lat }
    }

    /// The closest point within `meters`, with its distance.
    public func nearest(lat: Double, lon: Double, within meters: Double) -> (GeoPlace, Double)? {
        let band = meters / 111_000
        var lo = 0, hi = places.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if places[mid].lat < lat - band { lo = mid + 1 } else { hi = mid }
        }
        var best: (GeoPlace, Double)?
        var i = lo
        while i < places.count && places[i].lat <= lat + band {
            let p = places[i]
            let d = Geo.distance(lat, lon, p.lat, p.lon)
            if d <= meters && d < (best?.1 ?? .infinity) { best = (p, d) }
            i += 1
        }
        return best
    }
}

/// All offline data together; any part may be missing (tests, failed load).
public struct Geodata: Sendable {
    public var rail: RailIndex?
    public var stations: GeoPoints?
    public var airports: GeoPoints?
    public var towns: GeoPoints?

    public init(rail: RailIndex? = nil, stations: GeoPoints? = nil, airports: GeoPoints? = nil, towns: GeoPoints? = nil) {
        self.rail = rail
        self.stations = stations
        self.airports = airports
        self.towns = towns
    }

    public static let none = Geodata()

    /// Loads rail.bin, stations.bin, airports.bin and towns.bin from a folder.
    public static func load(from directory: URL) -> Geodata {
        func data(_ name: String) -> Data? { try? Data(contentsOf: directory.appendingPathComponent(name)) }
        return Geodata(rail: data("rail.bin").flatMap(RailIndex.init(data:)),
                       stations: data("stations.bin").flatMap(GeoPoints.init(data:)),
                       airports: data("airports.bin").flatMap(GeoPoints.init(data:)),
                       towns: data("towns.bin").flatMap(GeoPoints.init(data:)))
    }

    /// "near Peine": the nearest town within 15 km.
    public func townName(lat: Double, lon: Double) -> String? {
        towns?.nearest(lat: lat, lon: lon, within: 15_000)?.0.name
    }
}
