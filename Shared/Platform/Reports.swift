import Foundation

extension ReportLabels {
    /// The report's words in the app's language, with the optional name / employer / job lines.
    static func current(job: String? = nil) -> ReportLabels {
        let p = Env.data.settings.load().profile
        var l = ReportLabels()
        l.title = L("report_title"); l.generated = Lang.string("report_generated")
        l.date = L("report_col_date"); l.checkIn = L("report_col_in"); l.checkOut = L("report_col_out")
        l.hours = L("report_col_hours"); l.decimal = L("report_col_decimal"); l.note = L("report_col_note")
        l.noEntries = L("report_no_entries"); l.dayTotal = Lang.string("report_day_total"); l.missing = L("report_missing")
        l.inProgress = L("in_progress"); l.summary = L("report_summary"); l.workDays = L("report_work_days")
        l.totalHours = L("report_total_hours"); l.hoursUnit = L("report_hours_unit"); l.page = Lang.string("report_page")
        l.incomplete = { n in LP("report_incomplete", n) }
        var header: [String] = []
        if !p.name.trimmingCharacters(in: .whitespaces).isEmpty { header.append(L("report_name", p.name)) }
        if !p.employer.trimmingCharacters(in: .whitespaces).isEmpty { header.append(L("report_employer", p.employer)) }
        if let j = job { header.append(L("report_job", j)) }
        l.header = header
        l.weekTotal = p.weeklyTotals ? L("report_week_total") : nil
        l.signature = p.name.isEmpty && p.employer.isEmpty ? nil : L("report_signature")
        l.rtl = Lang.isHebrew
        l.localeId = Lang.locale.identifier
        return l
    }
}

enum ReportFormat: String, CaseIterable, Identifiable {
    case pdf, xlsx, csv
    var id: String { rawValue }
    var label: String { L(self == .pdf ? "format_pdf" : self == .xlsx ? "format_excel" : "format_csv") }
}

enum ReportMaker {
    /// The report file for a month (and optionally one job), written to a temporary folder for sharing.
    static func make(_ format: ReportFormat, month: YearMonth, job: Int?) -> URL? {
        let p = Env.data.settings.load().profile
        var sessions = Env.data.work.sessions(in: month)
        var jobName: String? = nil
        if let j = job {
            sessions = sessions.filter { $0.job == j }
            jobName = p.jobName(j, main: L("job_main"))
        }
        let labels = ReportLabels.current(job: jobName)
        let data: Data
        switch format {
        case .csv: data = SheetExport.csvData(sessions, labels)
        case .xlsx: data = SheetExport.xlsxData(month, sessions, labels)
        case .pdf:
            #if os(iOS)
            data = PdfReport.make(month: month, sessions: sessions, labels: labels)
            #else
            return nil
            #endif
        }
        let suffix = jobName.map { "-" + $0.replacingOccurrences(of: "/", with: "-") } ?? ""
        let name = "WorkLog-\(month)\(suffix).\(format.rawValue)"
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("reports", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        do { try data.write(to: url, options: .atomic) } catch { return nil }
        Env.data.settings.edit { s in
            if !s.local.exportedMonths.contains(month.description) { s.local.exportedMonths.append(month.description) }
        }
        return url
    }
}

#if os(iOS)
import UIKit

/// The monthly report on A4 pages, like the Android app: one line per entry (date, check in, check out, hours)
/// and a summary with the number of work days and the total hours. No goals. Hebrew gets a mirrored page.
enum PdfReport {
    static let pageW: CGFloat = 595, pageH: CGFloat = 842
    static let margin: CGFloat = 40, rowH: CGFloat = 22
    static var bottomLimit: CGFloat { pageH - 50 }
    static let primary = UIColor(red: 0x4F / 255, green: 0x46 / 255, blue: 0xE5 / 255, alpha: 1)
    static let text = UIColor(red: 0x1F / 255, green: 0x29 / 255, blue: 0x37 / 255, alpha: 1)
    static let muted = UIColor(red: 0x6B / 255, green: 0x72 / 255, blue: 0x80 / 255, alpha: 1)
    static let stripe = UIColor(red: 0xF4 / 255, green: 0xF6 / 255, blue: 0xFB / 255, alpha: 1)
    static let headBg = UIColor(red: 0xEE / 255, green: 0xF2 / 255, blue: 0xFF / 255, alpha: 1)
    static let colDate = margin + 12, colIn: CGFloat = 270, colOut: CGFloat = 370
    static var colHoursEnd: CGFloat { pageW - margin - 12 }

