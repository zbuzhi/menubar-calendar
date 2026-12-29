import AppKit
import SwiftUI
import CalendarCore

@MainActor final class NoteDraft: ObservableObject {
    enum SaveState: String {
        case saved = "已自动保存"
        case pending = "正在保存…"
        case failed = "保存失败，请重试"
    }
    @Published var document = NoteDocument()
    @Published private(set) var saveState: SaveState = .saved
    var saveStatus: String { saveState.rawValue }
    let undo = UndoManager()
    weak var editorWindow: NSWindow?
    private weak var state: AppState?
    private var lastSaved: NoteDocument?
    private var pending: Task<Void,Never>?
    func begin(_ state: AppState) {
        pending?.cancel(); pending = nil
        self.state = state; document = state.noteDocument; lastSaved = document
        saveState = .saved
    }
    func change(_ update: (inout NoteDocument) -> Void) {
        var next = document; update(&next)
        guard next != document else { return }
        replace(next)
    }
    private func replace(_ next: NoteDocument) {
        let previous = document
        undo.registerUndo(withTarget:self) { $0.replace(previous) }
        document = next
        guard state != nil else { return }
        saveState = .pending; pending?.cancel()
        pending = Task { [weak self] in
            do { try await Task.sleep(nanoseconds:400_000_000) } catch { return }
            self?.flush()
        }
    }
    @discardableResult func flush() -> Bool {
        pending?.cancel(); pending = nil
        if saveState == .saved && document == lastSaved { return true }
        let saved = document.cleaned()
        if saved != lastSaved {
            guard state?.saveNotes(saved) == true else {
                saveState = .failed
                return false
            }
            lastSaved = saved
        }
        saveState = .saved
        return true
    }
    func finishEditing(_ id: UUID?) {
        if let id { change { $0.entries.removeAll { $0.id == id && NoteDocument.isEmptyDraft($0) } } }
        flush()
    }
    @discardableResult func save() -> Bool {
        commitEditorText()
        return flush()
    }
    func commitEditorText() {
        (editorWindow?.firstResponder as? GrowingNoteTextView)?.commitText()
    }

}

@MainActor private final class CommandKeyHints: ObservableObject {
    @Published var held = false
    private var monitor: Any?
    private var resignObserver: NSObjectProtocol?
    private var pending: Task<Void,Never>?
    func start(for draft: NoteDraft) {
        guard monitor == nil else { return }
        resignObserver = NotificationCenter.default.addObserver(forName:NSWindow.didResignKeyNotification,object:nil,queue:.main) { [weak self, weak draft] notification in
            MainActor.assumeIsolated {
                guard let window = notification.object as? NSWindow, window === draft?.editorWindow else { return }
                self?.clear()
            }
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching:.flagsChanged) { [weak self, weak draft] event in
            guard let self, let window = draft?.editorWindow, window.isKeyWindow,
                  event.window == nil || event.window === window else { return event }
            guard event.modifierFlags.contains(.command) else { self.clear(); return event }
            guard self.pending == nil else { return event }
            self.pending = Task { [weak self, weak window] in
                do { try await Task.sleep(nanoseconds:350_000_000) } catch { return }
                if window?.isKeyWindow == true { self?.held = true }
            }
            return event
        }
    }
    private func clear() {
        pending?.cancel(); pending = nil
        if held { held = false }
    }
    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }; resignObserver = nil
        clear()
    }
}

enum NoteColors {
    static let names = ["blue","green","orange","purple","pink","red","gray"]
    static let titles = ["蓝色","绿色","橙色","紫色","粉色","红色","灰色"]
    static func nativeColor(_ name: String?) -> NSColor {
        switch name {
        case "green": return .systemGreen
        case "orange": return .systemOrange
        case "purple": return .systemPurple
        case "pink": return .systemPink
        case "red": return .systemRed
        case "gray": return .systemGray
        default: return .systemBlue
        }
    }
    static func color(_ name: String?) -> Color {
        switch name {
        case "green": return .green
        case "orange": return .orange
        case "purple": return .purple
        case "pink": return .pink
        case "red": return .red
        case "gray": return .gray
        default: return .blue
        }
    }
}

struct NoteEditor: View {
    private enum SearchPeriod { case current, all, throughToday }
    private struct MoveRequest: Identifiable {
        let id = UUID()
        let ids: Set<UUID>
        let date: Date
    }
    private struct ExportRequest: Identifiable {
        let id = UUID()
        let document: NoteDocument
        let date: Date
        let query: NoteQuery
        let format: NoteExport.Format
    }

    let date: Date
    var initialEditingID: UUID? = nil
    var fitsWindow = false
    var initiallyExpandedTags = false
    var initiallyExpandedTools = false
    var initialScope: NoteDateScope = .day
    var initialSearch: String? = nil
    var initiallySearchAllDates = false
    var initiallyBatchMode = false
    var initialCompletion: NoteCompletionFilter = .all
    var initiallyHoveredDate = false
    var initialNotice: NoteNotice? = nil
    @EnvironmentObject var state: AppState
    @Environment(\.colorScheme) private var inheritedScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @StateObject private var draft = NoteDraft()
    @StateObject private var hints = CommandKeyHints()
    @LocalState<Bool> private var toolsExpanded = false
    @LocalState<Bool> private var tagsExpanded = false
    @State private var dateNavigationHovered = false
    @State private var lockedDateTitleWidth: CGFloat?
    @State private var dateHoverTask: Task<Void,Never>?
    @State private var searchPresented = false
    @State private var searchText = ""
    @State private var searchPeriod: SearchPeriod = .current
    @State private var dayOpenedInCalendar: String?
    @State private var completionFilter: NoteCompletionFilter = .all
    @State private var pendingCompletionIDs: Set<UUID> = []
    @State private var completionTasks: [UUID:Task<Void,Never>] = [:]
    @State private var preferredInsertionDate: Date?
    @State private var activeView = false
    @State private var deferredPresentation: Task<Void,Never>?
    @FocusState private var searchFocused: Bool
    @State private var insertionPicker = false
    @State private var insertionDate = Date()
    @State private var moveRequest: MoveRequest?
    @State private var pendingWorkdayMove: Task<Void,Never>?
    @State private var notice: NoteNotice?
    @State private var noticeDismissTask: Task<Void,Never>?
    @LocalState<NoteDateScope> private var dateScope = .day
    @LocalState<Date> private var rangeAnchor = Date()
    @LocalState<Date> private var rangeStart = Date()
    @LocalState<Date> private var rangeEnd = Date()
    @LocalState<Bool> private var rangePicker = false
    @LocalState<Set<UUID>> private var collapsibleIDs = []
    @LocalState<UUID?> private var tagID = nil
    @LocalState<Bool> private var batchMode = false
    @LocalState<Set<UUID>> private var selection = []
    @LocalState<Set<UUID>> private var collapsed = []
    @LocalState<UUID?> private var editingID = nil
    @LocalState<UUID?> private var appendedID = nil
    @LocalState<Bool> private var tagForm = false
    @LocalState<UUID?> private var renamingID = nil
    @LocalState<String> private var tagName = ""
    @LocalState<String> private var tagColor = "blue"
    @LocalState<NoteTag?> private var deletingTag = nil
    @LocalState<UUID?> private var transferID = nil
    @LocalState<Bool> private var confirmDelete = false
    @LocalState<Set<UUID>> private var pendingDelete = []
    @LocalState<Bool> private var loaded = false
    @LocalState<ExportRequest?> private var exportRequest = nil
    private var scheme: ColorScheme { state.colorScheme ?? inheritedScheme }
    private var palette: SettingsPalette { SettingsPalette(scheme) }
    private var allDates: Bool { searchPeriod != .current || dateScope != .day }
    private var dateRange: NoteDateRange { NoteDateRange(scope:dateScope,anchor:rangeAnchor,from:rangeStart,through:rangeEnd,engine:state.engine) }
    private var effectiveRange: NoteDateRange {
        switch searchPeriod {
        case .current: return dateRange
        case .all: return NoteDateRange(scope:.all,anchor:rangeAnchor,from:rangeStart,through:rangeEnd,engine:state.engine)
        case .throughToday: return NoteDateRange(through:state.currentDay,engine:state.engine)
        }
    }
    private var displayedDay: String? { allDates ? nil : dateRange.start }
    private var query: NoteQuery { NoteQuery(range:effectiveRange,tagID:tagID,text:searchText,completion:completionFilter) }
    private var visible: [NoteEntry] { query.entries(in:draft.document,preserving:editingID,preservingIDs:pendingCompletionIDs) }
    private var foldable: Set<UUID> { Set(visible.map(\.id)).intersection(collapsibleIDs) }
    private var rangeTitle: String {
        switch searchPeriod {
        case .current: return dateRange.title(scope:dateScope,anchor:rangeAnchor,engine:state.engine)
        case .all: return "全部日期"
        case .throughToday: return "截至今天"
        }
    }
    private var selectedIDs: Set<UUID> {
        guard batchMode, !selection.isEmpty else { return [] }
        return query.matchingIDs(in:draft.document,limitedTo:selection)
    }
    private var exportSelection: Set<UUID>? { batchMode && !selection.isEmpty ? selection : nil }
    private var exportEntries: [NoteEntry] {
        let selected = exportSelection
        return query.entries(in:draft.document).filter {
            (selected?.contains($0.id) ?? true) && !$0.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
        }
    }
    private var allCollapsed: Bool { !foldable.isEmpty && foldable.isSubset(of:collapsed) }

