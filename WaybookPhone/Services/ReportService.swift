import Foundation
import UIKit
import WaybookKit

/// Creates the real and employer reports (SPEC 8.4) as PDF and CSV: on request for any
/// range, and for last month when the app is opened on the 1st or later.
@MainActor
final class ReportService {
    /// Reports on request: temporary, shared from the Reports screen.
    private var adHocDirectory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("reports", isDirectory: true)
    }

    /// Monthly reports stay on the phone too, so the Inbox can share them later.
    func monthlyDirectory(model: AppModel) -> URL {
        model.store.directory.appendingPathComponent("reports", isDirectory: true)
    }

    /// PDF and CSV of one report; returns both files.
    func create(_ kind: ReportKind, from first: DayKey, to last: DayKey, model: AppModel, into directory: URL? = nil) throws -> [URL] {
        let labels = ReportLabels.localized
        let report = ReportBuilder.build(kind, from: first, to: last, timeline: model.timeline, engine: model.engine,
                                         places: model.places, notes: model.workNotes, now: model.now)
        let dir = directory ?? adHocDirectory
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let base = Self.fileName(kind, first: first, last: last, labels: labels, calendar: model.calendar)
        let pdf = dir.appendingPathComponent(base + ".pdf")
        let csv = dir.appendingPathComponent(base + ".csv")
        let period = Self.period(first: first, last: last, calendar: model.calendar)
        try ReportPDF.render(report, labels: labels, calendar: model.calendar, period: period, createdAt: model.now).write(to: pdf)
        try ReportFormat.csv(report, labels: labels, calendar: model.calendar).write(to: csv, atomically: true, encoding: .utf8)
        return [pdf, csv]
    }

    /// When last month's reports are due and nothing is open, they are created right away;
    /// otherwise the Inbox asks (Review first / Create anyway).
    func createMonthlyIfDue(model: AppModel) {
        guard let month = model.reportDue, model.openItems(inMonth: month) == 0 else { return }
        createMonthly(month, model: model)
    }

    func createMonthly(_ first: DayKey, model: AppModel) {
        let cal = model.calendar
        let interval = cal.monthInterval(containing: cal.date(first, hour: 12))
        let last = cal.dayKey(interval.end.addingTimeInterval(-1))
        do {
            let dir = monthlyDirectory(model: model)
            let files = try create(.employer, from: first, to: last, model: model, into: dir)
                + create(.real, from: first, to: last, model: model, into: dir)
            model.settings.lastReportMonth = AppModel.monthKey(first)
            Task {
                do {
                    try await model.backup.saveReports(files, model: model)
                } catch {
                    model.message = String(localized: "The reports were created but couldn't be copied to your folder: \(error.localizedDescription)")
                }
            }
        } catch {
            model.message = String(localized: "The reports could not be created: \(error.localizedDescription)")
        }
    }

    /// The employer PDF of a monthly report created earlier.
    func monthlyEmployerPDF(month: String, model: AppModel) -> URL? {
        guard let first = DayKey(month + "-01") else { return nil }
        let cal = model.calendar
        let last = cal.dayKey(cal.monthInterval(containing: cal.date(first, hour: 12)).end.addingTimeInterval(-1))
        let name = Self.fileName(.employer, first: first, last: last, labels: .localized, calendar: cal) + ".pdf"
        let url = monthlyDirectory(model: model).appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    static func isWholeMonth(first: DayKey, last: DayKey, calendar: WaybookCalendar) -> Bool {
        let month = calendar.monthInterval(containing: calendar.date(first, hour: 12))
        return first.day == 1 && last == calendar.dayKey(month.end.addingTimeInterval(-1))
    }

    /// "Arbeitszeit 2026-11", "Arbeitszeit (real) 2026-11-02_2026-11-20".
    static func fileName(_ kind: ReportKind, first: DayKey, last: DayKey, labels: ReportLabels, calendar: WaybookCalendar) -> String {
        let range = isWholeMonth(first: first, last: last, calendar: calendar) ? AppModel.monthKey(first) : "\(first)_\(last)"
        return "\(labels.title(kind)) \(range)".replacingOccurrences(of: "/", with: "-")
    }

    /// "November 2026" or "2 Nov 2026 – 20 Nov 2026".
    static func period(first: DayKey, last: DayKey, calendar: WaybookCalendar) -> String {
        let a = calendar.date(first, hour: 12)
        if isWholeMonth(first: first, last: last, calendar: calendar) {
            return a.formatted(.dateTime.month(.wide).year())
        }
        let b = calendar.date(last, hour: 12)
        return "\(a.formatted(date: .abbreviated, time: .omitted)) – \(b.formatted(date: .abbreviated, time: .omitted))"
    }
}

