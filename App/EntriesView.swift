import SwiftUI

struct EntriesView: View {
    @EnvironmentObject var model: AppModel
    @Binding var showSettings: Bool

    var body: some View {
        let m = model.shownMonth
        let list = model.sessions.sessions(in: m).sorted { $0.time > $1.time }
        let days = Dictionary(grouping: list, by: { $0.day }).sorted { $0.key > $1.key }
        List {
            Section {
                HStack {
                    Button { model.shownMonth = m.plusMonths(-1) } label: { Image(systemName: "chevron.backward") }.buttonStyle(.borderless)
                    Spacer()
                    Text(verbatim: Fmt.month(m)).font(.headline)
                    Spacer()
                    Button { model.shownMonth = m.plusMonths(1) } label: { Image(systemName: "chevron.forward") }
                        .buttonStyle(.borderless).disabled(m >= YearMonth.now())
                }
            }
            if list.isEmpty {
                Text(verbatim: L("no_entries")).foregroundStyle(.secondary)
            }
            ForEach(days, id: \.key) { day, items in
                Section {
                    ForEach(items) { s in
                        Button { model.editing = EntryDraft(session: s, isNew: false) } label: { SessionRow(session: s, now: model.now) }
                            .buttonStyle(.plain)
                            .swipeActions {
                                Button(role: .destructive) { model.delete(s) } label: { Label(L("delete"), systemImage: "trash") }
                            }
                            .accessibilityIdentifier("entry")
                    }
                } header: {
                    HStack {
                        Text(verbatim: Fmt.longDay(day))
                        Spacer()
                        let total = items.filter { $0.isComplete || $0.isActive(model.now) }.reduce(Int64(0)) { $0 + $1.duration(model.now) }
                        Text(verbatim: formatDuration(total)).monospacedDigit()
                    }
                }
            }
        }
        .navigationTitle(L("entries"))
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { SettingsButton(show: $showSettings) }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    let d = m == YearMonth.now() ? model.today : m.atDay(1)
                    model.editing = EntryDraft(session: WorkSession(id: 0, checkIn: d.at(9, 0), checkOut: d.at(17, 0), job: model.profile.currentJob), isNew: true)
                } label: { Image(systemName: "plus") }
                .accessibilityLabel(L("add"))
                .accessibilityIdentifier("addEntry")
            }
        }
    }
}

/// Add or change an entry: the day, a check-in and/or a check-out time, a note and the job.
struct EntryEditor: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    let draft: EntryDraft
    @State private var day = Date()
    @State private var hasIn = true
    @State private var hasOut = true
    @State private var inTime = Date()
    @State private var outTime = Date()
    @State private var note = ""
    @State private var job = 0
    @State private var error: String?
    @State private var overlap: String?
    @State private var loaded = false

    var body: some View {
        Form {
            Section {
                DatePicker(L("report_col_date"), selection: $day, in: ...Date(), displayedComponents: .date)
                Toggle(L("pick_check_in"), isOn: $hasIn)
                if hasIn { DatePicker(L("pick_check_in"), selection: $inTime, displayedComponents: .hourAndMinute).labelsHidden() }
                Toggle(L("pick_check_out"), isOn: $hasOut)
                if hasOut { DatePicker(L("pick_check_out"), selection: $outTime, displayedComponents: .hourAndMinute).labelsHidden() }
                if let d = duration { Text(verbatim: L("entry_duration", formatDuration(d))).foregroundStyle(.secondary) }
                if hasIn != hasOut { Text(verbatim: L("entry_one_time")).font(.footnote).foregroundStyle(.secondary) }
            }
            Section {
                TextField(L("entry_note"), text: $note, axis: .vertical).lineLimit(1...4)
                if model.profile.hasJobs {
                    Picker(L("choose_job"), selection: $job) {
                        Text(verbatim: L("job_main")).tag(0)
                        ForEach(model.profile.jobs) { j in Text(verbatim: j.name).tag(j.id) }
                    }
                }
            }
            if let e = error { Text(verbatim: e).foregroundStyle(.red).accessibilityIdentifier("entryError") }
            if !draft.isNew {
                Section {
                    Button(L("delete"), role: .destructive) { model.delete(draft.session); dismiss() }
                }
            }
        }
        .environment(\.locale, Lang.locale)
        .navigationTitle(L(draft.isNew ? "entry_add_title" : "entry_edit_title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button(L("cancel")) { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button(L("save")) { save(force: false) }.accessibilityIdentifier("saveEntry") }
        }
        .alert(L("overlap_title"), isPresented: Binding(get: { overlap != nil }, set: { if !$0 { overlap = nil } })) {
            Button(L("overlap_save")) { save(force: true) }
            Button(L("overlap_fix"), role: .cancel) {}
        } message: { Text(verbatim: overlap ?? "") }
        .onAppear(perform: load)
    }

    func load() {
        guard !loaded else { return }
        loaded = true
        let s = draft.session
        day = Date(ms: s.day.at(12, 0))
        hasIn = s.checkIn != nil
        hasOut = s.checkOut != nil || draft.isNew
        inTime = Date(ms: s.checkIn ?? s.day.at(9, 0))
        outTime = Date(ms: s.checkOut ?? (s.checkIn.map { $0 + 8 * hourMs } ?? s.day.at(17, 0)))
        note = s.note ?? ""
        job = s.job
    }

    func ms(_ t: Date) -> Int64 {
        let (h, m) = hourMinute(t.ms)
        return LocalDate(ms: day.ms).at(h, m)
    }

    /// The check-out on the next day when it is earlier than the check-in (a night shift).
    var times: (Int64?, Int64?) {
        let a = hasIn ? ms(inTime) : nil
        var b = hasOut ? ms(outTime) : nil
        if let x = a, let y = b, y <= x { b = y + 24 * hourMs }
        return (a, b)
    }

    var duration: Int64? {
        let (a, b) = times
        guard let x = a, let y = b else { return nil }
        return y - x
    }

    func save(force: Bool) {
        let (a, b) = times
        let now = nowMs() + 60_000
        if a == nil && b == nil { error = L("entry_need_time"); return }
        if let x = a, x > now { error = L("err_in_future"); return }
        if let y = b, y > now { error = L("err_out_future"); return }
        var s = draft.session
        s.checkIn = a
        s.checkOut = b
        let n = note.trimmingCharacters(in: .whitespacesAndNewlines)
        s.note = n.isEmpty ? nil : String(n.prefix(SessionLimits.maxNote))
        s.job = job
        if !force, let o = model.sessions.overlapping(s).first {
            let other = "\(o.checkIn.map(formatClock) ?? "") – \(o.checkOut.map(formatClock) ?? L("session_now"))"
            overlap = L("overlap_msg", other)
            return
        }
        model.save(s)
        dismiss()
    }
}
