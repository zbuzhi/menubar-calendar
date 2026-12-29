import SwiftUI
import CalendarCore
import ServiceManagement

@MainActor final class AppState: ObservableObject {
    @Published var preferences: Preferences { didSet { savePreferences() } }
    @Published var selected = Date()
    @Published var month = Date() { didSet { if holidayUpdatesEnabled { refreshHolidays() } } }
    @Published private(set) var currentDay = Date()
    @Published var clockStart = Date()
    @Published var annual = false
    @Published var calendarVisible = true
    @Published var calendarSession = UUID() {
        didSet { if calendarDetail != nil { calendarDetail = nil } }
    }
    enum CalendarDetail { case moon, holidays, seasons, terms, jump, comparisonEnd }
    @Published var calendarDetail: CalendarDetail?
    func presenting(_ detail: CalendarDetail) -> Binding<Bool> {
        Binding(get:{ self.calendarDetail == detail },set:{ visible in
            if visible { self.calendarDetail = detail }
            else { self.dismiss(detail) }
        })
    }
    func dismiss(_ detail: CalendarDetail) {
        if calendarDetail == detail { calendarDetail = nil }
    }
    @Published private(set) var calendarNavigationRequest = UUID()
    @Published var settingsPresented = false
    @Published var settingsTab = "appearance"
    @Published var formatTarget = "menu"
    @Published var settingsOnLeft = true
    @Published var settingsDock: SettingsDock = .left
    @Published var calendarViewportHeight: CGFloat?
    @Published var settingsViewportHeight: CGFloat?
    @Published private var presentedNoteDate: Date?
    var noteEditorDate: Date? {
        get { presentedNoteDate }
        set {
            // The editor can navigate independently of its original opening date.
            let reusingEditor = newValue.map { isShowingNote(on:$0) } ?? false
            if presentedNoteDate != nil && !reusingEditor && activeNoteDraft?.save() == false { return }
            presentedNoteDate = newValue
            onNotePresentationChange?()
        }
    }
    @Published private(set) var displayedNoteDay: String?
    static let defaultNoteEditorSize = NSSize(width:470,height:570)
    @Published private(set) var noteEditorSize = AppState.defaultNoteEditorSize
    @Published var noteSimpleDisplay = false { didSet { defaults.set(noteSimpleDisplay,forKey:"notes.simpleDisplay") } }
    @Published var notePinned = false { didSet { defaults.set(notePinned,forKey:"notes.pinned"); onNotePinChange?() } }
    private(set) var noteWindowOrigin: NSPoint?
    @Published var settingsWidth: CGFloat = 620
    @Published var calendarWidth: CGFloat = CalendarMetrics.panelWidth
    @Published var availableHeight: CGFloat = 900
    @Published var pinned = false
    @Published var comparison = false
    @Published private(set) var comparisonRequest = UUID()
    @Published var comparisonDate = Date()
    @Published private(set) var noteDocument: NoteDocument {
        didSet { noteDates = Self.nonemptyNoteDates(noteDocument) }
    }
    private var noteDates: Set<String> = []
    private(set) var notesReadOnly = false
    private var notesSourceKey = "notes.v3"
    @Published var toast: String?
    @Published var loginError: String?
    let engine = CalendarEngine()
    static let builtInHolidays = "内置 " + HolidayCalendar.supportedYears.sorted().map(String.init).joined(separator:"、") + " 年调休"
    @Published var holidays = HolidayCalendar()
    @Published var holidayStatus = AppState.builtInHolidays + " · 首次展开时检查更新"
    @Published var holidayUpdating = false
    private var holidayUpdatesEnabled = false
    private var holidayUpdatingAll = false
    private var holidayRefreshID = UUID()
    private let holidayRepository: HolidayRepository?
    let softwareUpdater = SoftwareUpdater()
    var calendarExportDestination: @MainActor (NSSavePanel) -> URL? = { panel in
        AppFileDialog.run(panel) == .OK ? panel.url : nil
    }
    var onNotePinChange: (() -> Void)?
    var onNotePresentationChange: (() -> Void)?
    var onNoteResetSize: (() -> Void)?
    var onNoteClose: (() -> Void)?
    var onNoteAdd: (() -> Void)?
    var onNoteFind: (() -> Void)?
    weak var activeNoteDraft: NoteDraft?
    var onSettings: (() -> Void)?
    var onShowSettings: (() -> Void)?
    var onShowCalendarFromNote: (() -> Void)?
    var onPreferencesChange: (() -> Void)?
    var onPin: (() -> Void)?
    private var clearToast: Task<Void,Never>?
    private let defaults: UserDefaults
    private let pasteboard: NSPasteboard
    init(defaults: UserDefaults = .standard,pasteboard: NSPasteboard = .general,holidayRepository: HolidayRepository? = nil) {
        self.defaults = defaults
        self.pasteboard = pasteboard
        #if CALENDAR_CHECKS
        self.holidayRepository = holidayRepository
        #else
        self.holidayRepository = holidayRepository ?? HolidayRepository()
        #endif
        var loaded = defaults.data(forKey:"preferences.v1").flatMap { try? JSONDecoder().decode(Preferences.self,from:$0) } ?? Preferences()
        loaded.iconSize = CalendarMetrics.iconSize(loaded.iconSize)
        preferences = loaded
        notePinned = defaults.bool(forKey:"notes.pinned")
        noteSimpleDisplay = defaults.bool(forKey:"notes.simpleDisplay")
        if let origin = defaults.array(forKey:"notes.windowOrigin") as? [Double], origin.count == 2, origin.allSatisfy({ $0.isFinite }) {
            noteWindowOrigin = NSPoint(x:origin[0],y:origin[1])
        }
        if let size = defaults.array(forKey:"notes.editorSize") as? [Double], size.count == 2,
           size.allSatisfy({ $0.isFinite }) {
            noteEditorSize = NSSize(width:min(1600,max(380,size[0])),height:min(1600,max(300,size[1])))
        }
        notesSourceKey = defaults.data(forKey:"notes.v3") != nil ? "notes.v3" : "notes.v2"
        if let data = defaults.data(forKey:notesSourceKey) {
            do {
                noteDocument = try NoteDocument.decode(data)
                if notesSourceKey != "notes.v3", let migrated = try? noteDocument.encoded() { defaults.set(migrated,forKey:"notes.v3") }
            }
            catch { noteDocument = NoteDocument(); notesReadOnly = true }
        } else {
            noteDocument = NoteDocument.migrate(defaults.dictionary(forKey:"notes.v1") as? [String:String] ?? [:])
            if let data = try? noteDocument.encoded() { defaults.set(data,forKey:"notes.v3") }
        }
        noteDates = Self.nonemptyNoteDates(noteDocument)
    }
    func setNoteWindowOrigin(_ origin: NSPoint) {
        noteWindowOrigin = origin; defaults.set([origin.x,origin.y],forKey:"notes.windowOrigin")
    }
    func toggleNoteEditor(_ date: Date) {
        noteEditorDate = isShowingNote(on:date) ? nil : date
    }
    func isShowingNote(on date: Date) -> Bool {
        noteEditorDate != nil && displayedNoteDay == engine.key(date)
    }
    func updateDisplayedNoteDay(_ day: String?) {
        if displayedNoteDay != day { displayedNoteDay = day }
    }
    func setNoteEditorSize(_ size: NSSize) {
        let clamped = NSSize(width:min(1600,max(380,size.width)),height:min(1600,max(300,size.height)))
        guard noteEditorSize != clamped else { return }
        noteEditorSize = clamped
        defaults.set([clamped.width,clamped.height],forKey:"notes.editorSize")
    }
    var usesBoldText: Bool { preferences.boldText ?? false }
    var notesFollowCalendarDate: Bool { preferences.notesFollowCalendarDate ?? false }
    func seasonalDay(on date: Date) -> (name: String, day: Int, title: String, interval: String)? {
        func interval(day: Int,length: Int) -> String {
            func label(_ offset: Int) -> String {
                let parts = engine.calendar.dateComponents([.month,.day],from:engine.addingDays(offset,to:date))
                return "\(parts.month!)月\(parts.day!)日"
            }
            return "\(label(1 - day))至\(label(length - day))，共\(length)天"
        }
        if preferences.showSanFu != false, let fu = SanFu(date:date,engine:engine) {
            return (fu.name,fu.day,fu.title,interval(day:fu.day,length:fu.duration))
        }
        if preferences.showWinterNine != false, let nine = WinterNine(date:date,engine:engine) {
            return (nine.name,nine.day,nine.title,interval(day:nine.day,length:9))
        }
        return nil
    }
    func textWeight(_ normal: Font.Weight = .regular) -> Font.Weight { usesBoldText ? .bold : normal }
    var effectiveIconSize: Double { CalendarMetrics.iconSize(preferences.iconSize) }
    var calendarPanelHeight: CGFloat {
        let screen = availableHeight
        let p = preferences
        if annual { return min(screen - 65, comparison ? 760 : 650) }
        let dates = engine.monthDays(month,mondayFirst:p.mondayFirst)
        let gridHeight = stride(from:0,to:dates.count,by:7).reduce(CalendarMetrics.weekdayHeight) { height,start in
            height + weekLayout(dates[start..<start+7]).height + CalendarMetrics.weekSpacing
        }
        let chromeHeight = p.clock ? (p.traditional == "hidden" ? 129.0 : 140.0) : 116.0
        return min(screen - 65, chromeHeight + gridHeight + calendarDateDetailsHeight + (comparison ? 180 : 0))
    }
    func weekLayout(_ dates: ArraySlice<Date>) -> (icons: Bool, secondaryLabels: Bool, seasonLine: Bool, height: CGFloat) {
        let p = preferences
        let needsTerm = !p.lunar || (p.termIcons && p.zodiac == "hidden")
        let hasTerm = needsTerm && dates.contains { SolarTerms.on($0,engine:engine) != nil }
        let icons = p.zodiac != "hidden" || (p.termIcons && hasTerm)
        // A period lasts at least nine days. If it starts this week, it is
        // still active on the last day, whose one-based count gives the offset.
        let start: Date? = dates.last.flatMap { last in
            let fu = p.showSanFu != false ? SanFu(date:last,engine:engine)?.day : nil
            let nine = p.showWinterNine != false ? WinterNine(date:last,engine:engine)?.day : nil
            guard let day = fu ?? nine, day <= dates.count else { return nil }
            return dates[dates.endIndex - day]
        }
        let seasonLine = p.festivals && start.map {
            dayNames($0,term:SolarTerms.on($0,engine:engine)).count > 1
        } == true
        let secondaryLabels = p.lunar || hasTerm || start != nil
            || (p.festivals && dates.contains { engine.festival($0) != nil })
        let height = CalendarMetrics.dayCellHeight(compact:p.compact,icons:icons,secondaryLabels:secondaryLabels)
        return (icons,secondaryLabels,seasonLine,height + (seasonLine ? 12 : 0))
    }
    func dayNames(_ date: Date,lunar: LunarDate? = nil,term: SolarTerm?) -> [String] {
        var names = preferences.festivals ? engine.festivals(date,lunarDate:lunar) : []
        if let term { names.append(term.name) }
        return names
    }
    var overlappingDayNames: String? {
        guard preferences.festivals else { return nil }
        let names = dayNames(selected,term:SolarTerms.on(selected,engine:engine))
        return names.count > 1 ? names.joined(separator:" · ") : nil
    }
    var calendarDateDetailsHeight: CGFloat {
        let p = preferences
        var height = 42.0
        if overlappingDayNames != nil { height += 22 }
        if p.lunar || p.showYear || p.showGanZhi { height += 22 }
        if p.showDayProgress { height += 50 }
        if p.showCapsule {
            height += 36
            if p.showWeek && p.lunarProgress { height += 22 }
        } else if p.showWeek { height += 22 }
        if p.showHolidayCountdown { height += 27 }
        if p.showNotes { height += 40 }
        return height
    }
    var workspaceHeight: CGFloat {
        if settingsPresented && settingsDock == .below, let c = calendarViewportHeight, let s = settingsViewportHeight { return c + s + 1 }
        return min(availableHeight - 12, settingsPresented ? max(480, calendarPanelHeight) : calendarPanelHeight)
    }
    private var accentName: String {
        if preferences.seasonal {
            let i = SolarTerms.surrounding(selected,engine:engine).current.index
            switch i { case 2..<8: return "green"; case 8..<14: return "teal"; case 14..<20: return "orange"; default: return "blue" }
        }
        return preferences.accent
    }
    var accent: Color {
        let dark = preferences.theme == "dark" || (preferences.theme == "system" && NSApp.effectiveAppearance.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua)
        return color(ThemeColors.ink(accentName,dark:dark))
    }
    var selectionColor: Color { color(ThemeColors.selection(accentName)) }
    func calendarInk(_ name: String? = nil,scheme: ColorScheme) -> Color { color(ThemeColors.ink(name ?? accentName,dark:scheme == .dark)) }
    private func color(_ rgb: CalendarCore.RGBColor) -> Color { Color(.sRGB,red:rgb.red,green:rgb.green,blue:rgb.blue,opacity:1) }
    var colorScheme: ColorScheme? { preferences.theme == "system" ? nil : preferences.theme == "dark" ? .dark : .light }
    private static func nonemptyNoteDates(_ document: NoteDocument) -> Set<String> {
        Set(document.entries.lazy.filter { !$0.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty }.map(\.date))
    }
    func hasNotes(on date: String) -> Bool { noteDates.contains(date) }
    var note: String {
        let entries = noteDocument.entries(date:engine.key(selected)).filter { !$0.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty }
        guard !entries.isEmpty else { return "" }
        let snippets = entries.prefix(3).map { entry in
            String(entry.text.prefix(240)).split(whereSeparator:\.isWhitespace).joined(separator:" ")
        }
        return "\(entries.filter(\.isCompleted).count)/\(entries.count) 已完成 · " + snippets.joined(separator:" · ")
    }
    @discardableResult func saveNotes(_ document: NoteDocument) -> Bool {
        guard !notesReadOnly else { message("小记数据版本较新或已损坏，已保留原始数据，请先导出备份"); return false }
        do {
            try document.validate()
            let data = try document.encoded(pretty:false)
            defaults.set(data,forKey:"notes.v3")
            // A managed preference or rejected write can leave the previous value in place.
            guard defaults.data(forKey:"notes.v3") == data else { throw CocoaError(.fileWriteUnknown) }
            noteDocument = document
            return true
        } catch { message("保存失败：\(error.localizedDescription)"); return false }
    }
    var noteStorageDescription: String {
        let bytes = defaults.data(forKey:notesReadOnly ? notesSourceKey : "notes.v3")?.count ?? 0
        return "全部 \(noteDocument.entries.count) 条 · " + ByteCountFormatter.string(fromByteCount:Int64(bytes),countStyle:.file)
    }
    var selectedYear: Int { engine.calendar.component(.year,from:month) }
    func openSettings(tab: String, target: String? = nil) {
        settingsTab = tab
        if let target { formatTarget = target }
        onShowSettings?()
    }
    func savePreferences() {
        if let data = try? JSONEncoder().encode(preferences) { defaults.set(data,forKey:"preferences.v1") }
        onPreferencesChange?()
    }
    func select(_ date: Date) {
        guard CalendarEngine.supportedYears.contains(engine.calendar.component(.year,from:date)) else {
            message("支持查询 1901—2100 年")
            return
        }
        selected = date
        if !engine.calendar.isDate(date,equalTo:month,toGranularity:.month) { month = date }
    }
    func today() { jump(to:Date()) }
    func jump(to date: Date) {
        guard engine.supportedDates.contains(date) else {
            message("支持查询 1901—2100 年")
            return
        }
        select(date)
        annual = false
        calendarNavigationRequest = UUID()
    }
    func updateCurrentDay(_ now: Date) {
        let calendar = engine.calendar
        guard !calendar.isDate(now,inSameDayAs:currentDay) else { return }
        let followedToday = calendar.isDate(selected,inSameDayAs:currentDay)
        let showedToday = !annual && calendar.isDate(month,equalTo:currentDay,toGranularity:.month)
        currentDay = now
        if followedToday { selected = now }
        if followedToday && showedToday && !calendar.isDate(month,equalTo:now,toGranularity:.month) { month = now }
    }
    func shiftedPage(_ amount: Int) -> Date? {
        let component: Calendar.Component = annual ? .year : .month
        guard let start = engine.calendar.dateInterval(of:.month,for:month)?.start,
              let target = engine.calendar.date(byAdding:component,value:amount,to:start),
              CalendarEngine.supportedYears.contains(engine.calendar.component(.year,from:target)) else { return nil }
        return target
    }
    func shift(_ amount: Int, revealGrid: Bool = false) {
        guard let target = shiftedPage(amount) else { return }
        month = target
        if revealGrid { calendarNavigationRequest = UUID() }
    }
    func showComparison(from date: Date? = nil) {
        if let date {
            select(date)
            comparisonDate = currentDay
        }
        comparison = true
        comparisonRequest = UUID()
    }
    func render(_ template: String, at date: Date) -> String { DateFormats.render(template,date:date,engine:engine,iso:preferences.isoWeek) }
    func copy(_ template: String, date: Date = Date()) {
        let value = render(template,at:date)
        guard !value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {
            message("当前格式没有可复制的内容")
            return
        }
        copyText(value)
    }
    @discardableResult func copyText(_ text: String) -> Bool {
        pasteboard.clearContents()
        let copied = pasteboard.setString(text,forType:.string)
        message(copied ? "已复制" : "复制失败")
        return copied
    }
    func message(_ text: String) {
        clearToast?.cancel(); toast = text
        clearToast = Task { try? await Task.sleep(nanoseconds:1_700_000_000); if !Task.isCancelled { toast = nil } }
    }
    var loginEnabled: Bool { SMAppService.mainApp.status == .enabled }
    func setLogin(_ enabled: Bool) {
        loginError = nil
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            if SMAppService.mainApp.status == .requiresApproval {
                loginError = "请在系统设置 → 通用 → 登录项中允许日历启动。"
                SMAppService.openSystemSettingsLoginItems()
            }
        } catch { loginError = "无法更新登录项：\(error.localizedDescription)" }
        objectWillChange.send()
    }
    func refreshHolidays(force: Bool = false) {
        guard let holidayRepository else { return }
        holidayUpdatesEnabled = true
        guard !holidayUpdatingAll else { return }
        let refreshID = UUID()
        holidayRefreshID = refreshID
        holidayUpdatingAll = force
        holidayUpdating = true
        let year = selectedYear
        let monthNumber = engine.calendar.component(.month,from:month)
        holidayStatus = force ? "正在检查全部已发布年份…" : "正在检查 \(year) 年的调休数据…"
        Task {
            defer {
                if holidayRefreshID == refreshID { holidayUpdating = false; holidayUpdatingAll = false }
            }
            let cached = await holidayRepository.cachedRecords()
            applyHolidayRecords(cached)
            let status: String
            if force {
                status = await holidayRepository.refreshAll().summary
            } else {
                status = await holidayRepository.load(year:year).summary
            }
            applyHolidayRecords(await holidayRepository.cachedRecords())
            if holidayRefreshID == refreshID && (force || selectedYear == year) { holidayStatus = status }
            guard !force, holidayRefreshID == refreshID else { return }
            // A January/December grid can contain dates outside the displayed year.
            if monthNumber == 1 { await ensureHolidayYears([year - 1]) }
            if monthNumber == 12 { await ensureHolidayYears([year + 1]) }
        }
    }
    func canLoadHolidayYear(_ year: Int) -> Bool {
        year >= 2007 && year <= engine.calendar.component(.year,from:currentDay) + 1
    }
    func ensureHolidayYears(_ years: Set<Int>) async {
        guard let holidayRepository else { return }
        let requested = years.filter(canLoadHolidayYear)
        guard !requested.isEmpty else { return }
        applyHolidayRecords(await holidayRepository.cachedRecords())
        for year in requested.sorted() {
            guard !Task.isCancelled else { return }
            _ = await holidayRepository.load(year:year)
        }
        applyHolidayRecords(await holidayRepository.cachedRecords())
    }
    private func applyHolidayRecords(_ records: [HolidayYearRecord]) {
        var calendar = HolidayCalendar()
        for record in records.sorted(by: { $0.year < $1.year }) {
            let prefix = "\(record.year)-"
            let entries = record.entries.filter { $0.key.hasPrefix(prefix) }
            guard !entries.isEmpty else { continue }
            if calendar.coveredYears.contains(record.year) {
                // A missing or partial cached year cannot supersede a complete bundled plan.
                guard record.complete, entries.count == record.entries.count else { continue }
                calendar.entries = calendar.entries.filter { !$0.key.hasPrefix(prefix) }
            }
            calendar.entries.merge(entries) { _, new in new }
            if record.complete { calendar.coveredYears.insert(record.year) }
        }
        if calendar.entries != holidays.entries || calendar.coveredYears != holidays.coveredYears { holidays = calendar }
    }
    func noteBackupData() throws -> Data {
        if notesReadOnly {
            guard let original = defaults.data(forKey:notesSourceKey) else { throw CocoaError(.fileReadNoSuchFile) }
            return original
        }
        activeNoteDraft?.commitEditorText()
        let source = activeNoteDraft?.document.cleaned() ?? noteDocument
        try source.validate()
        return try source.encoded()
    }
    func exportNotes() {
        let panel = NSSavePanel(); panel.nameFieldStringValue = AppBrand.noteExportName + ".json"
        guard AppFileDialog.run(panel) == .OK, let url = panel.url else { return }
        do {
            try noteBackupData().write(to:url,options:.atomic)
            message("小记已导出")
        }
        catch { message("导出失败：\(error.localizedDescription)") }
    }
}