extension ReportLabels {
    /// The labels in the phone's language.
    static var localized: ReportLabels {
        var l = ReportLabels()
        l.realTitle = String(localized: "Working time (real)")
        l.employerTitle = String(localized: "Working time")
        l.date = String(localized: "Date")
        l.weekday = String(localized: "Day")
        l.start = String(localized: "Start")
        l.end = String(localized: "End")
        l.work = String(localized: "Work")
        l.travel = String(localized: "Travel")
        l.breaks = String(localized: "Breaks")
        l.total = String(localized: "Total")
        l.target = String(localized: "Target")
        l.overtime = String(localized: "Overtime")
        l.separate = String(localized: "Not reported")
        l.places = String(localized: "Places")
        l.transport = String(localized: "Transport")
        l.notes = String(localized: "Descriptions")
        l.remark = String(localized: "Remark")
        l.weekend = String(localized: "Weekend")
        l.absenceNames = Dictionary(uniqueKeysWithValues: AbsenceType.defaults.map { ($0.id, $0.displayName) })
        l.days = String(localized: "days")
        l.homeOffice = String(localized: "Home office")
        l.businessTrip = String(localized: "Business trip")
        l.unconfirmed = String(localized: "unconfirmed")
        l.sum = String(localized: "Sum")
        l.overtimeBefore = String(localized: "Overtime balance at the start")
        l.overtimeAfter = String(localized: "Overtime balance at the end")
        l.separateBefore = String(localized: "Not reported at the start")
        l.separateAfter = String(localized: "Not reported at the end")
        l.registered = String(localized: "Registered overtime")
        l.registeredBefore = String(localized: "Registered overtime at the start")
        l.registeredAfter = String(localized: "Registered overtime at the end")
        l.trips = String(localized: "Business trips")
        l.destinations = String(localized: "Destinations")
        l.weekdays = Calendar.current.shortWeekdaySymbols
        l.modes = Dictionary(uniqueKeysWithValues: TransportMode.allCases.map { ($0, $0.localizedName) })
        return l
    }
}

