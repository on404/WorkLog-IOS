import Foundation

/// Israeli income tax on a year of salary, to estimate a refund (Form 135). An estimate only.
public enum IsraelTax {
    /// Upper limits (annual ₪) of the 10%, 14%, 20%, 31%, 35% and 47% brackets; above the last: +3% surtax.
    static let brackets: [Int: [Double]] = [
        2020: [75_960, 108_960, 174_960, 243_120, 505_920, 651_600],
        2021: [75_480, 108_360, 173_880, 241_680, 502_920, 647_640],
        2022: [77_400, 110_880, 178_080, 247_440, 514_920, 663_240],
        2023: [81_480, 116_760, 187_440, 260_520, 542_160, 698_280],
        2024: [84_120, 120_720, 193_800, 269_280, 560_280, 721_560],
        2025: [84_120, 120_720, 193_800, 269_280, 560_280, 721_560],
        2026: [84_120, 120_720, 228_000, 301_200, 560_280, 721_560]
    ]
    static let rates: [Double] = [0.10, 0.14, 0.20, 0.31, 0.35, 0.47]
    static let pointValues: [Int: Int] = [2020: 2628, 2021: 2616, 2022: 2676, 2023: 2820, 2024: 2904, 2025: 2904, 2026: 2904]

    public static let donationCredit = 0.35
    public static let donationMin = 200.0
    public static let yearsBack = 6

    public static var firstYear: Int { brackets.keys.min()! }
    public static var lastYear: Int { brackets.keys.max()! }
    public static func knows(_ year: Int) -> Bool { brackets[year] != nil }
    public static func pointValue(_ year: Int) -> Int { pointValues[year] ?? pointValues[lastYear]! }

    public static func grossTax(_ year: Int, _ income: Double) -> Double {
        let limits = brackets[year] ?? brackets[lastYear]!
        var tax = 0.0, lower = 0.0
        for (i, upper) in limits.enumerated() {
            if income > lower { tax += (min(income, upper) - lower) * rates[i] }
            lower = upper
        }
        if income > lower { tax += (income - lower) * (rates.last! + 0.03) }
        return tax
    }

    public static func tax(_ year: Int, income: Double, points: Double, donations: Double) -> Double {
        let credit = donations >= donationMin ? min(donations, income * 0.3) * donationCredit : 0
        return max(0, grossTax(year, income) - points * Double(pointValue(year)) - credit)
    }

    /// The last day a refund for [year] can be asked for.
    public static func deadline(_ year: Int) -> LocalDate { LocalDate(year + yearsBack, 12, 31) }
}

/// One month's payslip.
public struct Payslip: Hashable, Identifiable, Sendable {
    public var id: Int64
    public var year: Int
    public var month: Int
    public var employer: String
    /// Taxable salary this month (ברוטו למס).
    public var gross: Double
    public var tax: Double
    public var points: Double = 0
    /// The saved file ("" = none), a name inside the app's payslips folder.
    public var file: String = ""
    public init(id: Int64, year: Int, month: Int, employer: String, gross: Double, tax: Double, points: Double = 0, file: String = "") {
        self.id = id; self.year = year; self.month = month; self.employer = employer
        self.gross = gross; self.tax = tax; self.points = points; self.file = file
    }
}

public struct TaxYear: Hashable, Sendable {
    public var year: Int
    public var points: Double = 2.25
    public var donations: Double = 0
    public init(year: Int, points: Double = 2.25, donations: Double = 0) { self.year = year; self.points = points; self.donations = donations }
}

public struct RefundCheck: Equatable, Sendable {
    public let year: Int
    public let months: Int
    public let employers: Int
    public let gross: Double
    public let withheld: Double
    public let due: Double
    public let pointsOnSlips: Double
    public let info: TaxYear
    public let finished: Bool

    public var refund: Double { withheld - due }
    public var partYear: Bool { finished && (1...11).contains(months) }
    public var twoEmployers: Bool { employers > 1 }
    public var missingPoints: Bool { pointsOnSlips > 0 && info.points - pointsOnSlips >= 0.25 }
}

