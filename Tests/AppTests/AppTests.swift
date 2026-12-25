import XCTest
import PDFKit
@testable import WorkLog

/// Checks that need the iPhone's frameworks: backup encryption that matches Android, the PDF report.
final class AppTests: XCTestCase {
    override func setUp() {
        WLCalendar.timeZone = TimeZone(identifier: "Asia/Jerusalem")!
        Lang.use("en")
    }

    /// A file encrypted the way the Android app does it (PBKDF2-SHA256 120k + AES-GCM, "WLENC1").
    func testCryptoBox_readsAndroidFile() throws {
        let android = Data(base64Encoded: "V0xFTkMxAAECAwQFBgcICQoLDA0OD2RlZmdoaWprbG1ub3afyHlOkGC7CLkLeeINkyu7kFaW8GOu0PqDEC8x1ywLL9JUqp/ESVOBRgZRD45/x6D4cclZPVNd09eOF55yLERhNeVhkbCk3ZcLtLXSbHI0s74ZfS5y/+PGD/a8Ug2vIeSocF6X3xQO6lZF87s=")!
        XCTAssertTrue(CryptoBox.isEncrypted(android))
        let plain = try XCTUnwrap(CryptoBox.decrypt(android, password: "päss-ש"))
        XCTAssertTrue(String(decoding: plain, as: UTF8.self).contains("worklog-backup"))
        XCTAssertNil(CryptoBox.decrypt(android, password: "wrong"))
        var changed = android
        changed[changed.count - 1] ^= 1
        XCTAssertNil(CryptoBox.decrypt(changed, password: "päss-ש"))
    }

    func testCryptoBox_roundTrip() throws {
        let data = Data("{\"format\":\"worklog-backup\"}".utf8)
        let enc = try XCTUnwrap(CryptoBox.encrypt(data, password: "secret1"))
        XCTAssertNotEqual(enc, CryptoBox.encrypt(data, password: "secret1"))       // a new salt every time
        XCTAssertEqual(CryptoBox.decrypt(enc, password: "secret1"), data)
    }

    func session(_ day: LocalDate, _ a: Int, _ b: Int) -> WorkSession {
        WorkSession(id: Int64(day.epochDay * 100 + a), checkIn: day.at(a, 0), checkOut: day.at(b, 30))
    }

    /// The report shows only days, check-in/out times and hours, the number of work days and total hours. No goals.
    func testPdfReport_onlyDaysAndHours() throws {
        let m = YearMonth(2026, 11)
        let list = (2...27).map { LocalDate(2026, 11, $0) }.filter { [7, 1, 2, 3, 4].contains($0.dayOfWeek) }.map { session($0, 8, 16) }
            + [WorkSession(id: 9999, checkIn: LocalDate(2026, 11, 29).at(8, 0), checkOut: nil)]
        for lang in ["en", "he"] {
            Lang.use(lang)
            var labels = ReportLabels.current()
            labels.weekTotal = L("report_week_total")
            let data = PdfReport.make(month: m, sessions: list, labels: labels)
            let doc = try XCTUnwrap(PDFDocument(data: data))
            XCTAssertGreaterThanOrEqual(doc.pageCount, 1)
            let text = (0..<doc.pageCount).compactMap { doc.page(at: $0)?.string }.joined(separator: "\n")
            XCTAssertTrue(text.contains(L("report_work_days")), lang)
            XCTAssertTrue(text.contains("8h 30m") || text.contains("8 ש׳ 30 ד׳"), lang)
            for w in ["goal", "Goal", "target", "Target", "left", "If you stop", "Weekly", "weekly", "Today"] {
                XCTAssertFalse(text.contains(w), "\(lang): \(w)")
            }
        }
    }

    /// Payslips stay out of iCloud and computer backups of the iPhone; the hours don't.
    func testPayslips_stayOutOfDeviceBackup() throws {
        let d = WorkLogData(folder: FileManager.default.temporaryDirectory.appendingPathComponent("wl-\(UUID().uuidString)", isDirectory: true))
        func leftOut(_ url: URL) throws -> Bool {
            var u = URL(fileURLWithPath: url.path)
            u.removeAllCachedResourceValues()
            return try u.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup ?? false
        }
        _ = d.checkIn()
        for month in 1...2 {             // every save makes a new file
            d.pay.put(Payslip(id: 0, year: 2025, month: month, employer: "A", gross: 10_000, tax: 500))
            XCTAssertTrue(try leftOut(d.pay.url))
        }
        XCTAssertTrue(try leftOut(d.pay.preparedFolder()))
        d.apply(try DataBackup.parse(d.backupJson()), replace: false)
        XCTAssertTrue(try leftOut(d.folder.appendingPathComponent("before_restore.json")))
        XCTAssertFalse(try leftOut(d.work.url))
    }

    func testStrings_everyKeyInBothLanguages() throws {
        func keys(_ lang: String) throws -> Set<String> {
            let path = try XCTUnwrap(Bundle.main.path(forResource: "Localizable", ofType: "strings", inDirectory: nil, forLocalization: lang))
            return Set((NSDictionary(contentsOfFile: path) as? [String: String] ?? [:]).keys)
        }
        let en = try keys("en"), he = try keys("he")
        XCTAssertGreaterThan(en.count, 400)
        let missing = en.filter { !he.contains($0) && !$0.hasSuffix("_one") && !$0.hasSuffix("_other") }
        XCTAssertEqual(missing.count, 0, missing.sorted().joined(separator: ", "))
        Lang.use("he")
        XCTAssertEqual(L("btn_check_in"), "כניסה")
        XCTAssertEqual(LP("day_sessions", 1), "משמרת אחת")
    }
}