/// A report as A4 landscape pages: title, day table, sums, balances, trips.
@MainActor
enum ReportPDF {
    static func render(_ report: Report, labels: ReportLabels, calendar: WaybookCalendar, period: String, createdAt: Date) -> Data {
        let page = CGRect(x: 0, y: 0, width: 842, height: 595)
        let margin: CGFloat = 32
        let width = page.width - 2 * margin
        let rowHeight: CGFloat = 13
        let regular = UIFont.monospacedDigitSystemFont(ofSize: 7.5, weight: .regular)
        let bold = UIFont.monospacedDigitSystemFont(ofSize: 7.5, weight: .semibold)
        let titleFont = UIFont.systemFont(ofSize: 15, weight: .semibold)
        let small = UIFont.systemFont(ofSize: 6.5)
        let header = ReportFormat.header(report.kind, labels)
        let numeric = report.kind == .real ? 11 : 10
        var widths: [CGFloat] = [50, 22, 30, 30, 32, 32, 32, 32, 32, 36]
        if report.kind == .real { widths.append(36) }
        let weights: [CGFloat] = report.kind == .real ? [2, 1.5, 2, 4] : [3, 2, 3]
        let rest = width - widths.reduce(0, +)
        widths += weights.map { rest * $0 / weights.reduce(0, +) }
        let title = "\(labels.title(report.kind)) · \(period)"
        let footer = "Waybook · \(createdAt.formatted(date: .numeric, time: .shortened))"

        return UIGraphicsPDFRenderer(bounds: page).pdfData { ctx in
            var y: CGFloat = 0

            func text(_ s: String, _ rect: CGRect, _ font: UIFont, color: UIColor = .black, right: Bool = false) {
                let style = NSMutableParagraphStyle()
                style.lineBreakMode = .byTruncatingTail
                style.alignment = right ? .right : .left
                (s as NSString).draw(in: rect, withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
            }

            func cells(_ values: [String], widths: [CGFloat], font: UIFont, fill: UIColor?, numericUpTo: Int) {
                if let fill {
                    fill.setFill()
                    UIRectFill(CGRect(x: margin, y: y, width: width, height: rowHeight))
                }
                var x = margin
                for (i, value) in values.enumerated() where i < widths.count {
                    text(value, CGRect(x: x + 2, y: y + 2, width: widths[i] - 4, height: rowHeight - 2), font,
                         right: i >= 2 && i < numericUpTo)
                    x += widths[i]
                }
                y += rowHeight
            }

            func newPage(tableHeader: [String]?, tableWidths: [CGFloat], numericUpTo: Int) {
                ctx.beginPage()
                text(title, CGRect(x: margin, y: margin - 8, width: width, height: 20), titleFont)
                text(footer, CGRect(x: margin, y: page.height - margin + 8, width: width, height: 10), small,
                     color: .darkGray, right: true)
                y = margin + 20
                if let tableHeader {
                    cells(tableHeader, widths: tableWidths, font: bold, fill: UIColor(white: 0.88, alpha: 1), numericUpTo: numericUpTo)
                }
            }

            func ensureRoom(_ height: CGFloat, header: [String]?, widths w: [CGFloat], numericUpTo: Int) {
                if y + height > page.height - margin { newPage(tableHeader: header, tableWidths: w, numericUpTo: numericUpTo) }
            }

            newPage(tableHeader: header, tableWidths: widths, numericUpTo: numeric)
            for day in report.days {
                ensureRoom(rowHeight, header: header, widths: widths, numericUpTo: numeric)
                let fill: UIColor? = day.type == .workday ? nil : UIColor(white: 0.95, alpha: 1)
                cells(ReportFormat.row(day, kind: report.kind, labels: labels, calendar: calendar),
                      widths: widths, font: regular, fill: fill, numericUpTo: numeric)
            }
            ensureRoom(rowHeight, header: header, widths: widths, numericUpTo: numeric)
            cells(ReportFormat.sumRow(report, labels: labels), widths: widths, font: bold,
                  fill: UIColor(white: 0.88, alpha: 1), numericUpTo: numeric)

            y += 10
            for (label, value) in ReportFormat.summary(report, labels: labels) {
                ensureRoom(rowHeight, header: nil, widths: [], numericUpTo: 0)
                text(label, CGRect(x: margin, y: y, width: 200, height: rowHeight), regular)
                text(value, CGRect(x: margin + 200, y: y, width: 60, height: rowHeight), bold, right: true)
                y += rowHeight
            }

            if !report.trips.isEmpty {
                let tripHeader = ReportFormat.tripHeader(labels)
                let tripWidths: [CGFloat] = [90, 90, width - 300, 120]
                y += 10
                ensureRoom(rowHeight * 3, header: nil, widths: [], numericUpTo: 0)
                text(labels.trips, CGRect(x: margin, y: y, width: width, height: rowHeight + 2), bold)
                y += rowHeight + 2
                cells(tripHeader, widths: tripWidths, font: bold, fill: UIColor(white: 0.88, alpha: 1), numericUpTo: 0)
                for trip in report.trips {
                    ensureRoom(rowHeight, header: tripHeader, widths: tripWidths, numericUpTo: 0)
                    cells(ReportFormat.tripRow(trip, labels: labels, calendar: calendar), widths: tripWidths,
                          font: regular, fill: nil, numericUpTo: 0)
                }
            }
        }
    }
}
