import SwiftUI
import PDFKit
import Vision
import UniformTypeIdentifiers
import QuickLook

/// "Pay & tax": this month's hours and pay by the rules, payslips, and a yearly income tax refund check.
struct PayView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    @State private var data = PayslipData()
    @State private var editing: SlipDraft?
    @State private var picking = false
    @State private var yearInfo: TaxYear?
    @State private var steps = false
    @State private var pdfPassword: PendingPdf?
    @State private var typed = ""
    @State private var message: String?
    @State private var preview: URL?

    struct SlipDraft: Identifiable {
        let id = UUID()
        var slip: Payslip
        var note: String?
        var fileData: Data?
        var fileExt: String = ""
    }

    struct PendingPdf { let data: Data; let wrong: Bool }

    var body: some View {
        List {
            monthSection
            slipsSection
            ForEach(years, id: \.self) { y in yearSection(y) }
            Section {
                Text(verbatim: L("tax_how_short"))
                Button(L("tax_steps")) { steps = true }
                Link(L("tax_open_form"), destination: URL(string: Lang.isHebrew ? "https://www.gov.il/he/service/itc135" : "https://www.gov.il/en/service/itc135")!)
            } header: { Text(verbatim: L("tax_how_title")) } footer: { Text(verbatim: L("tax_disclaimer")) }
        }
        .navigationTitle(L("pay_tax_title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("done")) { dismiss() } } }
        .onAppear { data = Env.data.pay.load() }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.pdf, .image]) { r in
            guard case .success(let url) = r else { return }
            let ok = url.startAccessingSecurityScopedResource()
            defer { if ok { url.stopAccessingSecurityScopedResource() } }
            guard let d = try? Data(contentsOf: url), d.count <= 15 * 1024 * 1024 else { message = L("payslip_bad_file"); return }
            read(d, ext: url.pathExtension.lowercased(), password: nil)
        }
        .sheet(item: $editing) { d in PayslipEditor(draft: d) { saved in
            if let s = saved { Env.data.pay.put(s); message = L("payslip_saved") }
            data = Env.data.pay.load()
        } }
        .sheet(item: $yearInfo) { y in TaxYearEditor(info: y) { Env.data.pay.putYear($0); data = Env.data.pay.load() } }
        .alert(L("tax_steps"), isPresented: $steps) { Button(L("close"), role: .cancel) {} } message: { Text(verbatim: L("tax_steps_text")) }
        .alert(L("payslip_password_title"), isPresented: Binding(get: { pdfPassword != nil }, set: { if !$0 { pdfPassword = nil } })) {
            SecureField(L("backup_password"), text: $typed)
            Button(L("payslip_open")) {
                if let p = pdfPassword { pdfPassword = nil; read(p.data, ext: "pdf", password: typed) }
                typed = ""
            }
            Button(L("payslip_by_hand")) {
                if let p = pdfPassword { editing = SlipDraft(slip: blank(), note: L("payslip_type_it"), fileData: p.data, fileExt: "pdf") }
            }
            Button(L("cancel"), role: .cancel) {}
        } message: { Text(verbatim: pdfPassword?.wrong == true ? L("payslip_password_wrong") : L("payslip_password_msg")) }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) { Button(L("close"), role: .cancel) {} }
        .quickLookPreview($preview)
    }

    var years: [Int] { Array(Set(data.slips.map { $0.year })).sorted(by: >) }

    func money(_ v: Double) -> String { Fmt.money(v.rounded()) }
    func hours(_ ms: Int64) -> String { formatDuration(ms) }

    var monthSection: some View {
        let p = model.profile
        let m = YearMonth.now()
        let b = PayCalc.forMonth(model.sessions, model.goal, p, month: m, now: model.now)
        return Section {
            Text(verbatim: L("pay_regular", hours(b.regularMs)))
            if p.jobScope < 100 && b.extraMs > 0 { Text(verbatim: L("pay_extra", hours(b.extraMs))) }
            if b.ot125Ms > 0 || b.ot150Ms > 0 { Text(verbatim: L("pay_overtime", hours(b.ot125Ms), hours(b.ot150Ms))) }
            if b.restMs + b.rest175Ms + b.rest200Ms > 0 { Text(verbatim: L("pay_rest", hours(b.restMs + b.rest175Ms + b.rest200Ms))) }
            if p.jobScope < 100, let sc = b.actualScope { Text(verbatim: L("pay_scope", sc, p.jobScope)).foregroundStyle(.secondary) }
            if b.eveningMs > 0 || b.nightMs > 0 { Text(verbatim: L("pay_shift_hours", hours(b.eveningMs), hours(b.nightMs))) }
            if b.nightShifts > 0 { Text(verbatim: L("pay_night_shifts", b.nightShifts)).font(.footnote).foregroundStyle(.secondary) }
            if p.hasPay && abs(b.shiftExtra) >= 1 { Text(verbatim: L("pay_shift_extra", money(b.shiftExtra))) }
            if p.monthly && p.monthlySalary > 0 {
                Text(verbatim: L("pay_hour_value", Fmt.money(p.hourValue), Fmt.plain(p.fullMonthHours * Double(p.jobScope) / 100))).font(.footnote).foregroundStyle(.secondary)
                if b.overtimeValue >= 1 { Text(verbatim: L("pay_overtime_value", money(b.overtimeValue))) }
                if p.globalOvertime > 0 {
                    Text(verbatim: L("global_covers", money(p.globalOvertime), Fmt.plain((b.globalHours * 10).rounded() / 10), hours(b.overtimeMs)))
                    if b.globalShortfall >= 1 { Text(verbatim: L("global_short_long", money(b.globalShortfall))).foregroundStyle(Theme.warn).fontWeight(.semibold) }
                    else { Text(verbatim: L("global_ok")).font(.footnote).foregroundStyle(.secondary) }
                }
            }
            if p.hasPay { Text(verbatim: L("pay_estimate", money(b.pay))).font(.headline).foregroundStyle(Theme.accent) }
            if p.travelFare > 0 { Text(verbatim: L("pay_travel", b.workDays, money(PayCalc.travel(b, p)))) }
            if let l = Leave.balance(model.goal, p) {
                Text(verbatim: L("leave_line", Fmt.plain((l.vacation * 10).rounded() / 10), Fmt.plain((l.sick * 10).rounded() / 10)))
            }
            Text(verbatim: L("pay_rules_hint", Fmt.plain(p.fullWeekHours), Fmt.plain(p.dayLimitHours))).font(.footnote).foregroundStyle(.secondary)
        } header: { Text(verbatim: L("pay_this_month", Fmt.date(m.atDay(1), "LLLL"))) }
        .accessibilityIdentifier("payMonth")
    }

    var slipsSection: some View {
        Section {
            if data.slips.isEmpty { Text(verbatim: L("payslips_empty")).foregroundStyle(.secondary) }
            ForEach(data.slips.sorted { ($0.year, $0.month) > ($1.year, $1.month) }.prefix(36)) { s in
                Button { editing = SlipDraft(slip: s) } label: {
                    Text(verbatim: L("payslip_row", String(format: "%02d/%d", s.month, s.year), s.employer.isEmpty ? "—" : s.employer, money(s.gross), money(s.tax)))
                        .font(.subheadline)
                }
                .swipeActions {
                    Button(role: .destructive) { Env.data.pay.remove(s.id); data = Env.data.pay.load(); message = L("payslip_deleted") } label: { Label(L("delete"), systemImage: "trash") }
                    if !s.file.isEmpty {
                        Button { preview = Env.data.pay.folder.appendingPathComponent(s.file) } label: { Label(L("payslip_picture"), systemImage: "doc") }
                    }
                }
            }
            Button(L("payslip_add")) { picking = true }
            Button(L("payslip_add_by_hand")) { editing = SlipDraft(slip: blank()) }
        } header: { Text(verbatim: L("payslips_title")) }
    }

    func yearSection(_ y: Int) -> some View {
        let c = data.check(y)
        return Section {
            if let c = c {
                Text(verbatim: L("tax_months", c.months, c.employers))
                Text(verbatim: L("tax_gross", money(c.gross)))
                Text(verbatim: L("tax_withheld", money(c.withheld)))
                if !IsraelTax.knows(y) {
                    Text(verbatim: L("tax_unknown_year")).foregroundStyle(.secondary)
                } else {
                    Text(verbatim: L("tax_due", money(c.due), Fmt.plain(c.info.points)))
                    if !c.finished {
                        Text(verbatim: L("tax_in_progress", money(c.refund))).foregroundStyle(.secondary)
                    } else if c.refund >= 100 {
                        Text(verbatim: L("tax_refund", money(c.refund))).font(.headline).foregroundStyle(Theme.good)
                    } else if c.refund <= -100 {
                        Text(verbatim: L("tax_owe", money(-c.refund))).foregroundStyle(.secondary)
                    } else {
                        Text(verbatim: L("tax_even")).foregroundStyle(.secondary)
                    }
                    if c.partYear { Text(verbatim: L("tax_reason_part_year", c.months)).font(.footnote) }
                    if c.twoEmployers { Text(verbatim: L("tax_reason_two_employers")).font(.footnote) }
                    if c.missingPoints { Text(verbatim: L("tax_reason_points", Fmt.plain(c.pointsOnSlips), Fmt.plain(c.info.points))).font(.footnote) }
                    if c.info.donations >= IsraelTax.donationMin {
                        Text(verbatim: L("tax_reason_donations", money(min(c.info.donations, c.gross * 0.3) * IsraelTax.donationCredit))).font(.footnote)
                    }
                    if c.finished { Text(verbatim: L("tax_deadline", Fmt.date(IsraelTax.deadline(y), "dMMMMyyyy"))).font(.footnote).foregroundStyle(.secondary) }
                }
                Button(L("tax_my_details")) { yearInfo = data.year(y) }
            }
        } header: { Text(verbatim: L("tax_title", y)) }
    }

    func blank() -> Payslip {
        let last = YearMonth.now().plusMonths(-1)
        return Payslip(id: 0, year: last.year, month: last.month, employer: model.profile.employer, gross: 0, tax: 0)
    }

    /// Reads the numbers from a PDF's text or a picture (on the phone), then opens the editor to check them.
    func read(_ d: Data, ext: String, password: String?) {
        if ext == "pdf" || d.prefix(4) == Data("%PDF".utf8) {
            guard let doc = PDFDocument(data: d) else { message = L("payslip_bad_file"); return }
            if doc.isLocked {
                guard let pw = password, doc.unlock(withPassword: pw) else { pdfPassword = PendingPdf(data: d, wrong: password != nil); return }
            }
            let text = (0..<doc.pageCount).compactMap { doc.page(at: $0)?.string }.joined(separator: "\n")
            finish(PayslipReader.read(text), d, "pdf", found: !text.isEmpty)
        } else {
            guard let img = UIImage(data: d)?.cgImage else { message = L("payslip_bad_file"); return }
            let req = VNRecognizeTextRequest { r, _ in
                let lines = (r.results as? [VNRecognizedTextObservation] ?? []).compactMap { $0.topCandidates(1).first?.string }
                DispatchQueue.main.async { finish(PayslipReader.read(lines.joined(separator: "\n")), d, ext.isEmpty ? "jpg" : ext, found: !lines.isEmpty) }
            }
            req.recognitionLevel = .accurate
            if let langs = try? req.supportedRecognitionLanguages() { req.recognitionLanguages = ["he-IL", "en-US"].filter { langs.contains($0) } }
            DispatchQueue.global().async { try? VNImageRequestHandler(cgImage: img).perform([req]) }
        }
    }

    func finish(_ f: PayslipReader.Found, _ d: Data, _ ext: String, found: Bool) {
        var s = blank()
        if let y = f.year { s.year = y }
        if let m = f.month { s.month = m }
        if let g = f.gross { s.gross = g }
        if let t = f.tax { s.tax = t }
        if let p = f.points { s.points = p }
        let ok = found && f.gross != nil
        editing = SlipDraft(slip: s, note: ok ? L("payslip_found") : L(ext == "pdf" ? "payslip_not_found_pdf" : "payslip_type_it"), fileData: d, fileExt: ext)
    }
}

