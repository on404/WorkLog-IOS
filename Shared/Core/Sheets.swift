import Foundation

/// Words used in reports, given by the app in its language. Only days and hours: no goals.
public struct ReportLabels: Sendable {
    public var title = "Work Hours Report"
    public var generated = "Generated %@"
    public var date = "Date"
    public var checkIn = "Check in"
    public var checkOut = "Check out"
    public var hours = "Hours"
    public var decimal = "Hours (decimal)"
    public var note = "Note"
    public var noEntries = "No entries for this month."
    public var dayTotal = "Day total · %d sessions"
    public var missing = "— missing"
    public var inProgress = "In progress"
    public var summary = "Summary"
    public var workDays = "Number of work days"
    public var totalHours = "Total hours worked"
    public var hoursUnit = "h"
    public var incomplete: @Sendable (Int) -> String = { n in "\(n) incomplete entr\(n == 1 ? "y" : "ies") (missing check-in or check-out) not counted" }
    public var page = "Page %d"
    /// "Name: …", "Employer: …", "Job: …" (empty = not shown).
    public var header: [String] = []
    /// "Week total" lines (hours only), nil = off.
    public var weekTotal: String? = nil
    public var signature: String? = nil
    public var rtl = false
    public var localeId = "en_US"
    public init() {}
}

/// How durations are written: "8h 05m" in English, "8 ש׳ 05 ד׳" in Hebrew.
public enum Durations {
    nonisolated(unsafe) public static var hebrew = false
}

public func formatDuration(_ ms: Int64) -> String {
    let m = max(0, ms) / 60_000
    return Durations.hebrew ? String(format: "%d ש׳ %02d ד׳", m / 60, m % 60) : String(format: "%dh %02dm", m / 60, m % 60)
}

/// Rounds up: for time still left to work.
public func formatDurationUp(_ ms: Int64) -> String { formatDuration(ceilToMinute(max(0, ms))) }

