import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// Brings in hours from a CSV or Excel (.xlsx) file: WorkLog's own reports or another app's export.
/// It looks for a header row with a date and a check-in / check-out column (English or Hebrew).
public enum Importer {
    public struct Result { public let sessions: [WorkSession]; public let skipped: Int }
    public struct BadFile: Error {}

    public static let maxBytes = 8 * 1024 * 1024
    static let maxRows = 20_000

    static let dateWords = ["date", "day", "תאריך", "יום"]
    static let inWords = ["in", "check in", "check-in", "start", "from", "כניסה", "התחלה", "משעה"]
    static let outWords = ["out", "check out", "check-out", "end", "to", "יציאה", "סיום", "עד שעה"]
    static let noteWords = ["note", "notes", "comment", "הערה", "הערות"]

    public static func read(_ data: Data, inflate: (Data, Int) -> Data?) throws -> Result {
        guard data.count <= maxBytes else { throw BadFile() }
        let rows: [[String]]
        if data.count > 2 && data[data.startIndex] == 0x50 && data[data.startIndex + 1] == 0x4B {
            rows = try xlsxRows(data, inflate: inflate)
        } else {
            rows = csvRows(String(decoding: data, as: UTF8.self))
        }
        return try fromRows(rows)
    }

    public static func fromRows(_ rows: [[String]]) throws -> Result {
        guard let headerIndex = rows.prefix(30).firstIndex(where: { r in
            column(r, dateWords) >= 0 && (column(r, inWords) >= 0 || column(r, outWords) >= 0)
        }) else { throw BadFile() }
        let header = rows[headerIndex]
        let cDate = column(header, dateWords), cIn = column(header, inWords), cOut = column(header, outWords)
        let cNote = column(header, noteWords)
        func cell(_ r: [String], _ i: Int) -> String? { i >= 0 && i < r.count ? r[i] : nil }
        var out: [WorkSession] = []
        var skipped = 0
        for row in rows.dropFirst(headerIndex + 1).prefix(maxRows) {
            if row.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) { continue }
            guard let date = parseDate(cell(row, cDate)) else { skipped += 1; continue }
            let tin = parseTime(cell(row, cIn)), tout = parseTime(cell(row, cOut))
            if tin == nil && tout == nil { skipped += 1; continue }
            let inMs = tin.map { date.at($0.0, $0.1) }
            var outMs = tout.map { date.at($0.0, $0.1) }
            if let a = inMs, let b = outMs, b <= a { outMs = b + 86_400_000 }
            if let a = inMs, let b = outMs, b - a > 24 * hourMs { skipped += 1; continue }
            var note = cell(row, cNote).map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(SessionLimits.maxNote)) }
            if note?.isEmpty == true { note = nil }
            out.append(WorkSession(id: 0, checkIn: inMs, checkOut: outMs, note: note))
        }
        return Result(sessions: out, skipped: skipped)
    }

    static func column(_ row: [String], _ words: [String]) -> Int {
        row.firstIndex { cell in
            let c = cell.trimmingCharacters(in: .whitespaces).lowercased()
            return words.contains { w in c == w || c.hasPrefix(w + " ") || c.hasSuffix(" " + w) || (w.count > 3 && c.contains(w)) }
        } ?? -1
    }

    public static func parseDate(_ text: String?) -> LocalDate? {
        guard let full = text?.trimmingCharacters(in: .whitespaces), !full.isEmpty else { return nil }
        let t = String(full.split(separator: " ").first ?? "")
        if let serial = Double(t), serial >= 20_000, serial <= 80_000 {
            return LocalDate(1899, 12, 30).plusDays(Int(serial))
        }
        // ISO date-time ("2026-03-01T08:00")
        if t.count >= 10, let d = LocalDate.parse(String(t.prefix(10))) { return d }
        let parts = t.split(whereSeparator: { "/.-".contains($0) }).map(String.init)
        guard parts.count == 3, let a = Int(parts[0]), let b = Int(parts[1]), let c = Int(parts[2]) else { return nil }
        func valid(_ y: Int, _ m: Int, _ d: Int) -> LocalDate? {
            guard (1...12).contains(m), d >= 1, d <= YearMonth(y, m).lengthOfMonth, (1900...2200).contains(y) else { return nil }
            return LocalDate(y, m, d)
        }
        if parts[0].count == 4 { return valid(a, b, c) }                     // yyyy-M-d
        let year = parts[2].count == 2 ? 2000 + c : c
        return valid(year, b, a) ?? valid(year, a, b)                         // d/M/yyyy, else M/d/yyyy
    }

    /// (hour, minute)
    public static func parseTime(_ text: String?) -> (Int, Int)? {
        guard let t = text?.trimmingCharacters(in: .whitespaces), !t.isEmpty, t != "—", t != "-" else { return nil }
        // Excel keeps times as a part of a day (a date and time: the day number plus that part)
        if let v = Double(t), v >= 0, v < 80_000, v <= 1 || v >= 20_000 {
            let f = v <= 1 ? v : v - v.rounded(.down)
            let mins = ((Int((f * 86_400).rounded()) + 30) / 60) % 1440
            return (mins / 60, mins % 60)
        }
        guard let re = try? NSRegularExpression(pattern: "(\\d{1,2})[:.](\\d{2})"),
              let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)),
              let r1 = Range(m.range(at: 1), in: t), let r2 = Range(m.range(at: 2), in: t),
              let h = Int(t[r1]), let mi = Int(t[r2]) else { return nil }
        let lower = t.lowercased()
        let pm = lower.contains("pm") && h < 12
        let am12 = lower.contains("am") && h == 12
        guard (0...23).contains(h), (0...59).contains(mi) else { return nil }
        return (pm ? h + 12 : (am12 ? 0 : h), mi)
    }

    /// CSV with commas, semicolons or tabs, and quoted cells.
    public static func csvRows(_ text: String) -> [[String]] {
        var body = Array(text)
        if body.first == "\u{FEFF}" { body.removeFirst() }
        let firstLine = body.prefix { $0 != "\n" && $0 != "\r" && $0 != "\r\n" }
        let sep: Character = [",", ";", "\t"].max { a, b in firstLine.filter { $0 == a }.count < firstLine.filter { $0 == b }.count } ?? ","
        var rows: [[String]] = []
        var row: [String] = []
        var cell = ""
        var quoted = false
        var i = 0
        while i < body.count && rows.count < maxRows + 30 {
            let ch = body[i]
            if quoted && ch == "\"" && i + 1 < body.count && body[i + 1] == "\"" { cell.append("\""); i += 1 }
            else if ch == "\"" { quoted.toggle() }
            else if !quoted && ch == sep { row.append(cell); cell = "" }
            else if !quoted && (ch == "\n" || ch == "\r" || ch == "\r\n") {
                if ch == "\r" && i + 1 < body.count && body[i + 1] == "\n" { i += 1 }
                row.append(cell); cell = ""; rows.append(row); row = []
            } else { cell.append(ch) }
            i += 1
        }
        if !cell.isEmpty || !row.isEmpty { row.append(cell); rows.append(row) }
        return rows
    }

    /// The first sheet of an .xlsx file (shared strings and plain values).
    public static func xlsxRows(_ data: Data, inflate: (Data, Int) -> Data?) throws -> [[String]] {
        guard let files = ZipReader.entries(data, names: ["xl/sharedStrings.xml", "xl/worksheets/sheet1.xml"],
                                            maxTotal: 4 * maxBytes, inflate: inflate),
              let sheet = files["xl/worksheets/sheet1.xml"] else { throw BadFile() }
        var strings: [String] = []
        if let shared = files["xl/sharedStrings.xml"] {
            let h = SharedStrings()
            let p = XMLParser(data: shared)
            p.delegate = h
            p.parse()
            strings = h.strings
        }
        let h = SheetRows(strings: strings, maxRows: maxRows + 30)
        let p = XMLParser(data: sheet)
        p.delegate = h
        p.parse()
        return h.rows
    }

    final class SharedStrings: NSObject, XMLParserDelegate {
        var strings: [String] = []
        var inSi = false, inT = false
        var text = ""
        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
            if name == "si" { inSi = true; text = "" } else if name == "t" { inT = true }
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) { if inSi && inT { text += string } }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            if name == "si" { inSi = false; strings.append(text) } else if name == "t" { inT = false }
        }
    }

    final class SheetRows: NSObject, XMLParserDelegate {
        let strings: [String]
        let maxRows: Int
        var rows: [[String]] = []
        var row: [String] = []
        var col = 0
        var type = ""
        var value = ""
        var inValue = false
        init(strings: [String], maxRows: Int) { self.strings = strings; self.maxRows = maxRows }

        static func colIndex(_ ref: String) -> Int {
            var n = 0
            for ch in ref.unicodeScalars {
                guard ch.value >= 65 && ch.value <= 90 else { break }
                n = n * 26 + Int(ch.value - 64)
            }
            return min(max(n - 1, 0), 200)
        }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
            switch name {
            case "row": row = []
            case "c": type = attributes["t"] ?? ""; col = SheetRows.colIndex(attributes["r"] ?? ""); value = ""
            case "v", "t": inValue = true
            default: break
            }
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) { if inValue { value += string } }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            switch name {
            case "v", "t": inValue = false
            case "c":
                var v = value
                if type == "s" {
                    let i = Int(value.trimmingCharacters(in: .whitespaces)) ?? -1
                    v = i >= 0 && i < strings.count ? strings[i] : ""
                }
                while row.count < col { row.append("") }
                if row.count == col { row.append(v) }
            case "row":
                rows.append(row)
                if rows.count >= maxRows { parser.abortParsing() }
            default: break
            }
        }
    }
}