struct PayslipEditor: View {
    @Environment(\.dismiss) var dismiss
    let draft: PayView.SlipDraft
    let done: (Payslip?) -> Void
    @State private var slip = Payslip(id: 0, year: 2026, month: 1, employer: "", gross: 0, tax: 0)
    @State private var error: String?
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Form {
                if let n = draft.note { Text(verbatim: n).font(.footnote).foregroundStyle(.secondary) }
                Section {
                    Stepper(value: $slip.month, in: 1...12) { HStack { Text(verbatim: L("payslip_month")); Spacer(); Text(verbatim: "\(slip.month)") } }
                    Stepper(value: $slip.year, in: 2000...2100) { HStack { Text(verbatim: L("payslip_year")); Spacer(); Text(verbatim: "\(slip.year)") } }
                    TextField(L("payslip_employer"), text: $slip.employer)
                    NumberField(title: L("payslip_gross"), value: slip.gross, range: 0...10_000_000) { slip.gross = $0 }
                    NumberField(title: L("payslip_tax"), value: slip.tax, range: 0...10_000_000) { slip.tax = $0 }
                    NumberField(title: L("payslip_points"), value: slip.points, range: 0...30) { slip.points = $0 }
                } footer: { Text(verbatim: L("payslip_where")) }
                if let e = error { Text(verbatim: e).foregroundStyle(.red) }
            }
            .navigationTitle(L("payslip_edit"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("cancel")) { done(nil); dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(L("save")) { save() } }
            }
            .onAppear { if !loaded { loaded = true; slip = draft.slip } }
        }
    }

    func save() {
        if slip.gross <= 0 { error = L("payslip_bad_amount"); return }
        if slip.tax > slip.gross { error = L("payslip_bad_tax"); return }
        var s = slip
        s.employer = String(s.employer.trimmingCharacters(in: .whitespaces).prefix(60))
        if let d = draft.fileData {
            let folder = Env.data.pay.folder
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let name = "slip-\(s.year)-\(s.month)-\(nowMs()).\(draft.fileExt.isEmpty ? "pdf" : draft.fileExt)"
            if (try? d.write(to: folder.appendingPathComponent(name), options: [.atomic, .completeFileProtection])) != nil { s.file = name }
        }
        done(s)
        dismiss()
    }
}

extension TaxYear: Identifiable { public var id: Int { year } }

struct TaxYearEditor: View {
    @Environment(\.dismiss) var dismiss
    @State var info: TaxYear
    let save: (TaxYear) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NumberField(title: L("tax_points"), value: info.points, range: 0...30) { info.points = $0 }
                    NumberField(title: L("tax_donations"), value: info.donations, range: 0...10_000_000) { info.donations = $0 }
                } footer: { Text(verbatim: L("tax_points_help")) }
            }
            .navigationTitle(L("tax_my_details_year", info.year))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(L("save")) { save(info); dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
