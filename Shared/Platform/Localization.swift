import Foundation
import SwiftUI

/// The app's words, from Localizable.strings in the app's own language
/// ("" follows the phone, "en" or "he" chosen in Settings).
enum Lang {
    nonisolated(unsafe) static var code: String = ""
    nonisolated(unsafe) private static var bundle: Bundle = .main

    /// The language actually shown: "he" or "en".
    static var effective: String {
        if !code.isEmpty { return code }
        let pref = Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en"
        return pref.hasPrefix("he") || pref.hasPrefix("iw") ? "he" : "en"
    }

    static var isHebrew: Bool { effective == "he" }
    static var locale: Locale { Locale(identifier: isHebrew ? "he_IL" : (Locale.current.identifier.hasPrefix("en") ? Locale.current.identifier : "en_US")) }
    static var layoutDirection: LayoutDirection { isHebrew ? .rightToLeft : .leftToRight }

    static func use(_ c: String) {
        code = c
        let path = Bundle.main.path(forResource: effective, ofType: "lproj")
        bundle = path.flatMap(Bundle.init(path:)) ?? .main
        Durations.hebrew = isHebrew
    }

    static func string(_ key: String) -> String {
        let v = bundle.localizedString(forKey: key, value: "\u{1}", table: nil)
        if v != "\u{1}" { return v }
        // fall back to English, then the key itself
        if let p = Bundle.main.path(forResource: "en", ofType: "lproj"), let b = Bundle(path: p) {
            return b.localizedString(forKey: key, value: key, table: nil)
        }
        return key
    }
}

/// A word or sentence: L("btn_check_in"), L("snack_checked_in", time).
func L(_ key: String, _ args: CVarArg...) -> String {
    let s = Lang.string(key)
    return args.isEmpty ? s.replacingOccurrences(of: "%%", with: "%") : String(format: s, locale: Lang.locale, arguments: args)
}

/// A sentence with a count, choosing the right plural form (one, two, many, other).
func LP(_ key: String, _ n: Int, _ args: CVarArg...) -> String {
    var forms: [String] = []
    if n == 1 { forms.append("one") }
    if n == 2 { forms.append("two") }
    if Lang.isHebrew && n != 0 && n % 10 == 0 && n > 10 { forms.append("many") }
    forms.append("other")
    for f in forms {
        let k = "\(key)_\(f)"
        let s = Lang.string(k)
        if s != k { return String(format: s, locale: Lang.locale, arguments: args.isEmpty ? [n] : args) }
    }
    return key
}

extension Text {
    /// A Text from a string key, in the app's language.
    init(key: String) { self.init(verbatim: L(key)) }
}

enum Fmt {
    static func money(_ v: Double) -> String {
        let f = NumberFormatter()
        f.locale = Lang.locale
        f.numberStyle = .decimal
        f.minimumFractionDigits = v == v.rounded(.down) ? 0 : 2
        f.maximumFractionDigits = 2
        return f.string(from: NSNumber(value: v)) ?? String(v)
    }

    static func plain(_ v: Double) -> String {
        let f = NumberFormatter()
        f.locale = Lang.locale
        f.numberStyle = .decimal
        f.minimumFractionDigits = 0
        f.maximumFractionDigits = 2
        return f.string(from: NSNumber(value: v)) ?? String(v)
    }

    static func date(_ d: LocalDate, _ pattern: String) -> String {
        let f = DateFormatter()
        f.locale = Lang.locale
        f.timeZone = WLCalendar.timeZone
        f.setLocalizedDateFormatFromTemplate(pattern)
        return f.string(from: Date(ms: d.at(12, 0)))
    }

    /// "Thursday, 3 December"
    static func longDay(_ d: LocalDate) -> String { date(d, "EEEEdMMMM") }
    /// "Thu 3 Dec"
    static func shortDay(_ d: LocalDate) -> String { date(d, "EEEdMMM") }
    /// "December 2026"
    static func month(_ m: YearMonth) -> String {
        let f = DateFormatter()
        f.locale = Lang.locale
        f.timeZone = WLCalendar.timeZone
        f.setLocalizedDateFormatFromTemplate("LLLLyyyy")
        return f.string(from: Date(ms: m.atDay(15).at(12, 0)))
    }

    /// A weekday's short name (1 = Monday … 7 = Sunday). Hebrew uses the letter form ("א׳").
    static func weekday(_ d: Int, narrow: Bool = false) -> String {
        if Lang.isHebrew { return ["ב׳", "ג׳", "ד׳", "ה׳", "ו׳", "ש׳", "א׳"][min(max(d, 1), 7) - 1] }
        let f = DateFormatter()
        f.locale = Lang.locale
        let names = narrow ? f.veryShortStandaloneWeekdaySymbols! : f.shortStandaloneWeekdaySymbols!
        return names[d % 7]          // symbols start on Sunday
    }

    static func weekdayLong(_ d: Int) -> String {
        let f = DateFormatter()
        f.locale = Lang.locale
        return f.standaloneWeekdaySymbols[d % 7]
    }
}