    static func make(month: YearMonth, sessions: [WorkSession], labels: ReportLabels, now: Date = Date()) -> Data {
        let r = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: pageW, height: pageH))
        return r.pdfData { ctx in
            let w = Writer(ctx: ctx, month: month, t: labels, now: now)
            w.render(sessions.sorted { $0.time < $1.time })
        }
    }

    final class Writer {
        let ctx: UIGraphicsPDFRendererContext
        let month: YearMonth
        let t: ReportLabels
        let now: Date
        let locale: Locale
        var pageNo = 0
        var y: CGFloat = 0
        var open = false

        init(ctx: UIGraphicsPDFRendererContext, month: YearMonth, t: ReportLabels, now: Date) {
            self.ctx = ctx; self.month = month; self.t = t; self.now = now
            locale = Locale(identifier: t.localeId)
        }

        func fmt(_ ms: Int64, _ template: String) -> String {
            let f = DateFormatter()
            f.locale = locale
            f.timeZone = WLCalendar.timeZone
            f.setLocalizedDateFormatFromTemplate(template)
            return f.string(from: Date(ms: ms))
        }
        func clock(_ ms: Int64) -> String { formatClock(ms) }

        func x(_ v: CGFloat) -> CGFloat { t.rtl ? pageW - v : v }

        func font(_ size: CGFloat, bold: Bool = false) -> UIFont { bold ? .boldSystemFont(ofSize: size) : .systemFont(ofSize: size) }

        /// Text that starts at [at] (left edge in English, right edge in Hebrew); [base] is the baseline.
        func start(_ s: String, _ at: CGFloat, _ base: CGFloat, _ f: UIFont, _ c: UIColor) {
            draw(s, at, base, f, c, alignEnd: false)
        }
        /// Text that ends at [at] (numbers in the last column).
        func end(_ s: String, _ at: CGFloat, _ base: CGFloat, _ f: UIFont, _ c: UIColor) {
            draw(s, at, base, f, c, alignEnd: true)
        }

        func draw(_ s: String, _ at: CGFloat, _ base: CGFloat, _ f: UIFont, _ c: UIColor, alignEnd: Bool) {
            let p = NSMutableParagraphStyle()
            p.baseWritingDirection = t.rtl ? .rightToLeft : .leftToRight
            let attrs: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: c, .paragraphStyle: p]
            let str = NSAttributedString(string: s, attributes: attrs)
            let size = str.size()
            let px = x(at)
            // left-aligned in English start / right-aligned in Hebrew start, and the other way round for end
            let rightAligned = t.rtl != alignEnd
            let left = rightAligned ? px - size.width : px
            str.draw(at: CGPoint(x: left, y: base - f.ascender))
        }

        func rect(_ l: CGFloat, _ top: CGFloat, _ r: CGFloat, _ bottom: CGFloat) -> CGRect {
            t.rtl ? CGRect(x: pageW - r, y: top, width: r - l, height: bottom - top) : CGRect(x: l, y: top, width: r - l, height: bottom - top)
        }

        func fill(_ r: CGRect, _ c: UIColor, radius: CGFloat = 0) {
            c.setFill()
            (radius > 0 ? UIBezierPath(roundedRect: r, cornerRadius: radius) : UIBezierPath(rect: r)).fill()
        }

        func render(_ sessions: [WorkSession]) {
            newPage(first: true)
            tableHeader()
            if sessions.isEmpty {
                y += 20
                start(t.noEntries, PdfReport.colDate, y, font(11), PdfReport.muted)
            }
            var days: [(LocalDate, [WorkSession])] = []
            for s in sessions {
                if let last = days.last, last.0 == s.day { days[days.count - 1].1.append(s) } else { days.append((s.day, [s])) }
            }
            var cal = Calendar(identifier: .gregorian)
            cal.locale = locale
            let firstWeekday = cal.firstWeekday     // 1 = Sunday
            func weekOf(_ d: LocalDate) -> LocalDate { d.previousOrSame(firstWeekday == 1 ? 7 : firstWeekday - 1) }
            for (i, (date, list)) in days.enumerated() {
                for (j, s) in list.enumerated() { row(i, s, showDate: j == 0) }
                if list.count > 1 { dayTotalRow(i, list) }
                let next = i + 1 < days.count ? days[i + 1].0 : nil
                if t.weekTotal != nil && (next == nil || weekOf(next!) != weekOf(date)) {
                    weekTotalRow(sessions.filter { weekOf($0.day) == weekOf(date) })
                }
            }
            summary(sessions.summarize())
            signature()
            finishPage()
        }

        func newPage(first: Bool) {
            ctx.beginPage()
            open = true
            pageNo += 1
            if first {
                fill(CGRect(x: 0, y: 0, width: PdfReport.pageW, height: 96), PdfReport.primary)
                start(t.title, PdfReport.margin, 50, font(24, bold: true), .white)
                let m = fmt(month.atDay(15).at(12, 0), "LLLLyyyy")
                start(m.prefix(1).uppercased() + m.dropFirst(), PdfReport.margin, 76, font(15), .white)
                end(String(format: t.generated, fmt(now.ms, "ddMMMyyyyHHmm")), PdfReport.pageW - PdfReport.margin, 76, font(9), .white)
                y = 124
                for line in t.header {
                    start(line, PdfReport.margin, y, font(11, bold: true), PdfReport.text)
                    y += 16
                }
                if !t.header.isEmpty { y += 6 }
            } else {
                y = PdfReport.margin + 10
            }
        }

        func finishPage() {
            guard open else { return }
            let s = NSAttributedString(string: String(format: t.page, pageNo), attributes: [.font: font(9), .foregroundColor: PdfReport.muted])
            let size = s.size()
            s.draw(at: CGPoint(x: (PdfReport.pageW - size.width) / 2, y: PdfReport.pageH - 24 - font(9).ascender))
            open = false
        }

        func tableHeader() {
            fill(rect(PdfReport.margin, y, PdfReport.pageW - PdfReport.margin, y + 28), PdfReport.headBg, radius: 6)
            let base = y + 18
            let f = font(11, bold: true)
            start(t.date, PdfReport.colDate, base, f, PdfReport.primary)
            start(t.checkIn, PdfReport.colIn, base, f, PdfReport.primary)
            start(t.checkOut, PdfReport.colOut, base, f, PdfReport.primary)
            end(t.hours, PdfReport.colHoursEnd, base, f, PdfReport.primary)
            y += 32
        }

        @discardableResult
        func startRow(_ dayIndex: Int) -> Bool {
            var broke = false
            if y + PdfReport.rowH > PdfReport.bottomLimit {
                finishPage(); newPage(first: false); tableHeader(); broke = true
            }
            if dayIndex % 2 == 1 { fill(rect(PdfReport.margin, y, PdfReport.pageW - PdfReport.margin, y + PdfReport.rowH), PdfReport.stripe) }
            return broke
        }

        func row(_ dayIndex: Int, _ s: WorkSession, showDate: Bool) {
            let broke = startRow(dayIndex)
            let base = y + 15
            let f = font(11)
            if showDate || broke { start(fmt(s.time, "EEEddMMMyyyy"), PdfReport.colDate, base, f, PdfReport.text) }
            if let i = s.checkIn { start(clock(i), PdfReport.colIn, base, f, PdfReport.text) }
            else { start(t.missing, PdfReport.colIn, base, f, PdfReport.muted) }
            if let o = s.checkOut {
                var label = clock(o)
                if let i = s.checkIn, LocalDate(ms: i) != LocalDate(ms: o) { label += " (+1)" }
                start(label, PdfReport.colOut, base, f, PdfReport.text)
            } else if s.isActive() {
                start(t.inProgress, PdfReport.colOut, base, f, PdfReport.muted)
            } else {
                start(t.missing, PdfReport.colOut, base, f, PdfReport.muted)
            }
            if s.isComplete { end(formatDuration(s.duration()), PdfReport.colHoursEnd, base, font(11, bold: true), PdfReport.text) }
            else { end("—", PdfReport.colHoursEnd, base, f, PdfReport.muted) }
            y += PdfReport.rowH
        }

        func dayTotalRow(_ dayIndex: Int, _ day: [WorkSession]) {
            startRow(dayIndex)
            let base = y + 15
            let total = day.filter { $0.isComplete }.reduce(Int64(0)) { $0 + $1.duration() }
            start(String(format: t.dayTotal, day.count), PdfReport.colIn, base, font(10), PdfReport.muted)
            end(formatDuration(total), PdfReport.colHoursEnd, base, font(11, bold: true), PdfReport.primary)
            y += PdfReport.rowH
        }

        func weekTotalRow(_ week: [WorkSession]) {
            if y + PdfReport.rowH > PdfReport.bottomLimit { finishPage(); newPage(first: false); tableHeader() }
            fill(rect(PdfReport.margin, y, PdfReport.pageW - PdfReport.margin, y + PdfReport.rowH), PdfReport.headBg)
            let base = y + 15
            start(t.weekTotal ?? "", PdfReport.colIn, base, font(10, bold: true), PdfReport.primary)
            end(formatDuration(week.filter { $0.isComplete }.reduce(Int64(0)) { $0 + $1.duration() }), PdfReport.colHoursEnd, base,
                font(11, bold: true), PdfReport.primary)
            y += PdfReport.rowH
        }

        func signature() {
            guard let sig = t.signature else { return }
            if y + 60 > PdfReport.bottomLimit { finishPage(); newPage(first: false) }
            y += 44
            start(sig, PdfReport.margin, y, font(11), PdfReport.text)
        }

        func summary(_ sum: MonthSummary) {
            let boxH: CGFloat = sum.incomplete > 0 ? 120 : 96
            if y + 20 + boxH > PdfReport.bottomLimit { finishPage(); newPage(first: false) }
            y += 20
            fill(rect(PdfReport.margin, y, PdfReport.pageW - PdfReport.margin, y + boxH), PdfReport.headBg, radius: 10)
            fill(rect(PdfReport.margin, y, PdfReport.margin + 6, y + boxH), PdfReport.primary, radius: 3)
            let left = PdfReport.margin + 22
            let right = PdfReport.pageW - PdfReport.margin - 18
            start(t.summary, left, y + 24, font(14, bold: true), PdfReport.text)
            start(t.workDays, left, y + 50, font(12), PdfReport.text)
            end(String(sum.workDays), right, y + 50, font(13, bold: true), PdfReport.primary)
            start(t.totalHours, left, y + 76, font(12), PdfReport.text)
            end("\(formatDuration(sum.totalMillis))  (\(formatDecimalHours(sum.totalMillis)) \(t.hoursUnit))", right, y + 76,
                font(13, bold: true), PdfReport.primary)
            if sum.incomplete > 0 { start(t.incomplete(sum.incomplete), left, y + 102, font(10), PdfReport.muted) }
            y += boxH
        }
    }
}
#endif