public struct PayslipData: Equatable, Sendable {
    public var slips: [Payslip] = []
    public var years: [Int: TaxYear] = [:]
    public init(slips: [Payslip] = [], years: [Int: TaxYear] = [:]) { self.slips = slips; self.years = years }

    public static let maxSlips = 400

    public func year(_ y: Int) -> TaxYear { years[y] ?? TaxYear(year: y) }

    public func check(_ year: Int, today: LocalDate = .today()) -> RefundCheck? {
        let s = slips.filter { $0.year == year }
        if s.isEmpty { return nil }
        let info = self.year(year)
        let gross = s.reduce(0) { $0 + $1.gross }
        return RefundCheck(
            year: year, months: Set(s.map { $0.month }).count,
            employers: Set(s.map { $0.employer.trimmingCharacters(in: .whitespaces).lowercased() }).count,
            gross: gross, withheld: s.reduce(0) { $0 + $1.tax },
            due: IsraelTax.tax(year, income: gross, points: info.points, donations: info.donations),
            pointsOnSlips: s.map { $0.points }.filter { $0 > 0 }.max() ?? 0,
            info: info, finished: year < today.year)
    }

    public func toJson() -> [String: Any] {
        [
            "payslips": slips.map { p in
                ["id": p.id, "year": p.year, "month": p.month, "employer": p.employer,
                 "gross": p.gross, "tax": p.tax, "points": p.points, "file": p.file] as [String: Any]
            },
            "taxYears": years.values.sorted { $0.year < $1.year }.map { ["year": $0.year, "points": $0.points, "donations": $0.donations] }
        ]
    }

    /// Reads and checks the numbers (bad entries are left out).
    public static func parse(_ o: [String: Any]) -> PayslipData {
        var out = PayslipData()
        let a = o["payslips"] as? [Any] ?? []
        for (i, item) in a.prefix(PayslipData.maxSlips).enumerated() {
            guard let p = item as? [String: Any] else { continue }
            let year = J.int(p["year"]) ?? 0, month = J.int(p["month"]) ?? 0
            let gross = J.double(p["gross"]) ?? -1, tax = J.double(p["tax"]) ?? -1
            guard (2000...2100).contains(year), (1...12).contains(month), gross >= 0, gross <= 10_000_000,
                  tax >= 0, tax <= gross else { continue }
            var file = p["file"] as? String ?? ""
            if file.count > 60 || file.contains("..") || file.range(of: "^[A-Za-z0-9_.-]*$", options: .regularExpression) == nil { file = "" }
            out.slips.append(Payslip(id: Int64(J.int(p["id"]) ?? (i + 1)), year: year, month: month,
                                     employer: String((p["employer"] as? String ?? "").prefix(60)), gross: gross, tax: tax,
                                     points: min(max(J.double(p["points"]) ?? 0, 0), 30), file: file))
        }
        for item in (o["taxYears"] as? [Any] ?? []).prefix(50) {
            guard let t = item as? [String: Any], let year = J.int(t["year"]), (2000...2100).contains(year) else { continue }
            out.years[year] = TaxYear(year: year, points: min(max(J.double(t["points"]) ?? 2.25, 0), 30),
                                      donations: min(max(J.double(t["donations"]) ?? 0, 0), 10_000_000))
        }
        return out
    }
}

/// Reads a payslip's text and finds the month, taxable salary, income tax and credit points. Best effort.
public enum PayslipReader {
    public struct Found: Equatable {
        public var year: Int?
        public var month: Int?
        public var gross: Double?
        public var tax: Double?
        public var points: Double?
    }

    static let number = try! NSRegularExpression(pattern: "\\d{1,3}(?:,\\d{3})+(?:\\.\\d{1,2})?|\\d+(?:\\.\\d{1,2})?")
    static let monthYear = try! NSRegularExpression(pattern: "\\b(0?[1-9]|1[0-2])\\s*[/.\\-]\\s*(20\\d{2})\\b")

