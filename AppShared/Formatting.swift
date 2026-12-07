import SwiftUI
import WaybookKit

enum Fmt {
    /// "5:45" (hours:minutes), never rounded up so totals don't overstate.
    static func duration(_ t: TimeInterval) -> String {
        let m = max(0, Int((t / 60).rounded(.down)))
        return String(format: "%d:%02d", m / 60, m % 60)
    }

    /// A setting's length in the phone's language: "20 min", "1 hr, 30 min", "1 Std., 30 Min.".
    static func interval(_ t: TimeInterval) -> String {
        Duration.seconds(t).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }

    static func time(_ d: Date) -> String {
        d.formatted(date: .omitted, time: .shortened)
    }

    static func day(_ d: Date) -> String {
        d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }

    static func span(_ s: Segment, now: Date) -> String {
        if let end = s.end { return "\(time(s.start))–\(time(end))" }
        return "\(time(s.start))–"
    }
}

extension SegmentKind {
    var title: LocalizedStringKey {
        switch self {
        case .work: return "Work"
        case .travel: return "Travel"
        case .break: return "Break"
        case .private: return "Private"
        }
    }

    var symbol: String {
        switch self {
        case .work: return "briefcase.fill"
        case .travel: return "car.fill"
        case .break: return "cup.and.saucer.fill"
        case .private: return "person.fill"
        }
    }

    var color: Color {
        switch self {
        case .work: return .blue
        case .travel: return .orange
        case .break: return .gray
        case .private: return .green
        }
    }
}

extension TransportMode {
    var localizedName: String {
        switch self {
        case .car: return String(localized: "Car")
        case .train: return String(localized: "Train")
        case .plane: return String(localized: "Plane")
        case .bus: return String(localized: "Bus")
        case .bike: return String(localized: "Bike")
        case .walk: return String(localized: "Walk")
        case .other: return String(localized: "Other")
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .car: return "Car"
        case .train: return "Train"
        case .plane: return "Plane"
        case .bus: return "Bus"
        case .bike: return "Bike"
        case .walk: return "Walk"
        case .other: return "Other"
        }
    }

    var symbol: String {
        switch self {
        case .car: return "car.fill"
        case .train: return "tram.fill"
        case .plane: return "airplane"
        case .bus: return "bus.fill"
        case .bike: return "bicycle"
        case .walk: return "figure.walk"
        case .other: return "ellipsis.circle"
        }
    }
}

extension EntryState {
    var title: LocalizedStringKey {
        switch self {
        case .detected: return "Detected"
        case .confirmed: return "Confirmed"
        case .edited: return "Edited"
        }
    }
}

extension PlaceKind {
    var sortOrder: Int {
        switch self {
        case .home: return 0
        case .workSite: return 1
        case .customer: return 2
        case .private: return 3
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .home: return "Home"
        case .workSite: return "Work site"
        case .customer: return "Customer"
        case .private: return "Private"
        }
    }

    var symbol: String {
        switch self {
        case .home: return "house.fill"
        case .workSite: return "building.2.fill"
        case .customer: return "person.2.fill"
        case .private: return "lock.fill"
        }
    }
}