    var body: some View {
        let query = query
        let hasContentFilters = query.hasContentFilters
        let showRowTags = searchPresented && (hasContentFilters || searchPeriod != .current)
        let results = query.results(in:draft.document,preserving:editingID,preservingIDs:pendingCompletionIDs)
        let entries = results.displayed
        let compactBatch = searchPresented && batchMode && state.noteEditorSize.height <= 360
        VStack(alignment:.leading,spacing:compactBatch ? 7 : 12) {
            header.zIndex(10)
            if state.notesReadOnly {
                Text("原始数据版本未知或已损坏，已保护数据。请导出 JSON 备份。").font(.caption).foregroundStyle(.red)
            } else if draft.saveState == .failed {
                HStack(spacing:6) {
                    Image(systemName:"exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text("小记未保存，草稿已保留在此窗口")
                    Spacer(minLength:0)
                    Button("重试保存") { draft.save() }
                        .foregroundStyle(state.accent).accessibilityLabel("重试保存小记")
                }.font(.caption).fixedSize(horizontal:false,vertical:true)
            }
            if searchPresented { searchBar(resultCount:results.matchingIDs.count) }
            if batchMode { bulkBar(matchingIDs:results.matchingIDs) }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:4) {
                        if entries.isEmpty {
                            VStack(spacing:8) {
                                Image(systemName:"text.book.closed").font(.system(size:25,weight:.ultraLight))
                                Text(hasContentFilters ? "没有符合条件的小记" : "这个日期范围还没有小记").font(.system(size:13))
                                if hasContentFilters {
                                    clearContentFiltersButton
                                        .font(.system(size:11)).foregroundStyle(state.accent)
                                }
                            }.foregroundStyle(.secondary).frame(maxWidth:.infinity)
                                .padding(.vertical,searchPresented && batchMode ? 16 : 44)
                        }
                        ForEach(Array(entries.enumerated()),id:\.element.id) { index,entry in
                            if allDates && (index == 0 || entries[index - 1].date != entry.date) {
                                dayHeading(entry.date)
                                    .padding(.horizontal,8).padding(.top,index == 0 ? 2 : 14).padding(.bottom,4)
                            }
                            row(entry,matches:results.matchingIDs.contains(entry.id),showTags:showRowTags).transition(.opacity)
                        }
                    }
                    .padding(.vertical,4)
                    .id("note-list")
                }
                .frame(maxHeight:.infinity)
                .background(NoteEditingBoundary { [weak noteDraft = draft] window in noteDraft?.editorWindow = window })
                .onChange(of:query) { _ in proxy.scrollTo("note-list",anchor:.top) }
                .onChange(of:appendedID) { id in
                    if let id { DispatchQueue.main.async { withAnimation(reducedMotion ? nil : .easeOut(duration:0.15)) { proxy.scrollTo(id,anchor:.bottom) } } }
                }
            }
            footer
        }
        .buttonStyle(.plain).controlSize(.small).padding(.horizontal,18).padding(.vertical,compactBatch ? 10 : 14)
        .frame(width:fitsWindow ? nil : state.noteEditorSize.width,height:fitsWindow ? nil : min(state.noteEditorSize.height,state.availableHeight - 24))
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .foregroundStyle(palette.text).background(palette.backing)
        .overlay(alignment:.top) { NoteWindowDragHandle().frame(height:14).padding(.horizontal,70) }
        .environment(\.colorScheme,scheme).tint(state.accent).preferredColorScheme(state.colorScheme)
        .environment(\.calendar,state.engine.calendar)
        .environment(\.timeZone,state.engine.calendar.timeZone)
        .overlay(alignment:.bottom) {
            if hints.held {
                Text("⌘1–6 标题   ⌘B 粗体   ⌘I 斜体   ⌘U 下划线   ⌘E 代码\n⌘N 追加   ⌘↩ 保存并继续   ⌘S 保存   ⌘Z 撤销   ⇧⌘Z 重做")
                    .font(.system(size:11)).lineSpacing(4).padding(12)
                    .background(.regularMaterial,in:RoundedRectangle(cornerRadius:10))
                    .padding(.bottom,12).allowsHitTesting(false)
            }
        }
        .overlay(alignment:.bottomLeading) {
            if let notice {
                noticeView(notice).padding(.leading,18).padding(.trailing,70).padding(.bottom,allDates ? 66 : 20)
                    .transition(.move(edge:.bottom).combined(with:.opacity))
            }
        }
        .onAppear {
            activeView = true
            if !loaded {
                loaded = true
                draft.begin(state); editingID = initialEditingID; tagsExpanded = initiallyExpandedTags
                toolsExpanded = initiallyExpandedTools
                batchMode = initiallyBatchMode
                rangeAnchor = date; rangeStart = date; rangeEnd = date; dateScope = initialScope
                searchPresented = initialSearch != nil || initialCompletion != .all
                searchText = initialSearch ?? ""; searchPeriod = initiallySearchAllDates ? .all : .current; completionFilter = initialCompletion
                dateNavigationHovered = initiallyHoveredDate
                if let initialNotice { showNotice(initialNotice) }
            }
            state.activeNoteDraft = draft
            state.updateDisplayedNoteDay(displayedDay)
            state.onNoteAdd = { requestAddEntry() }
            state.onNoteFind = { openSearch() }
            hints.start(for:draft)
        }
        .onDisappear {
            activeView = false; deferredPresentation?.cancel(); deferredPresentation = nil
            pendingWorkdayMove?.cancel(); pendingWorkdayMove = nil
            draft.finishEditing(editingID); hints.stop(); dateHoverTask?.cancel(); noticeDismissTask?.cancel(); clearCompletionFeedback()
            if state.activeNoteDraft === draft {
                state.activeNoteDraft = nil; state.onNoteAdd = nil; state.onNoteFind = nil
                state.updateDisplayedNoteDay(nil)
            }
        }
        .onChange(of:displayedDay) { day in
            if state.activeNoteDraft === draft { state.updateDisplayedNoteDay(day) }
        }
        .onChange(of:batchMode ? results.matchingIDs : []) { ids in
            if !selection.isSubset(of:ids) { selection.formIntersection(ids) }
        }
        // Navigation actions finish editing before changing the range. Initialization must
        // preserve initialEditingID when opening a note on a different day.
        .onChange(of:dateRange) { _ in selection = []; preferredInsertionDate = nil; clearCompletionFeedback() }
        .onChange(of:state.engine.key(state.selected)) { day in
            if day != dayOpenedInCalendar { followCalendarDate() }
            dayOpenedInCalendar = nil
        }
        .onChange(of:state.notesFollowCalendarDate) { _ in followCalendarDate() }
        .onChange(of:tagID) { _ in finishEditing(); selection = []; clearCompletionFeedback() }
        .onChange(of:searchText) { _ in clearCompletionFeedback() }
        .onChange(of:searchPeriod) { _ in preferredInsertionDate = nil; clearCompletionFeedback() }
        .onChange(of:completionFilter) { _ in clearCompletionFeedback() }
        .onChange(of:draft.document.tags.map(\.id)) { ids in if let tagID, !ids.contains(tagID) { self.tagID = nil } }
        .onChange(of:draft.document.entries.map(\.id)) { _ in
            if case .deleted(let receipt) = notice, receipt.missingCount(in:draft.document) == 0 { dismissNotice() }
        }
        .onReceive(NotificationCenter.default.publisher(for:.NSUndoManagerDidUndoChange,object:draft.undo)) { _ in
            switch notice {
            case .moved, .postponed, .checkingWorkdays: dismissNotice()
            default: break
            }
        }
        .sheet(isPresented:$tagForm) { tagFormView }
        .sheet(item:$moveRequest) { request in
            NoteMoveDatePicker(count:request.ids.count,initialDate:request.date,cancel:{ moveRequest = nil },apply:{ target in
                moveRequest = nil
                moveEntries(request.ids,to:target)
            }).environmentObject(state)
        }
        .sheet(item:$deletingTag) { tag in deleteTagView(tag) }
        .sheet(item:$exportRequest) { request in
            NoteExportOptions(document:request.document,date:request.date,allDates:request.query.range.start == nil,
                              tagID:request.query.tagID,format:request.format,initialRange:request.query.range) { document,format,title in
                exportRequest = nil
                DispatchQueue.main.asyncAfter(deadline:.now()+0.2) { NoteExport.save(document,format:format,title:title,state:state) }
            }.environmentObject(state)
        }
        .confirmationDialog("删除选中的 \(pendingDelete.count) 条小记？",isPresented:$confirmDelete) {
            Button("删除小记",role:.destructive) {
                deleteEntries(pendingDelete); pendingDelete = []
            }
        }
    }
    private var footer: some View {
        HStack(spacing:8) {
            if allDates {
                Button { chooseInsertionDate() } label: {
                    HStack(spacing:4) {
                        Text("记到 " + state.engine.format(defaultInsertionDate,state.engine.calendar.isDate(defaultInsertionDate,equalTo:Date(),toGranularity:.year) ? "M月d日" : "yyyy年M月d日"))
                        Image(systemName:"chevron.down").font(.system(size:7,weight:.medium))
                    }.font(.system(size:10)).foregroundStyle(.secondary).padding(.horizontal,9).padding(.vertical,6)
                        .background(palette.backing,in:Capsule())
                }.buttonStyle(.plain).help("更改新增小记的日期")
                    .popover(isPresented:$insertionPicker,attachmentAnchor:.rect(.bounds),arrowEdge:.bottom) { insertionOptions }
            }
            Button { requestAddEntry() } label: {
                Image(systemName:"plus").font(.system(size:18,weight:.light)).frame(width:36,height:36)
                    .background { Circle().fill(palette.backing); Circle().fill(state.accent.opacity(0.09)) }
            }.buttonStyle(.plain).help("记到 " + state.engine.format(defaultInsertionDate,"yyyy年M月d日") + " · ⌘N")
                .keyboardShortcut("n",modifiers:.command).accessibilityLabel("追加一条").disabled(state.notesReadOnly)
        }
        .frame(maxWidth:.infinity,alignment:.trailing)
        .padding(.bottom,4)
    }
    private var header: some View {
        ZStack(alignment:.trailing) {
            HStack(spacing:10) {
                Text("小记").font(.system(size:17,weight:.semibold)).help(draft.saveStatus).accessibilityLabel("小记，" + draft.saveStatus)
                dateNavigation
                Spacer(minLength:0)
            }
            HStack(spacing:6) {
                Button { openSearch() } label: {
                    Image(systemName:"magnifyingglass").font(.system(size:12))
                        .foregroundStyle(searchPresented ? state.accent : Color.secondary).frame(width:20,height:28)
                }.help("搜索与筛选小记 · ⌘F").accessibilityLabel("搜索与筛选小记")
                if state.notePinned { pinButton }
                Button { setToolsExpanded(!toolsExpanded) } label: {
                    Image(systemName:"ellipsis").font(.system(size:13,weight:.medium))
                        .foregroundStyle(toolsExpanded ? state.accent : Color.secondary).frame(width:20,height:28)
                }.help("更多操作").accessibilityLabel("更多小记操作")
                    .popover(isPresented:$toolsExpanded,attachmentAnchor:.rect(.bounds),arrowEdge:.top) {
                        headerTools.padding(12).frame(width:220).background(palette.backing).environment(\.colorScheme,scheme)
                    }
                Button {
                    if let close = state.onNoteClose { close() }
                    else if draft.save() { dismiss() }
                } label: {
                    Image(systemName:"xmark").font(.system(size:10)).frame(width:28,height:28)
                }.foregroundStyle(.tertiary).help("关闭 · " + draft.saveStatus).keyboardShortcut(.cancelAction)
            }
            .padding(.leading,4).background(palette.backing)
        }
        .coordinateSpace(name:"note-header")
        .overlayPreferenceValue(NoteDateAnchor.self) { anchor in
            GeometryReader { proxy in
                let leading = (anchor?.minX ?? 44) + activeDateTitleWidth + 8
                let trailing = proxy.size.width - (state.notePinned ? 144 : 108)
                let tagWidth = min(currentTagWidth,max(0,trailing - leading))
                let center = min(max(proxy.size.width / 2,leading + tagWidth / 2),trailing - tagWidth / 2)
                let overlaps = dateNavigationHovered && leading + 80 > center - tagWidth / 2
                if tagWidth >= 24 && !overlaps {
                    currentTag.frame(width:tagWidth).position(x:center,y:proxy.size.height / 2)
                }
                if let anchor {
                    NoteNativeDateNavigation(title:navigationTitle,fullTitle:rangeTitle,titleWidth:activeDateTitleWidth,
                        expanded:dateNavigationHovered && !rangePicker && !toolsExpanded && !tagsExpanded,navigable:supportsDateNavigation && !rangePicker && !toolsExpanded && !tagsExpanded,
                        current:isCurrentPeriod,unit:periodUnit,currentTitle:currentPeriodTitle,background:NSColor(palette.backing),
                            open:openRangePicker,previous:{ shiftDate(-1) },next:{ shiftDate(1) },today:returnToCurrentPeriod,hovered:dateHover)
                        .frame(width:activeDateTitleWidth + 94,height:28)
                        .position(x:anchor.minX - 6 + (activeDateTitleWidth + 94) / 2,y:anchor.midY)
                }
            }
        }
        .frame(height:36).contentShape(Rectangle())
        .buttonStyle(NoteIconButtonStyle())
    }
    private var supportsDateNavigation: Bool { searchPeriod == .current && (dateScope == .day || dateScope == .week || dateScope == .month) }
    private var currentPeriodTitle: String { dateScope == .week ? "本周" : dateScope == .month ? "本月" : "今天" }
    private var periodUnit: String { dateScope == .week ? "周" : dateScope == .month ? "月" : "天" }
    private var isCurrentPeriod: Bool { dateRange.contains(state.engine.key(Date())) }
    private var dateTitleLimit: CGFloat {
        let contentWidth = state.noteEditorSize.width - 36
        let trailingWidth: CGFloat = state.notePinned ? 144 : 108
        return min(max(60,contentWidth / 2 - 78),max(40,contentWidth - trailingWidth - 138))
    }
    private var navigationTitle: String {
        let fullWidth = (rangeTitle as NSString).size(withAttributes:[.font:NSFont.systemFont(ofSize:11)]).width
        guard fullWidth > dateTitleLimit, dateScope == .week || dateScope == .custom else { return rangeTitle }
        return rangeTitle.replacingOccurrences(of:#"\b\d{2}(\d{2})/"#,with:"$1/",options:.regularExpression).replacingOccurrences(of:"/0",with:"/")
    }
    private var dateTitleWidth: CGFloat {
        min(ceil((navigationTitle as NSString).size(withAttributes:[.font:NSFont.systemFont(ofSize:11)]).width),dateTitleLimit)
    }
    private var activeDateTitleWidth: CGFloat { min(lockedDateTitleWidth ?? dateTitleWidth,dateTitleLimit) }
    private var dateNavigation: some View {
        Color.clear.frame(width:activeDateTitleWidth,height:28)
            .background(GeometryReader { proxy in
                Color.clear.preference(key:NoteDateAnchor.self,value:proxy.frame(in:.named("note-header")))
            })
            .accessibilityHidden(true)
            .popover(isPresented:$rangePicker,attachmentAnchor:.rect(.bounds),arrowEdge:.top) {
                NoteRangePicker(scope:dateScope,anchor:rangeAnchor,start:rangeStart,end:rangeEnd) { scope,anchor,start,end in
                    finishEditing(); searchPeriod = .current; selection = []
                    dateScope = scope; rangeAnchor = anchor; rangeStart = start; rangeEnd = end; rangePicker = false
                }.environmentObject(state)
            }
    }
    private func dateHover(_ inside: Bool) {
        dateHoverTask?.cancel()
        if inside {
            if !dateNavigationHovered { lockedDateTitleWidth = dateTitleWidth }
            setTagsExpanded(false)
            withAnimation(reducedMotion ? nil : .easeInOut(duration:0.14)) { dateNavigationHovered = supportsDateNavigation }
        } else {
            dateHoverTask = Task { @MainActor in
                do { try await Task.sleep(nanoseconds:450_000_000) } catch { return }
                withAnimation(reducedMotion ? nil : .easeInOut(duration:0.14)) { dateNavigationHovered = false; lockedDateTitleWidth = nil }
            }
        }
    }
    private func shiftDate(_ delta: Int) {
        guard let next = dateScope.shiftedAnchor(rangeAnchor,by:delta,calendar:state.engine.calendar) else { return }
        finishEditing(); selection = []; searchPeriod = .current; rangeAnchor = next
    }
    private func dayHeading(_ key: String) -> some View {
        let date = state.engine.supportedDate(from:key)
        let title = date.map {
            let sameYear = state.engine.calendar.isDate($0,equalTo:state.currentDay,toGranularity:.year)
            return state.engine.dayTitle($0,includingYear:!sameYear)
        } ?? key
        return Button {
            guard let date else { return }
            draft.save()
            if !state.engine.calendar.isDate(state.selected,inSameDayAs:date) { dayOpenedInCalendar = key }
            state.jump(to:date)
            state.onShowCalendarFromNote?()
        } label: {
            HStack(spacing:4) {
                Text(title)
                if date != nil { Image(systemName:"arrow.up.right").imageScale(.small) }
            }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
        }
        .font(.system(size:11,weight:.medium)).foregroundStyle(.secondary)
        .disabled(date == nil)
        .help(date == nil ? "月历支持 1901—2100 年" : "在月历中查看这一天")
        .accessibilityLabel(date == nil ? title : "在月历中查看" + title)
    }
    private func followCalendarDate() {
        guard loaded, activeView, state.notesFollowCalendarDate else { return }
        finishEditing(); closeTransientPopovers(); selection = []; searchPeriod = .current
        dateScope = .day; rangeAnchor = state.selected; rangeStart = state.selected; rangeEnd = state.selected
        preferredInsertionDate = nil
    }
    private func returnToCurrentPeriod() {
        guard supportsDateNavigation else { return }
        finishEditing(); selection = []; searchPeriod = .current; rangeAnchor = Date()
    }
    private var headerTools: some View {
        VStack(alignment:.leading,spacing:3) {
            toolButton(allCollapsed ? "全部展开" : "全部折叠",symbol:allCollapsed ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left") {
                if allCollapsed { collapsed.subtract(foldable) } else { collapsed.formUnion(foldable) }
            }
            toolButton(batchMode ? "退出批量操作" : "批量操作",symbol:"checklist",disabled:state.notesReadOnly) {
                clearCompletionFeedback(); batchMode.toggle(); selection = []
            }
            Menu {
                Text(exportSelection == nil ? "当前视图 · \(exportEntries.count) 条" : "选中 · \(exportEntries.count) 条")
                Button("导出 PDF…") { exportFromTools(.pdf) }.disabled(state.notesReadOnly)
                Button("导出 Markdown…") { exportFromTools(.markdown) }.disabled(state.notesReadOnly)
                Button("导出 JSON…") { exportFromTools(.json) }.disabled(state.notesReadOnly)
                Divider()
                Text(state.noteStorageDescription)
                Button("全部小记 JSON 备份…") {
                    toolsExpanded = false; draft.flush()
                    presentAfterClosingPopovers(minimumDelay:150_000_000) { state.exportNotes() }
                }
            } label: { toolLabel("导出小记",symbol:"arrow.down.to.line") }
                .menuStyle(.borderlessButton).tint(palette.text).padding(.horizontal,8).help("导出当前视图或备份全部小记")
            Divider().padding(.vertical,4)
            toolButton(state.noteSimpleDisplay ? "完整显示" : "简洁显示",symbol:"text.alignleft") { state.noteSimpleDisplay.toggle() }
            toolButton("选择日期范围",symbol:"calendar") {
                presentAfterClosingPopovers(minimumDelay:150_000_000) { rangePicker = true }
            }
            toolButton(state.notePinned ? "取消独立置顶" : "独立置顶",symbol:state.notePinned ? "pin.fill" : "pin") { state.notePinned.toggle() }
            toolButton("恢复默认大小",symbol:"arrow.counterclockwise") {
                if let reset = state.onNoteResetSize { reset() } else { state.setNoteEditorSize(AppState.defaultNoteEditorSize) }
            }
        }.font(.system(size:12)).buttonStyle(.plain)
    }
    private func toolLabel(_ title: String,symbol: String) -> some View {
        Label(title,systemImage:symbol).labelStyle(.titleAndIcon).frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,7)
    }
    private func toolButton(_ title: String,symbol: String,disabled: Bool = false,action: @escaping () -> Void) -> some View {
        Button {
            finishEditing(); toolsExpanded = false; action()
        } label: { toolLabel(title,symbol:symbol).padding(.horizontal,8).contentShape(Rectangle()) }
            .modifier(NoteIconHover()).disabled(disabled)
    }
    private func exportFromTools(_ format: NoteExport.Format) {
        let selected = exportSelection
        let scope = query
        let date = rangeAnchor
        // Committing marked text may remove the last selected row from the search results.
        finishEditing()
        let request = ExportRequest(document:scope.exportSource(in:draft.document,selectedIDs:selected),
                                    date:date,query:scope,format:format)
        presentAfterClosingPopovers(minimumDelay:150_000_000) { exportRequest = request }
    }
    private var pinButton: some View {
            Button { state.notePinned.toggle() } label: {
                Image(systemName:state.notePinned ? "pin.fill" : "pin").font(.system(size:12))
                    .foregroundStyle(state.notePinned ? state.accent : Color.secondary.opacity(0.65)).frame(width:22,height:22)
            }.help(state.notePinned ? "取消独立置顶" : "置顶小记 · 关闭日历仍保留")
                .accessibilityLabel(state.notePinned ? "取消置顶小记" : "置顶小记")
    }
    private var currentTagWidth: CGFloat {
        let tag = draft.document.tags.first { $0.id == tagID }
        return ceil(((tag?.name ?? "全部") as NSString).size(withAttributes:[.font:NSFont.systemFont(ofSize:12,weight:.medium)]).width) + 20 + (tag == nil ? 0 : 10)
    }
    private var currentTag: some View {
        let tag = draft.document.tags.first { $0.id == tagID }
        return Button { setTagsExpanded(!tagsExpanded) } label: {
            ViewThatFits(in:.horizontal) {
                HStack(spacing:5) {
                    if let tag { Circle().fill(NoteColors.color(tag.color)).frame(width:5,height:5) }
                    Text(tag?.name ?? "全部").font(.system(size:12,weight:.medium)).lineLimit(1)
                }.padding(.horizontal,8)
                Image(systemName:"tag").font(.system(size:11,weight:.medium)).frame(width:24)
            }.frame(height:26)
                .background(state.accent.opacity(tagsExpanded ? 0.09 : 0.035),in:Capsule())
        }.buttonStyle(.plain).help("当前标签 · " + (tag?.name ?? "全部"))
            .popover(isPresented:$tagsExpanded,attachmentAnchor:.rect(.bounds),arrowEdge:.top) {
                tabs.disabled(state.notesReadOnly).padding(12)
                    .frame(width:min(340,max(260,state.noteEditorSize.width - 36))).background(palette.backing).environment(\.colorScheme,scheme)
            }
            .accessibilityLabel("当前标签：" + (tag?.name ?? "全部"))
            .contextMenu {
                if let tag {
                    Button("重命名…") { openTagForm(tag) }
                    Button("删除标签…") { openTagDeletion(tag) }
                }
            }
    }
    private func setTagsExpanded(_ expanded: Bool) {
        if expanded { finishEditing(); closeTransientPopovers() }
        tagsExpanded = expanded
    }
    private func setToolsExpanded(_ expanded: Bool) {
        if expanded { finishEditing(); closeTransientPopovers() }
        toolsExpanded = expanded
    }
    private var tabs: some View {
        HStack(alignment:.top,spacing:6) {
            NoteTabStrip(tags:draft.document.tags,selected:tagID,accent:NSColor(state.accent),mode:reducedMotion ? "off" : state.preferences.motion,
                         select:{ finishEditing(); tagID = $0; setTagsExpanded(false) },move:{ source,target in draft.change { $0.moveTag(source,over:target) } },context:{ tag in
                let control = NoteTagContextMenu(tag:tag,
                    rename:{ openTagForm(tag) },
                    remove:{ openTagDeletion(tag) },
                    setColor:{ color in draft.change { doc in if let i = doc.tags.firstIndex(where:{ $0.id == tag.id }) { doc.tags[i].color = color } } })
                let coordinator = control.makeCoordinator(), menu = coordinator.menu()
                menu.items.first?.representedObject = coordinator
                return menu
            },wraps:true,maximumHeight:min(260,max(100,state.noteEditorSize.height - 100))).frame(maxWidth:.infinity)
            Button {
                openTagForm(nil)
            } label: { Image(systemName:"plus").font(.system(size:12,weight:.light)).frame(width:28,height:24) }
                .foregroundStyle(.secondary).buttonStyle(NoteIconButtonStyle()).help("新建标签").accessibilityLabel("新建标签")
        }
    }
    private func row(_ entry: NoteEntry,matches: Bool,showTags: Bool) -> some View {
        NoteRow(entry:entry,tags:draft.document.tags,undo:draft.undo,
                isEditing:editingID == entry.id,isCollapsed:collapsed.contains(entry.id),
                batchMode:batchMode,isSelected:matches && selection.contains(entry.id),canSelect:matches,allDates:false,searchText:searchText,showTags:showTags,
                edit:{ update in edit(entry.id,update:update) },
                startEditing:{
                    collapsed.remove(entry.id)
                    if editingID != entry.id { finishEditing(); editingID = entry.id }
                },endEditing:{
                    if editingID == entry.id { editingID = nil }
                    draft.finishEditing(entry.id)
                },
                toggleCollapsed:{
                    if editingID == entry.id { finishEditing() }
                    if !collapsed.insert(entry.id).inserted { collapsed.remove(entry.id) }
                },
                toggleSelected:{ if !selection.insert(entry.id).inserted { selection.remove(entry.id) } },
                delete:{ deleteEntries([entry.id]) },
                reschedule:{ destination in requestMove(destination,entryID:entry.id) },
                collapseAvailability:{ value in if value { collapsibleIDs.insert(entry.id) } else { collapsibleIDs.remove(entry.id) } },
                continueWriting:{ continueEntry(entry.id) })
            .id(entry.id)
    }
    private func bulkBar(matchingIDs: Set<UUID>) -> some View {
        let count = selection.intersection(matchingIDs).count
        return HStack(spacing:12) {
            Button(count == matchingIDs.count && count > 0 ? "取消全选" : "全选") {
                let currentIDs = query.matchingIDs(in:draft.document)
                selection = currentIDs.isSubset(of:selection) ? [] : currentIDs
            }.disabled(matchingIDs.isEmpty)
            Text("已选 \(count) 条").foregroundStyle(.secondary)
            Menu("操作") {
                Button("标记完成") { bulk { $0.isCompleted = true } }
                Button("标记未完成") { bulk { $0.isCompleted = false } }
                Menu("移到日期") {
                    Button("今天") { requestMove(.today) }
                    Button("明天") { requestMove(.tomorrow) }
                    Button("顺延一天") { requestMove(.nextDay) }
                    Button("顺延到下一工作日") { requestMove(.nextWorkday) }
                    Button("选择日期…") { requestMove(.custom) }
                }
                Menu("移至标签") {
                    Button("未归类") { bulk { $0.tagIDs = [] } }
                    ForEach(draft.document.tags) { tag in Button(tag.name) { bulk { $0.tagIDs = [tag.id] } } }
                }
                Button("删除…",role:.destructive) {
                    finishEditing()
                    let ids = selectedIDs
                    guard !ids.isEmpty else { return }
                    pendingDelete = ids
                    confirmDelete = true
                }
            }.disabled(count == 0).fixedSize()
            Spacer()
            Button("完成") { batchMode = false; selection = [] }
        }.font(.system(size:11)).padding(.vertical,4)
    }
    private var tagFormView: some View {
        VStack(alignment:.leading,spacing:16) {
            Text(renamingID == nil ? "新建标签" : "编辑标签").font(.headline)
            TextField("标签名称",text:$tagName).textFieldStyle(.roundedBorder).onSubmit { saveTag() }
            HStack(spacing:12) {
                ForEach(NoteColors.names,id:\.self) { name in
                    Button { tagColor = name } label: {
                        Circle().fill(NoteColors.color(name)).frame(width:20,height:20)
                            .overlay { if tagColor == name { Image(systemName:"checkmark").font(.system(size:10,weight:.bold)).foregroundStyle(.white) } }
                    }.buttonStyle(.plain).accessibilityLabel(NoteColors.titles[NoteColors.names.firstIndex(of:name)!])
                }
            }
            HStack {
                Spacer(); Button("取消") { tagForm = false }
                Button("完成") { saveTag() }.buttonStyle(.borderedProminent)
                    .disabled(tagName.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || draft.document.tags.contains { $0.name == tagName.trimmingCharacters(in:.whitespacesAndNewlines) && $0.id != renamingID })
            }
        }.padding(24).frame(width:310).environment(\.colorScheme,scheme)
    }
    private func deleteTagView(_ tag: NoteTag) -> some View {
        VStack(alignment:.leading,spacing:16) {
            Text("删除「\(tag.name)」？").font(.headline)
            Text("此标签下共有 \(draft.document.entries.filter { $0.tagIDs.contains(tag.id) }.count) 条小记（包含全部日期）。")
                .font(.system(size:12))
            Picker("转移到",selection:$transferID) {
                Text("不转移，保留内容").tag(nil as UUID?)
                ForEach(draft.document.tags.filter { $0.id != tag.id }) { Text($0.name).tag(Optional($0.id)) }
            }
            Text("仅有此标签的小记会进入未归类。其他标签和正文都会保留。")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer(); Button("取消") { deletingTag = nil }
                Button("删除标签",role:.destructive) {
                    draft.change { $0.removeTag(tag.id,transferringTo:transferID) }
                    deletingTag = nil
                }.buttonStyle(.borderedProminent)
            }
        }.padding(24).frame(width:340).environment(\.colorScheme,scheme)
    }
    private func openTagForm(_ tag: NoteTag?) {
        finishEditing(); tagsExpanded = false
        renamingID = tag?.id; tagName = tag?.name ?? ""; tagColor = tag?.color ?? "blue"
        presentAfterClosingPopovers(minimumDelay:150_000_000) { tagForm = true }
    }
    private func openTagDeletion(_ tag: NoteTag) {
        finishEditing(); tagsExpanded = false; transferID = nil
        presentAfterClosingPopovers(minimumDelay:150_000_000) { deletingTag = tag }
    }
    private func saveTag() {
        let name = tagName.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !name.isEmpty, !draft.document.tags.contains(where:{ $0.name == name && $0.id != renamingID }) else { return }
        draft.change { doc in
            if let id = renamingID, let i = doc.tags.firstIndex(where:{ $0.id == id }) { doc.tags[i].name = name; doc.tags[i].color = tagColor }
            else { doc.tags.append(NoteTag(name:name,color:tagColor)) }
        }; tagForm = false
    }
    private func deleteEntries(_ ids: Set<UUID>) {
        guard !state.notesReadOnly else { return }
        finishEditing(); clearCompletionFeedback()
        let receipt = NoteDeletion(document:draft.document,ids:ids)
        guard receipt.count > 0 else { return }
        draft.change { $0.entries.removeAll { ids.contains($0.id) } }
        selection.subtract(ids)
        showNotice(.deleted(receipt))
    }
    private func requestMove(_ destination: NoteMoveDestination,entryID: UUID? = nil) {
        guard !state.notesReadOnly else { return }
        if pendingWorkdayMove != nil { dismissNotice() }
        finishEditing()
        let ids = entryID.map { Set([$0]) } ?? selectedIDs
        let existing = ids.intersection(Set(draft.document.entries.map(\.id)))
        guard !existing.isEmpty else { return }
        switch destination {
        case .today: moveEntries(existing,to:Date())
        case .tomorrow:
            if let tomorrow = state.engine.calendar.date(byAdding:.day,value:1,to:Date()) { moveEntries(existing,to:tomorrow) }
        case .nextDay:
            if !postpone(existing,workday:false) { showNotice(.postponed("日期无法顺延，已保留原日期")) }
        case .nextWorkday:
            if !postpone(existing,workday:true) { loadWorkdaysAndRetry(existing,batch:entryID == nil) }
        case .custom:
            // Present the selection and its initial date together, including on the first opening.
            guard let key = draft.document.entries.first(where:{ existing.contains($0.id) })?.date else { return }
            let parts = key.split(separator:"-").compactMap { Int($0) }
            let date = key.utf8.count == 10 && parts.count == 3
                ? state.engine.calendar.date(from:DateComponents(year:parts[0],month:parts[1],day:parts[2],hour:12))
                : nil
            moveRequest = MoveRequest(ids:existing,date:date ?? state.currentDay)
        }
    }
    private func postpone(_ ids: Set<UUID>,workday: Bool) -> Bool {
        var move: (count: Int, commonDay: Date?)?
        draft.change { document in
            move = workday
                ? document.postponeToNextWorkday(ids,holidays:state.holidays,engine:state.engine)
                : document.postponeWithDestination(ids,engine:state.engine)
        }
        guard let move else { return false }
        clearCompletionFeedback()
        selection.subtract(ids)
        if let day = move.commonDay { showNotice(.moved(day,move.count)) }
        else {
            let action = workday ? "顺延到下一工作日" : "顺延一天"
            showNotice(.postponed("已将 \(move.count) 条小记" + action))
        }
        return true
    }
    private func loadWorkdaysAndRetry(_ ids: Set<UUID>,batch: Bool) {
        let original = draft.document.entries.filter { ids.contains($0.id) }
        let engine = state.engine
        var missingYears: Set<Int> = []
        let invalid = NoteNotice.postponed("日期无法顺延，已保留原日期")
        for key in Set(original.map(\.date)) {
            guard let date = engine.supportedDate(from:key) else { showNotice(invalid); return }
            switch state.holidays.calculateDate(from:date,adding:1,workDaysOnly:true,engine:engine) {
            case .date: break
            case .missingHolidayYear(let year): missingYears.insert(year)
            case .outOfRange: showNotice(invalid); return
            }
        }
        let unavailable = NoteNotice.postponed("调休数据不足，已保留原日期")
        guard !missingYears.isEmpty else { showNotice(invalid); return }
        let originalQuery = query
        showNotice(.checkingWorkdays)
        pendingWorkdayMove = Task { @MainActor [missingYears] in
            await state.ensureHolidayYears(missingYears)
            guard !Task.isCancelled else { return }
            pendingWorkdayMove = nil
            guard activeView, state.activeNoteDraft === draft,
                  draft.editorWindow?.isVisible == true else { dismissNotice(); return }
            guard !state.notesReadOnly, editingID == nil, !modalPresented, query == originalQuery,
                  !batch || selectedIDs == ids,
                  draft.document.entries.filter({ ids.contains($0.id) }) == original else {
                showNotice(.postponed("小记或筛选已变化，请重新顺延"))
                return
            }
            guard missingYears.isSubset(of:state.holidays.coveredYears) else { showNotice(unavailable); return }
            // A newly loaded holiday at year-end can make the next year necessary as well.
            if !postpone(ids,workday:true) { loadWorkdaysAndRetry(ids,batch:batch) }
        }
    }
    private func moveEntries(_ ids: Set<UUID>,to target: Date) {
        guard !state.notesReadOnly else { return }
        finishEditing(); clearCompletionFeedback()
        var count = 0
        draft.change { count = $0.reschedule(ids,to:target,engine:state.engine) }
        selection.subtract(ids)
        showNotice(.moved(target,count))
    }
    private func showMovedDate(_ target: Date) {
        finishEditing(); searchFocused = false; searchPeriod = .current
        searchText = ""; completionFilter = .all; selection = []
        dateScope = .day; rangeAnchor = target
        dismissNotice()
    }
    private func showNotice(_ value: NoteNotice) {
        pendingWorkdayMove?.cancel(); pendingWorkdayMove = nil
        noticeDismissTask?.cancel()
        withAnimation(reducedMotion ? nil : .easeOut(duration:0.18)) { notice = value }
        if case .checkingWorkdays = value { return }
        noticeDismissTask = Task { @MainActor in
            do { try await Task.sleep(nanoseconds:8_000_000_000) } catch { return }
            dismissNotice()
        }
    }
    private func dismissNotice() {
        pendingWorkdayMove?.cancel(); pendingWorkdayMove = nil
        noticeDismissTask?.cancel(); noticeDismissTask = nil
        withAnimation(reducedMotion ? nil : .easeOut(duration:0.18)) { notice = nil }
    }
    private func noticeView(_ value: NoteNotice) -> some View {
        HStack(spacing:10) {
            switch value {
            case .deleted(let receipt):
                Text("已删除 \(receipt.count) 条小记").lineLimit(1)
                Button("撤销") {
                    finishEditing()
                    draft.change { receipt.restore(into:&$0) }
                    dismissNotice()
                }.foregroundStyle(state.accent).help("恢复刚才删除的小记")
            case .moved(let target,let count):
                let title = state.engine.format(target,state.engine.calendar.isDate(target,equalTo:Date(),toGranularity:.year) ? "M月d日" : "yyyy年M月d日")
                Text(count > 0 ? "已将 \(count) 条移至" + title : "小记已在" + title).lineLimit(1)
                Button("查看") { showMovedDate(target) }.foregroundStyle(state.accent)
            case .checkingWorkdays:
                Text("正在检查调休数据…")
            case .postponed(let message):
                Text(message).lineLimit(2)
            }
            if case .checkingWorkdays = value {
                Button("取消") { dismissNotice() }.foregroundStyle(state.accent)
            } else {
                Button { dismissNotice() } label: { Image(systemName:"xmark").font(.system(size:9)).foregroundStyle(.secondary) }
                    .accessibilityLabel("收起提示")
            }
        }.font(.system(size:11)).buttonStyle(.plain).padding(.horizontal,12).padding(.vertical,10)
            .background(.regularMaterial,in:Capsule())
            .overlay { Capsule().stroke(.primary.opacity(0.06),lineWidth:0.5) }
            .shadow(color:.black.opacity(0.06),radius:6,y:2)
    }
    private func searchBar(resultCount: Int) -> some View {
        VStack(alignment:.leading,spacing:7) {
            HStack(spacing:8) {
                Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索小记内容",text:Binding(get:{ searchText },set:{ value in finishEditing(); selection = []; searchText = value }))
                    .textFieldStyle(.plain).focused($searchFocused).accessibilityLabel("搜索小记内容")
                    .onExitCommand { closeSearch() }
                if !searchText.isEmpty || completionFilter != .all || searchPeriod != .current {
                    Text("\(resultCount) 条").font(.system(size:10)).foregroundStyle(.secondary).fixedSize()
                }
                if !searchText.isEmpty {
                    Button { finishEditing(); searchText = ""; selection = []; searchFocused = true } label: {
                        Image(systemName:"xmark.circle.fill").foregroundStyle(.tertiary)
                    }.help("清除关键词").accessibilityLabel("清除搜索关键词")
                }
                Menu {
                    Button("截至今天未完成") {
                        finishEditing(); selection = []
                        searchPeriod = .throughToday
                        completionFilter = .incomplete
                    }
                    Divider()
                    Picker("日期范围",selection:Binding(get:{ searchPeriod },set:{ value in
                        finishEditing(); selection = []; searchPeriod = value
                    })) {
                        Text("当前日期范围").tag(SearchPeriod.current)
                        Text("全部日期").tag(SearchPeriod.all)
                        Text("截至今天").tag(SearchPeriod.throughToday)
                    }
                    Divider()
                    Picker("完成状态",selection:Binding(get:{ completionFilter },set:{ value in
                        finishEditing(); selection = []; completionFilter = value
                    })) {
                        ForEach(NoteCompletionFilter.allCases,id:\.self) { Text($0.title).tag($0) }
                    }
                    Divider()
                    clearContentFiltersButton
                } label: {
                    Image(systemName:"line.3.horizontal.decrease.circle").font(.system(size:15))
                        .foregroundStyle(searchPeriod != .current || completionFilter != .all ? state.accent : Color.secondary)
                        .frame(width:22,height:22)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help("筛选日期范围与完成状态").accessibilityLabel("搜索筛选条件")
                Button { closeSearch() } label: { Image(systemName:"xmark").font(.system(size:10)).frame(width:20,height:22) }
                    .help("收起搜索并清除筛选").accessibilityLabel("收起搜索并清除筛选")
            }
            if searchPeriod != .current || completionFilter != .all {
                HStack(spacing:6) {
                    if searchPeriod != .current {
                        searchChip(rangeTitle) { finishEditing(); searchPeriod = .current; selection = [] }
                    }
                    if completionFilter != .all {
                        searchChip(completionFilter.title) { finishEditing(); completionFilter = .all; selection = [] }
                    }
                }
            }
        }.font(.system(size:12)).padding(.horizontal,10).padding(.vertical,8)
            .background(.primary.opacity(0.025),in:RoundedRectangle(cornerRadius:10))
            .overlay { RoundedRectangle(cornerRadius:10).stroke(.primary.opacity(0.05),lineWidth:0.5) }
    }
    private func searchChip(_ title: String,clear: @escaping () -> Void) -> some View {
        Button(action:clear) {
            HStack(spacing:5) {
                Text(title)
                Image(systemName:"xmark").font(.system(size:7,weight:.medium))
            }.font(.system(size:10)).foregroundStyle(.secondary).padding(.horizontal,7).padding(.vertical,4)
                .background(.primary.opacity(0.045),in:Capsule())
        }.buttonStyle(.plain).help("清除“" + title + "”筛选").accessibilityLabel("清除“" + title + "”筛选")
    }
    private var modalPresented: Bool { tagForm || moveRequest != nil || exportRequest != nil || deletingTag != nil || confirmDelete }
    private func closeTransientPopovers() {
        deferredPresentation?.cancel(); deferredPresentation = nil
        toolsExpanded = false; tagsExpanded = false; rangePicker = false; insertionPicker = false
        dateHoverTask?.cancel(); dateNavigationHovered = false; lockedDateTitleWidth = nil
    }
    private func presentAfterClosingPopovers(minimumDelay: UInt64 = 0,_ action: @escaping () -> Void) {
        let hadPopover = toolsExpanded || tagsExpanded || rangePicker || insertionPicker
        closeTransientPopovers()
        let delay = max(minimumDelay,hadPopover ? 150_000_000 : 0)
        if delay == 0 { action(); return }
        deferredPresentation = Task { @MainActor in
            do { try await Task.sleep(nanoseconds:delay) } catch { return }
            guard activeView, !modalPresented else { return }
            deferredPresentation = nil; action()
        }
    }
    private func openSearch() {
        guard !modalPresented else { return }
        finishEditing()
        presentAfterClosingPopovers {
            searchPresented = true
            DispatchQueue.main.async { if activeView && searchPresented { searchFocused = true } }
        }
    }
    private func openRangePicker() {
        guard !modalPresented else { return }
        finishEditing()
        presentAfterClosingPopovers { rangePicker = true }
    }
    private func closeSearch() {
        deferredPresentation?.cancel(); deferredPresentation = nil
        finishEditing(); searchFocused = false; searchPresented = false
        searchText = ""; searchPeriod = .current; completionFilter = .all; selection = []
    }
    private var clearContentFiltersButton: some View {
        Button("清除关键词和状态筛选") {
            finishEditing(); searchText = ""; completionFilter = .all; selection = []
        }.disabled(searchText.isEmpty && completionFilter == .all)
    }
    private var insertionOptions: some View {
        VStack(alignment:.leading,spacing:14) {
            Text("新增小记").font(.system(size:13,weight:.semibold))
            DatePicker("记到",selection:$insertionDate,in:effectiveRange.dateBounds(engine:state.engine) ?? Date.distantPast...Date.distantFuture,displayedComponents:.date)
                .environment(\.timeZone,state.engine.calendar.timeZone)
            if let tag = draft.document.tags.first(where:{ $0.id == tagID }) {
                Text("标签：" + tag.name).font(.system(size:11)).foregroundStyle(.secondary)
            }
            if query.hasContentFilters {
                Text("保留当前筛选，结束编辑后隐藏不匹配的小记。")
                    .font(.system(size:11)).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
            HStack {
                Spacer()
                Button("取消") { insertionPicker = false }
                Button("开始记录") {
                    let chosen = insertionDate
                    preferredInsertionDate = chosen
                    addEntry(on:chosen)
                }.buttonStyle(.borderedProminent)
            }
        }.padding(16).frame(width:270).environment(\.colorScheme,scheme)
    }
    private var defaultInsertionDate: Date {
        if let preferredInsertionDate, effectiveRange.contains(state.engine.key(preferredInsertionDate)) { return preferredInsertionDate }
        return effectiveRange.insertionDate(anchor:rangeAnchor,engine:state.engine)
    }
    private func chooseInsertionDate() {
        guard !state.notesReadOnly else { return }
        let target = defaultInsertionDate
        finishEditing()
        presentAfterClosingPopovers { insertionDate = target; insertionPicker = true }
    }
    private func requestAddEntry() {
        guard !state.notesReadOnly else { return }
        addEntry(on:defaultInsertionDate)
    }
    private func addEntry(on targetDate: Date) {
        let tags = tagID.flatMap { id in draft.document.tags.contains(where:{ $0.id == id }) ? [id] : nil } ?? []
        appendEntry(NoteEntry(date:state.engine.key(targetDate),tagIDs:tags))
    }
    private func appendEntry(_ entry: NoteEntry) {
        guard !state.notesReadOnly, !modalPresented, effectiveRange.contains(entry.date) else { return }
        finishEditing()
        presentAfterClosingPopovers {
            guard effectiveRange.contains(entry.date), !state.notesReadOnly else { return }
            clearCompletionFeedback()
            searchFocused = false; selection = []
            draft.change { $0.entries.append(entry) }; editingID = entry.id; appendedID = entry.id
        }
    }
    private func continueEntry(_ id: UUID) {
        guard let next = draft.document.continuation(after:id) else { return }
        guard draft.flush() else {
            (draft.editorWindow?.firstResponder as? GrowingNoteTextView)?.resetContinuation()
            return
        }
        let parts = next.date.split(separator:"-").compactMap { Int($0) }
        if parts.count == 3 { preferredInsertionDate = state.engine.date(parts[0],parts[1],parts[2]) }
        appendEntry(next)
    }
    private func edit(_ id: UUID,update: (inout NoteEntry) -> Void) {
        guard !state.notesReadOnly, let original = draft.document.entries.first(where:{ $0.id == id }) else { return }
        var next = original; update(&next)
        guard next != original else { return }
        next.updatedAt = Date()
        let changedCompletion = next.isCompleted != original.isCompleted
        if changedCompletion { prepareCompletionFeedback(for:next) }
        withAnimation(changedCompletion && !reducedMotion ? .easeOut(duration:0.16) : nil) {
            draft.change { document in
                if let index = document.entries.firstIndex(where:{ $0.id == id }) { document.entries[index] = next }
            }
        }
        if changedCompletion { scheduleCompletionFeedback(for:next) }
    }
    private func bulk(_ update: (inout NoteEntry) -> Void) {
        guard !state.notesReadOnly else { return }
        draft.commitEditorText()
        let ids = selectedIDs
        guard !ids.isEmpty else { return }
        var changed: [NoteEntry] = []
        draft.change { doc in
            for i in doc.entries.indices where ids.contains(doc.entries[i].id) {
                let completed = doc.entries[i].isCompleted
                update(&doc.entries[i]); doc.entries[i].updatedAt = Date()
                if completed != doc.entries[i].isCompleted { prepareCompletionFeedback(for:doc.entries[i]); changed.append(doc.entries[i]) }
            }
        }
        for entry in changed { scheduleCompletionFeedback(for:entry) }
    }
    private func prepareCompletionFeedback(for entry: NoteEntry) {
        completionTasks.removeValue(forKey:entry.id)?.cancel()
        if !completionFilter.matches(entry) { pendingCompletionIDs.insert(entry.id) }
        else { pendingCompletionIDs.remove(entry.id) }
    }
    private func scheduleCompletionFeedback(for entry: NoteEntry) {
        guard pendingCompletionIDs.contains(entry.id) else { return }
        completionTasks[entry.id] = Task { @MainActor in
            do { try await Task.sleep(nanoseconds:400_000_000) } catch { return }
            withAnimation(reducedMotion ? nil : .easeOut(duration:0.16)) { _ = pendingCompletionIDs.remove(entry.id) }
            completionTasks.removeValue(forKey:entry.id)
        }
    }
    private func clearCompletionFeedback() {
        for task in completionTasks.values { task.cancel() }
        completionTasks = [:]; pendingCompletionIDs = []
    }
    private func finishEditing() {
        draft.commitEditorText()
        if let window = draft.editorWindow, window.firstResponder is GrowingNoteTextView { window.makeFirstResponder(nil) }
        let id = editingID; editingID = nil; draft.finishEditing(id)
    }
}