/// "03:12:45"
public func formatStopwatch(_ ms: Int64) -> String {
    let s = max(0, ms) / 1000
    return String(format: "%02d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
}

/// "8.25"
public func formatDecimalHours(_ ms: Int64) -> String { String(format: "%.2f", Double(max(0, ms)) / 3_600_000.0) }

/// "08:05"
public func formatClock(_ ms: Int64) -> String { let (h, m) = hourMinute(ms); return String(format: "%02d:%02d", h, m) }

/// The monthly report as a spreadsheet (Excel .xlsx or CSV), like the Android app. No goals.
public enum SheetExport {
    static func hm(_ ms: Int64) -> String { let m = ms / 60_000; return String(format: "%d:%02d", m / 60, m % 60) }

    /// A value safe for CSV, also against formula injection in spreadsheet apps.
    static func csv(_ v: String) -> String {
        var s = v
        if let f = s.first, "=+-@\t\r".contains(f) { s = "'" + s }
        if s.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) {
            return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return s
    }

    public static func csvData(_ sessions: [WorkSession], _ l: ReportLabels) -> Data {
        let withNotes = sessions.contains { !($0.note ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
        var out = "\u{FEFF}"
        func line(_ cells: [String]) { out += cells.map(csv).joined(separator: ",") + "\r\n" }
        line(withNotes ? [l.date, l.checkIn, l.checkOut, l.hours, l.decimal, l.note] : [l.date, l.checkIn, l.checkOut, l.hours, l.decimal])
        for s in sessions.sorted(by: { $0.time < $1.time }) {
            var outCell = ""
            if let o = s.checkOut {
                outCell = formatClock(o)
                if let i = s.checkIn, LocalDate(ms: o) != LocalDate(ms: i) { outCell += " (+1)" }
            }
            var cells = [s.day.description, s.checkIn.map(formatClock) ?? "", outCell,
                         s.isComplete ? hm(s.duration()) : "", s.isComplete ? formatDecimalHours(s.duration()) : ""]
            if withNotes { cells.append(s.note ?? "") }
            line(cells)
        }
        let sum = sessions.summarize()
        line([])
        line([l.workDays, String(sum.workDays)])
        line([l.totalHours, hm(sum.totalMillis), formatDecimalHours(sum.totalMillis)])
        if !l.header.isEmpty { line([]); l.header.forEach { line([$0]) } }
        return Data(out.utf8)
    }

    static let sDate = 1, sTime = 2, sDuration = 3, sDecimal = 4, sHeader = 5, sBold = 6, sBoldDuration = 7, sBoldDecimal = 8

    static let styles = """
<?xml version="1.0" encoding="UTF-8" standalone="yes"?><styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><numFmts count="3"><numFmt numFmtId="164" formatCode="[h]:mm"/><numFmt numFmtId="165" formatCode="hh:mm"/><numFmt numFmtId="166" formatCode="0.00"/></numFmts><fonts count="2"><font><sz val="11"/><name val="Calibri"/></font><font><b/><sz val="11"/><name val="Calibri"/></font></fonts><fills count="3"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill><fill><patternFill patternType="solid"><fgColor rgb="FFEEF2FF"/><bgColor indexed="64"/></patternFill></fill></fills><borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs><cellXfs count="9"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/><xf numFmtId="14" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/><xf numFmtId="165" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/><xf numFmtId="164" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/><xf numFmtId="166" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/><xf numFmtId="0" fontId="1" fillId="2" borderId="0" xfId="0" applyFont="1" applyFill="1"/><xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/><xf numFmtId="164" fontId="1" fillId="0" borderId="0" xfId="0" applyNumberFormat="1" applyFont="1"/><xf numFmtId="166" fontId="1" fillId="0" borderId="0" xfId="0" applyNumberFormat="1" applyFont="1"/></cellXfs><cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>
"""

    /// Excel's day number: days since 30 Dec 1899, the time of day as a fraction.
    static func serial(_ ms: Int64) -> Double {
        let d = LocalDate(ms: ms)
        let c = WLCalendar.current.dateComponents([.hour, .minute, .second], from: Date(ms: ms))
        let secs = (c.hour ?? 0) * 3600 + (c.minute ?? 0) * 60 + (c.second ?? 0)
        return Double(d.epochDay - LocalDate(1899, 12, 30).epochDay) + Double(secs) / 86_400.0
    }
    static func serialDay(_ d: LocalDate) -> Double { Double(d.epochDay - LocalDate(1899, 12, 30).epochDay) }

    static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
    static func row(_ r: Int, _ cells: [String]) -> String { "<row r=\"\(r)\">\(cells.joined())</row>" }
    static func num(_ c: String, _ r: Int, _ v: Double, _ s: Int) -> String { "<c r=\"\(c)\(r)\" s=\"\(s)\"><v>\(v)</v></c>" }
    static func str(_ c: String, _ r: Int, _ v: String, _ s: Int) -> String { "<c r=\"\(c)\(r)\" s=\"\(s)\" t=\"inlineStr\"><is><t>\(esc(v))</t></is></c>" }
    static func formula(_ c: String, _ r: Int, _ f: String, _ v: Double, _ s: Int) -> String { "<c r=\"\(c)\(r)\" s=\"\(s)\"><f>\(f)</f><v>\(v)</v></c>" }

    public static func xlsxData(_ month: YearMonth, _ sessions: [WorkSession], _ l: ReportLabels) -> Data {
        let list = sessions.sorted { $0.time < $1.time }
        let sum = sessions.summarize()
        var sheet = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
        sheet += "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">"
        sheet += "<sheetViews><sheetView workbookViewId=\"0\"" + (l.rtl ? " rightToLeft=\"1\"" : "")
        sheet += "><pane ySplit=\"1\" topLeftCell=\"A2\" activePane=\"bottomLeft\" state=\"frozen\"/></sheetView></sheetViews>"
        sheet += "<cols><col min=\"1\" max=\"1\" width=\"14\" customWidth=\"1\"/><col min=\"2\" max=\"4\" width=\"12\" customWidth=\"1\"/><col min=\"5\" max=\"5\" width=\"16\" customWidth=\"1\"/><col min=\"6\" max=\"6\" width=\"40\" customWidth=\"1\"/></cols>"
        let withNotes = list.contains { !($0.note ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
        sheet += "<sheetData>"
        var r = 1
        var head = [str("A", 1, l.date, sHeader), str("B", 1, l.checkIn, sHeader), str("C", 1, l.checkOut, sHeader),
                    str("D", 1, l.hours, sHeader), str("E", 1, l.decimal, sHeader)]
        if withNotes { head.append(str("F", 1, l.note, sHeader)) }
        sheet += row(r, head); r += 1
        for s in list {
            var cells = [num("A", r, serialDay(s.day), sDate)]
            if let i = s.checkIn { cells.append(num("B", r, serial(i), sTime)) }
            if let o = s.checkOut { cells.append(num("C", r, serial(o), sTime)) }
            if s.isComplete {
                let ms = s.duration()
                cells.append(num("D", r, Double(ms) / 86_400_000.0, sDuration))
                cells.append(num("E", r, (Double(ms) / 36_000.0).rounded() / 100.0, sDecimal))
            }
            if let n = s.note, !n.trimmingCharacters(in: .whitespaces).isEmpty { cells.append(str("F", r, n, 0)) }
            sheet += row(r, cells); r += 1
        }
        let last = r - 1
        r += 1
        sheet += row(r, [str("A", r, l.workDays, sBold), num("D", r, Double(sum.workDays), sBold)])
        r += 1
        let total = sum.totalMillis
        let dCells = last >= 2 ? "D2:D\(last)" : "D2:D2"
        let eCells = last >= 2 ? "E2:E\(last)" : "E2:E2"
        sheet += row(r, [str("A", r, l.totalHours, sBold),
                         formula("D", r, "SUM(\(dCells))", Double(total) / 86_400_000.0, sBoldDuration),
                         formula("E", r, "SUM(\(eCells))", (Double(total) / 36_000.0).rounded() / 100.0, sBoldDecimal)])
        if !l.header.isEmpty {
            r += 1
            for line in l.header { r += 1; sheet += row(r, [str("A", r, line, sBold)]) }
        }
        sheet += "</sheetData></worksheet>"
        let name = esc(month.description)
        var zip = ZipWriter()
        zip.add("[Content_Types].xml", "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml\"/></Types>")
        zip.add("_rels/.rels", "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>")
        zip.add("xl/workbook.xml", "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"\(name)\" sheetId=\"1\" r:id=\"rId1\"/></sheets><calcPr calcId=\"0\" fullCalcOnLoad=\"1\"/></workbook>")
        zip.add("xl/_rels/workbook.xml.rels", "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/><Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/></Relationships>")
        zip.add("xl/styles.xml", styles.trimmingCharacters(in: .whitespacesAndNewlines))
        zip.add("xl/worksheets/sheet1.xml", sheet)
        return zip.finish()
    }
}

/// A small ZIP writer (stored entries, no compression): enough for .xlsx files.
public struct ZipWriter {
    private var body = Data()
    private var central = Data()
    private var count = 0

    public init() {}

    static let crcTable: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
        return c
    }

    public static func crc32(_ data: Data) -> UInt32 {
        var c: UInt32 = 0xFFFFFFFF
        for b in data { c = crcTable[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
        return c ^ 0xFFFFFFFF
    }

    private static func le16(_ v: Int) -> Data { var x = UInt16(truncatingIfNeeded: v).littleEndian; return Data(bytes: &x, count: 2) }
    private static func le32(_ v: UInt32) -> Data { var x = v.littleEndian; return Data(bytes: &x, count: 4) }

    public mutating func add(_ name: String, _ text: String) { add(name, Data(text.utf8)) }

    public mutating func add(_ name: String, _ data: Data) {
        let n = Data(name.utf8)
        let crc = ZipWriter.crc32(data)
        let offset = UInt32(body.count)
        // DOS time 1980-01-01 00:00
        var local = Data([0x50, 0x4B, 0x03, 0x04])
        local += ZipWriter.le16(20) + ZipWriter.le16(0x0800) + ZipWriter.le16(0) + ZipWriter.le16(0) + ZipWriter.le16(0x21)
        local += ZipWriter.le32(crc) + ZipWriter.le32(UInt32(data.count)) + ZipWriter.le32(UInt32(data.count))
        local += ZipWriter.le16(n.count) + ZipWriter.le16(0) + n
        body += local + data
        var c = Data([0x50, 0x4B, 0x01, 0x02])
        c += ZipWriter.le16(20) + ZipWriter.le16(20) + ZipWriter.le16(0x0800) + ZipWriter.le16(0) + ZipWriter.le16(0) + ZipWriter.le16(0x21)
        c += ZipWriter.le32(crc) + ZipWriter.le32(UInt32(data.count)) + ZipWriter.le32(UInt32(data.count))
        c += ZipWriter.le16(n.count) + ZipWriter.le16(0) + ZipWriter.le16(0) + ZipWriter.le16(0) + ZipWriter.le16(0)
        c += ZipWriter.le32(0) + ZipWriter.le32(offset) + n
        central += c
        count += 1
    }

    public mutating func finish() -> Data {
        var end = Data([0x50, 0x4B, 0x05, 0x06])
        end += ZipWriter.le16(0) + ZipWriter.le16(0) + ZipWriter.le16(count) + ZipWriter.le16(count)
        end += ZipWriter.le32(UInt32(central.count)) + ZipWriter.le32(UInt32(body.count)) + ZipWriter.le16(0)
        return body + central + end
    }
}

/// Reads entries of a ZIP file. Deflated entries need [inflate] (raw DEFLATE), given by the platform.
public enum ZipReader {
    public static func entries(_ data: Data, names: Set<String>, maxTotal: Int,
                               inflate: (Data, Int) -> Data?) -> [String: Data]? {
        let b = [UInt8](data)
        func u16(_ i: Int) -> Int { i + 1 < b.count ? Int(b[i]) | Int(b[i + 1]) << 8 : 0 }
        func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }
        // find the end of central directory
        guard b.count >= 22 else { return nil }
        var eocd = -1
        var i = b.count - 22
        while i >= max(0, b.count - 22 - 65_535) {
            if b[i] == 0x50 && b[i + 1] == 0x4B && b[i + 2] == 0x05 && b[i + 3] == 0x06 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { return nil }
        let total = u16(eocd + 10)
        var p = u32(eocd + 16)
        var out: [String: Data] = [:]
        var size = 0
        for _ in 0..<total {
            guard p + 46 <= b.count, u32(p) == 0x02014B50 else { return nil }
            let method = u16(p + 10)
            let csize = u32(p + 20), usize = u32(p + 24)
            let nlen = u16(p + 28), elen = u16(p + 30), clen = u16(p + 32)
            let local = u32(p + 42)
            guard p + 46 + nlen <= b.count else { return nil }
            let name = String(decoding: b[(p + 46)..<(p + 46 + nlen)], as: UTF8.self)
            p += 46 + nlen + elen + clen
            guard names.contains(name) else { continue }
            guard local + 30 <= b.count, u32(local) == 0x04034B50 else { return nil }
            let start = local + 30 + u16(local + 26) + u16(local + 28)
            guard start + csize <= b.count else { return nil }
            size += usize
            if size > maxTotal { return nil }       // a "zip bomb"
            let raw = Data(b[start..<(start + csize)])
            switch method {
            case 0: out[name] = raw
            case 8: guard let d = inflate(raw, usize), d.count <= usize + 16 else { return nil }; out[name] = d
            default: return nil
            }
        }
        return out
    }
}