    static func numbers(_ line: String) -> [Double] {
        number.matches(in: line, range: NSRange(line.startIndex..., in: line)).compactMap { m in
            Range(m.range, in: line).flatMap { Double(line[$0].replacingOccurrences(of: ",", with: "")) }
        }
    }

    static func findMonthYear(_ s: String) -> (Int, Int)? {
        guard let m = monthYear.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              let r1 = Range(m.range(at: 1), in: s), let r2 = Range(m.range(at: 2), in: s),
              let mo = Int(s[r1]), let y = Int(s[r2]) else { return nil }
        return (y, mo)
    }

    static func has(_ line: String, _ label: String) -> Bool { line.range(of: label, options: .caseInsensitive) != nil }

    public static func read(_ text: String) -> Found {
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let my = lines.lazy.compactMap { l -> (Int, Int)? in
            has(l, "חודש") || has(l, "תלוש") || has(l, "Month") ? findMonthYear(l) : nil
        }.first ?? findMonthYear(text)
        func amount(_ labels: [String], exclude: [String] = [], pick: ([Double]) -> Double?) -> Double? {
            for l in lines where labels.contains(where: { has(l, $0) }) && !exclude.contains(where: { has(l, $0) }) {
                if let v = pick(numbers(l).filter { $0 >= 1 && $0 < 10_000_000 }) { return v }
            }
            return nil
        }
        let gross = amount(["ברוטו למס", "חייב במס", "הכנסה חייבת", "שכר למס", "Taxable"], pick: { $0.max() })
            ?? amount(["סה\"כ ברוטו", "סה״כ ברוטו", "שכר ברוטו", "ברוטו", "Gross"], pick: { $0.max() })
        let tax = amount(["מס הכנסה", "Income tax"], exclude: ["ברוטו", "חייב", "Gross", "נקודות"], pick: { $0.first })
        var points: Double? = nil
        for l in lines where has(l, "נקודות זיכוי") || has(l, "נק' זיכוי") || has(l, "Credit points") {
            if let p = numbers(l).first(where: { $0 >= 0.25 && $0 <= 20 && ($0 * 4).truncatingRemainder(dividingBy: 1) < 0.01 }) { points = p; break }
        }
        return Found(year: my?.0, month: my?.1, gross: gross, tax: (gross == nil || (tax ?? 0) < gross!) ? tax : nil, points: points)
    }
}

/// Small helpers to read JSON numbers safely (never a true/false as a number).
public enum J {
    #if canImport(Darwin)
    static func isBool(_ v: Any) -> Bool {
        if let n = v as? NSNumber { return CFGetTypeID(n) == CFBooleanGetTypeID() }
        return v is Bool
    }
    #else
    static func isBool(_ v: Any) -> Bool { type(of: v) == Bool.self }
    #endif

    public static func double(_ v: Any?) -> Double? {
        guard let v = v, !isBool(v) else { return nil }
        let d: Double
        if let n = v as? NSNumber { d = n.doubleValue }
        else if let x = v as? Double { d = x }
        else if let x = v as? Int { d = Double(x) }
        else if let x = v as? Int64 { d = Double(x) }
        else { return nil }
        return d.isFinite ? d : nil
    }
    public static func int(_ v: Any?) -> Int? {
        guard let d = double(v), d == d.rounded(), abs(d) < 9e15 else { return nil }
        return Int(d)
    }
    public static func int64(_ v: Any?) -> Int64? {
        guard let d = double(v), d == d.rounded(), abs(d) < 9e18 else { return nil }
        if let n = v as? NSNumber { return n.int64Value }
        if let x = v as? Int64 { return x }
        if let x = v as? Int { return Int64(x) }
        return Int64(d)
    }
    public static func bool(_ v: Any?, _ def: Bool) -> Bool {
        guard let v = v else { return def }
        if let b = v as? Bool { return b }
        if let n = v as? NSNumber { return n.boolValue }
        return def
    }
    public static func string(_ v: Any?, _ def: String = "") -> String { v as? String ?? def }
}
