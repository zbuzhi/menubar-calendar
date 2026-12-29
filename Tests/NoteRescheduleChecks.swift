import AppKit
import SwiftUI
import CalendarCore

@MainActor func checkNoteReschedule(customDate: Bool = false) {
    let suite = "org.calendar.note-reschedule." + UUID().uuidString
    let defaults = UserDefaults(suiteName:suite)!
    defer { defaults.removePersistentDomain(forName:suite) }
    let state = AppState(defaults:defaults)
    let date = state.engine.date(2026,12,31)
    let tag = NoteTag(name:"行程")
    let first = NoteEntry(date:"2026-12-31",text:"出行清单",tagIDs:[tag.id],dueMinutes:480,now:date)
    let second = NoteEntry(date:"2028-02-28",text:"预订房间",tagIDs:[tag.id],isCompleted:true,now:date)
    let other = NoteEntry(date:"2026-12-31",text:"未归类",now:date)
    let document = NoteDocument(tags:[tag],entries:[first,second,other])
    precondition(state.saveNotes(document))
    let panel = CalendarPanel(contentRect:NSRect(x:40,y:40,width:470,height:570),
                              styleMask:customDate ? [.titled,.resizable,.fullSizeContentView,.nonactivatingPanel] : [.borderless],
                              backing:.buffered,defer:false)
    panel.isReleasedWhenClosed = false
    panel.hidesOnDeactivate = false
    let host = NoteHostingView(rootView:NoteEditor(date:date,fitsWindow:true,initialSearch:"出行",initiallySearchAllDates:true,
        initiallyBatchMode:true,initialCompletion:.incomplete).environmentObject(state).environment(\.accessibilityEnabled,true))
    panel.contentView = host
    panel.makeKeyAndOrderFront(nil)
    defer { panel.orderOut(nil); panel.contentView = nil }
    func descendants<T: NSView>(_ view: NSView,_ type: T.Type) -> [T] {
        (view as? T).map { [$0] } ?? view.subviews.flatMap { descendants($0,type) }
    }
    func rows() -> [NoteRowSettings.Area] { descendants(host,NoteRowSettings.Area.self) }
    func hasNotice(_ text: String) -> Bool {
        InteractionChecks.elements().contains { $0.label == text || InteractionChecks.attribute("accessibilityValue",of:$0.element) as? String == text }
    }
    func viewMovedDay(_ target: Date,count: Int) {
        let title = NoteDateRange(scope:.day,anchor:target,from:target,through:target,engine:state.engine)
            .title(scope:.day,anchor:target,engine:state.engine)
        precondition(waitForInterface { hasNotice("已将 \(count) 条移至" + title) },"Expected destination \(title) in feedback")
        if ProcessInfo.processInfo.environment["CALENDAR_NOTE_TEST_OUTPUT"] != nil {
            // AX exposes the action before the notice finishes sliding into the window.
            RunLoop.main.run(until:Date().addingTimeInterval(0.35))
            InteractionChecks.capture("note-postponed-\(count)",in:panel)
        }
        precondition(InteractionChecks.press(InteractionChecks.button("查看")))
        precondition(waitForInterface { state.displayedNoteDay == state.engine.key(target) && rows().count == count })
        precondition(InteractionChecks.lookup("当前标签：行程") != nil)
    }
    func postponeFirstRow() {
        let menu = rows()[0].makeMenu()!.item(withTitle:"移到日期")!.submenu!
        let index = menu.indexOfItem(withTitle:"顺延一天")
        precondition(index >= 0)
        menu.performActionForItem(at:index)
    }
    func selectMenuItem(_ path: [String],from label: String,beforeAction: () -> Void = {}) {
        var trigger: NSObject?
        precondition(waitForInterface {
            trigger = InteractionChecks.elements().first { item in
                guard InteractionChecks.attribute("accessibilityRole",of:item.element) as? String == "AXMenuButton" else { return false }
                let title = InteractionChecks.attribute("accessibilityTitle",of:item.element)
                let identifier = InteractionChecks.attribute("accessibilityIdentifier",of:item.element) as? String
                return item.label == label || title as? String == label || (title as? NSAttributedString)?.string == label || identifier == label
            }?.element
            return trigger != nil
        },"Missing menu control \(label): \(InteractionChecks.elements().map(\.label))")

        @MainActor final class Tracking {
            var rootMenu: NSMenu?
            var choice: (menu: NSMenu,index: Int)?
            var titles: [String] = []
        }
        let tracking = Tracking()
        let observer = NotificationCenter.default.addObserver(forName:NSMenu.didBeginTrackingNotification,
            object:nil,queue:.main) { notification in
            MainActor.assumeIsolated { tracking.rootMenu = notification.object as? NSMenu }
            RunLoop.main.perform(inModes:[.eventTracking,.default]) {
                MainActor.assumeIsolated {
                    guard let rootMenu = tracking.rootMenu else { return }
                    rootMenu.update()
                    var menu = rootMenu
                    tracking.titles = menu.items.map(\.title)
                    for title in path.dropLast() {
                        guard let submenu = menu.item(withTitle:title)?.submenu else { break }
                        submenu.update()
                        menu = submenu
                        tracking.titles += menu.items.map(\.title)
                    }
                    let index = menu.indexOfItem(withTitle:path.last!)
                    if index >= 0 { tracking.choice = (menu,index) }
                    rootMenu.cancelTrackingWithoutAnimation()
                }
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        let bounds = (trigger! as AnyObject).accessibilityFrame!()
        let point = panel.convertPoint(fromScreen:NSPoint(x:bounds.midX,y:bounds.midY))
        for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
            let event = NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                windowNumber:panel.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:type == .leftMouseDown ? 1 : 0)!
            NSApp.postEvent(event,atStart:false)
        }
        precondition(waitForInterface { tracking.choice != nil },"Missing \(path) in tracked menu \(label) at \(point): \(tracking.titles)")
        let choice = tracking.choice!
        beforeAction()
        choice.menu.performActionForItem(at:choice.index)
    }

    if customDate {
        checkMoveSearch(in:panel,state:state,defaults:defaults,document:document,rows:rows,choose:{ path,trigger in
            selectMenuItem(path,from:trigger)
        })
        return
    }

    precondition(InteractionChecks.press(InteractionChecks.button("当前标签：全部")))
    precondition(InteractionChecks.press(InteractionChecks.button("行程")))
    precondition(waitForInterface { rows().count == 1 })
    selectMenuItem(["清除关键词和状态筛选"],from:"line.3.horizontal.decrease.circle")
    precondition(waitForInterface { rows().count == 2 && InteractionChecks.lookup("当前标签：行程") != nil })
    precondition(state.displayedNoteDay == nil)
    precondition(InteractionChecks.elements().contains {
        InteractionChecks.attribute("accessibilityRole",of:$0.element) as? String == "AXTextField" &&
        InteractionChecks.attribute("accessibilityValue",of:$0.element) as? String == ""
    })
    print("PASS: clearing active content filters retains the tag, all-date scope and the open search field")

    precondition(InteractionChecks.press(InteractionChecks.button("全选")))
    _ = InteractionChecks.button("取消全选")
    selectMenuItem(["移到日期","顺延一天"],from:"操作")
    let draft = state.activeNoteDraft!
    precondition(waitForInterface { draft.document.entries.map(\.date) == ["2027-01-01","2028-02-29","2026-12-31"] })
    precondition(waitForInterface { hasNotice("已将 2 条小记顺延一天") && InteractionChecks.lookup("查看") == nil })
    draft.save()
    precondition(AppState(defaults:defaults).noteDocument.entries.map(\.date) == draft.document.entries.map(\.date))
    draft.undo.undo()
    precondition(draft.document == document,"One undo must restore both original dates and all metadata")
    precondition(waitForInterface { !hasNotice("已将 2 条小记顺延一天") })
    draft.undo.redo()
    precondition(draft.document.entries[1].date == "2028-02-29")
    precondition(waitForInterface { rows().count == 2 })
    postponeFirstRow()
    precondition(waitForInterface {
        let dates = draft.document.entries.map(\.date)
        return dates == ["2027-01-02","2028-02-29","2026-12-31"] || dates == ["2027-01-01","2028-03-01","2026-12-31"]
    })
    print("PASS: bulk postpone moves each note one civil day, persists, undoes together, redoes and remains available on a single row")
    let singleDay = draft.document.entries[0].date == "2027-01-02" ? state.engine.date(2027,1,2) : state.engine.date(2028,3,1)
    viewMovedDay(singleDay,count:1)
    print("PASS: single-row postpone names the destination and opens it with the active tag")

    let companion = NoteEntry(date:state.engine.key(singleDay),text:"同行安排",tagIDs:[tag.id],now:date)
    draft.change { $0.entries.append(companion) }
    precondition(waitForInterface { rows().count == 2 })
    precondition(InteractionChecks.press(InteractionChecks.button("全选")))
    _ = InteractionChecks.button("取消全选")
    selectMenuItem(["移到日期","顺延一天"],from:"操作")
    let target = state.engine.addingDays(1,to:singleDay)
    precondition(waitForInterface { rows().isEmpty && state.displayedNoteDay == state.engine.key(singleDay) })
    viewMovedDay(target,count:2)
    draft.save()
    precondition(AppState(defaults:defaults).noteDocument.entries(date:state.engine.key(target)).count == 2)
    print("PASS: same-day bulk postpone leaves the old day empty and opens both persisted items on their shared date")

    postponeFirstRow()
    _ = InteractionChecks.button("查看")
    draft.undo.undo()
    precondition(waitForInterface { rows().count == 2 && InteractionChecks.lookup("查看") == nil })
    print("PASS: undo restores the row and dismisses the shortcut to its former destination")

    let resultDay = state.engine.key(target)
    let renamed = NoteEntry(date:resultDay,text:"项目一",tagIDs:[tag.id])
    let remaining = NoteEntry(date:resultDay,text:"项目二",tagIDs:[tag.id])
    let untouched = NoteEntry(date:resultDay,text:"其他记录",tagIDs:[tag.id])
    for action in ["标记完成","删除…"] {
        state.activeNoteDraft?.save()
        panel.contentView = nil
        InteractionChecks.precondition(state.saveNotes(NoteDocument(tags:[tag],entries:[renamed,remaining,untouched])))
        let batchHost = NoteHostingView(rootView:NoteEditor(date:target,fitsWindow:true,initialSearch:"项目",
            initiallyBatchMode:true,initialCompletion:.incomplete)
            .environmentObject(state).environment(\.accessibilityEnabled,true))
        batchHost.sizingOptions = []
        panel.contentView = batchHost
        panel.makeKeyAndOrderFront(nil)
        InteractionChecks.precondition(InteractionChecks.press(InteractionChecks.button("全选")))
        _ = InteractionChecks.button("取消全选")
        var editor: GrowingNoteTextView?
        selectMenuItem([action],from:"操作") {
            // Begin composition immediately before dispatching the saved menu action.
            let row = descendants(batchHost,NoteRowSettings.Area.self).first
            InteractionChecks.precondition(row?.configuration != nil,"The first matching note must be mounted")
            row?.configuration?.edit()
            InteractionChecks.precondition(waitForInterface {
                editor = panel.firstResponder as? GrowingNoteTextView
                return editor?.string == renamed.text
            },"The selected note must be ready for composition")
            editor?.setSelectedRange(NSRange(location:0,length:renamed.text.utf16.count))
            editor?.setMarkedText("已经改名",selectedRange:NSRange(location:4,length:0),replacementRange:NSRange(location:NSNotFound,length:0))
            InteractionChecks.precondition(editor?.hasMarkedText() == true && editor?.string == "已经改名")
        }
        let activeDraft = state.activeNoteDraft!
        InteractionChecks.precondition(editor?.hasMarkedText() == false && activeDraft.document.entries.first?.text == "已经改名",
                                       "The batch action must commit marked text before resolving the selection")
        if action == "删除…" {
            let confirm = InteractionChecks.button("删除小记")
            if let button = confirm as? NSButton { button.performClick(nil) }
            else { _ = InteractionChecks.press(confirm) }
            InteractionChecks.precondition(waitForInterface { activeDraft.document.entries.map(\.id) == [renamed.id,untouched.id] },
                                           "Deleting must keep the renamed note and the unselected note")
        } else {
            InteractionChecks.precondition(activeDraft.document.entries.filter(\.isCompleted).map(\.id) == [remaining.id])
        }
        activeDraft.save()
        let persisted = try! NoteDocument.decode(activeDraft.document.cleaned().encoded())
        InteractionChecks.precondition(AppState(defaults:defaults).noteDocument == persisted)
        print("PASS: \(action) commits Chinese input and changes only the selected note that still matches")
    }

    state.activeNoteDraft?.save()
    panel.contentView = nil
    let today = state.engine.date(2026,10,9)
    state.updateCurrentDay(today)
    let pending = NoteDocument(tags:[tag],entries:[
        NoteEntry(date:"2026-09-30",text:"行程一",tagIDs:[tag.id],dueMinutes:630),
        NoteEntry(date:"2026-10-09",text:"行程二",tagIDs:[tag.id]),
        NoteEntry(date:"2026-10-10",text:"行程未来",tagIDs:[tag.id]),
        NoteEntry(date:"2026-10-09",text:"行程已结束",tagIDs:[tag.id],isCompleted:true),
        NoteEntry(date:"2026-10-09",text:"行程未分类"),
        NoteEntry(date:"2026-10-09",text:"其他",tagIDs:[tag.id])
    ])
    InteractionChecks.precondition(state.saveNotes(pending))
    let workHost = NoteHostingView(rootView:NoteEditor(date:today,fitsWindow:true,initialSearch:"行程",
        initiallyBatchMode:true).environmentObject(state).environment(\.accessibilityEnabled,true))
    workHost.sizingOptions = []
    panel.contentView = workHost
    panel.makeKeyAndOrderFront(nil)
    InteractionChecks.precondition(InteractionChecks.press(InteractionChecks.button("当前标签：全部")))
    InteractionChecks.precondition(InteractionChecks.press(InteractionChecks.button("行程")))
    selectMenuItem(["截至今天未完成"],from:"line.3.horizontal.decrease.circle")
    func workRows() -> [NoteRowSettings.Area] { descendants(workHost,NoteRowSettings.Area.self) }
    InteractionChecks.precondition(waitForInterface {
        workRows().count == 2 && InteractionChecks.lookup("当前标签：行程") != nil
    },"The through-today filter must retain the tag and search keyword")
    InteractionChecks.capture("note-through-today",in:panel)
    InteractionChecks.precondition(InteractionChecks.press(InteractionChecks.button("全选")))
    _ = InteractionChecks.button("取消全选")
    selectMenuItem(["移到日期","顺延到下一工作日"],from:"操作")
    let workDraft = state.activeNoteDraft!
    InteractionChecks.precondition(waitForInterface {
        workDraft.document.entries.prefix(2).map(\.date) == ["2026-10-08","2026-10-10"] && workRows().count == 1
    },"Skip the National Day break and keep the Saturday workday")
    InteractionChecks.precondition(workDraft.document.entries.dropFirst(2) == pending.entries.dropFirst(2))
    workDraft.save()
    let restored = AppState(defaults:defaults).noteDocument
    InteractionChecks.precondition(restored.entries.map(\.date) == workDraft.document.entries.map(\.date) && restored.entries.first?.dueMinutes == 630)
    workDraft.undo.undo()
    InteractionChecks.precondition(waitForInterface { workDraft.document == pending && workRows().count == 2 })
    let menu = workRows()[0].makeMenu()!.item(withTitle:"移到日期")!.submenu!
    let index = menu.indexOfItem(withTitle:"顺延到下一工作日")
    InteractionChecks.precondition(index >= 0)
    menu.performActionForItem(at:index)
    InteractionChecks.precondition(waitForInterface {
        let dates = workDraft.document.entries.prefix(2).map(\.date)
        return dates == ["2026-10-08","2026-10-09"] || dates == ["2026-09-30","2026-10-10"]
    },"The single-row menu must move exactly one day group")
    print("PASS: through-today search keeps tag and keyword, individual and bulk workday actions persist and undo")
}

@MainActor private func checkMoveSearch(in panel: NSPanel,state: AppState,defaults: UserDefaults,document: NoteDocument,
                                         rows: () -> [NoteRowSettings.Area],choose: ([String],String) -> Void) {
    typealias UI = InteractionChecks
    let engine = state.engine
    state.updateCurrentDay(engine.date(2026,12,28))
    let calendarDate = state.selected, month = state.month
    UI.precondition(waitForInterface { rows().count == 1 && state.activeNoteDraft != nil })
    let draft = state.activeNoteDraft!
    func click(_ title: String) {
        UI.precondition(UI.press(UI.button(title)),"Press \(title)")
    }
    func datePicker(in view: NSView) -> NSDatePicker? {
        (view as? NSDatePicker) ?? view.subviews.lazy.compactMap { datePicker(in:$0) }.first
    }
    func expectDraft(_ day: String) {
        let ready = waitForInterface {
            guard UI.lookup("选用日期") == nil, let content = panel.attachedSheet?.contentView,
                  let control = datePicker(in:content) else { return false }
            return engine.key(control.dateValue) == day
        }
        if !ready {
            for window in NSApp.windows where window.isVisible {
                print("Move diagnostic",window === panel,window === panel.attachedSheet,window.frame,
                      window.contentView.flatMap { datePicker(in:$0) }.map { engine.key($0.dateValue) } ?? "no date")
                UI.capture("move-diagnostic-\(window.windowNumber)",in:window)
            }
        }
        UI.precondition(ready,"Expected the sheet's date to be \(day), attached=\(panel.attachedSheet != nil), search=\(UI.lookup("选用日期") != nil)")
        UI.precondition(draft.document == document && AppState(defaults:defaults).noteDocument == document,
                        "The sheet's date must stay a draft until the final move")
    }
    func single() {
        let menu = rows()[0].makeMenu()!.item(withTitle:"移到日期")!.submenu!
        let index = menu.indexOfItem(withTitle:"选择日期…")
        UI.precondition(index >= 0)
        menu.performActionForItem(at:index)
        expectDraft("2026-12-31")
    }
    @discardableResult func query(_ text: String,from initial: String = "2026-12-31") -> NSTextView {
        click("查找日期")
        let field = UI.searchField(initial)
        UI.pasteSearch(text,into:field)
        return field
    }
    func verifyMove(_ key: String,count: Int) {
        let original = document.entries
        UI.precondition(waitForInterface {
            panel.attachedSheet == nil && draft.document.entries.prefix(count).allSatisfy { $0.date == key }
        },"Confirming must move the requested entries to \(key)")
        UI.precondition(draft.document.tags == document.tags && draft.document.entries.count == original.count)
        for (index,entry) in draft.document.entries.enumerated() {
            var expected = original[index]
            if index < count { expected.date = key; expected.updatedAt = entry.updatedAt }
            UI.precondition(entry == expected,"Moving may only change the selected entries' date and timestamp")
        }
        UI.precondition(state.selected == calendarDate && state.month == month)
        UI.precondition(draft.save())
        let stored = try! NoteDocument.decode(draft.document.cleaned().encoded())
        UI.precondition(AppState(defaults:defaults).noteDocument == stored)
        draft.undo.undo()
        UI.precondition(waitForInterface { draft.document == document && rows().count == count })
        UI.precondition(draft.save() && AppState(defaults:defaults).noteDocument == document)
    }

    single()
    let bad = query("2025年中伏第20天")
    UI.sendSearchKey(bad)
    UI.precondition(waitForInterface { UI.displays("2025 年中伏共 10 天") && draft.document == document })
    UI.pasteSearch("2025年三伏天最后一天",into:bad)
    UI.precondition(waitForInterface { UI.displays("三伏第30天 · 末伏第10天") && UI.displays("2025-08-18") && draft.document == document })
    UI.pasteSearch("下周五",into:bad)
    UI.precondition(waitForInterface { UI.displays("选用日期 2027年1月8日 星期五") })
    UI.sendSearchKey(bad,escape:true)
    expectDraft("2026-12-31")
    print("PASS: invalid season input does not move a note, Escape closes only the lookup and preserves the native date")

    query("三九第4天")
    UI.precondition(waitForInterface { UI.displays("2027-01-12 星期二") })
    click("跳转历法，农历")
    let year = UI.searchField("2026")
    UI.sendSearchKey(year)
    expectDraft("2027-01-12")
    UI.capture("move-refilled",in:panel.attachedSheet!)
    let edit = query("春节",from:"2027-01-12")
    UI.precondition(waitForInterface { UI.displays("2027-02-06") })
    UI.sendSearchKey(edit,escape:true)
    expectDraft("2027-01-12")
    click("取消")
    UI.precondition(waitForInterface { panel.attachedSheet == nil && draft.document == document })
    print("PASS: lunar Return updates only the sheet, a second lookup starts at the draft and cancelling the move leaves storage intact")

    single()
    let makeup = query("2026-10-10")
    UI.precondition(waitForInterface { UI.displays("选用日期 2026年10月10日 星期六") })
    UI.sendSearchKey(makeup)
    expectDraft("2026-10-10")
    click("移动")
    verifyMove("2026-10-10",count:1)
    print("PASS: a single note moves to the Saturday makeup day only on confirmation, persists and is restored by undo")

    click("当前标签：全部")
    click("行程")
    choose(["清除关键词和状态筛选"],"line.3.horizontal.decrease.circle")
    UI.precondition(waitForInterface { rows().count == 2 })
    click("全选")
    _ = UI.button("取消全选")
    choose(["移到日期","选择日期…"],"操作")
    expectDraft("2026-12-31")
    let dates = query("2022年腊八节")
    UI.precondition(waitForInterface { UI.lookup("选用日期，腊八节，2022-12-30") != nil })
    UI.capture("move-two-dates",in:dates.window!)
    click("选用日期，腊八节，2022-12-30")
    expectDraft("2022-12-30")
    click("移动")
    verifyMove("2022-12-30",count:2)
    print("PASS: batch selection chooses the second of two festival dates, preserving tags, completion, due time, other entries and one-step undo")

    let row = rows()[0]
    let menu = row.makeMenu()!.item(withTitle:"移到日期")!.submenu!
    let index = menu.indexOfItem(withTitle:"选择日期…")
    UI.precondition(index >= 0)
    row.configuration?.edit()
    UI.precondition(waitForInterface { panel.firstResponder is GrowingNoteTextView })
    let editor = panel.firstResponder as! GrowingNoteTextView
    let before = editor.string
    editor.setSelectedRange(NSRange(location:before.utf16.count,length:0))
    editor.setMarkedText("，改签",selectedRange:NSRange(location:3,length:0),replacementRange:NSRange(location:NSNotFound,length:0))
    UI.precondition(editor.hasMarkedText())
    menu.performActionForItem(at:index)
    UI.precondition(waitForInterface {
        panel.attachedSheet != nil && UI.lookup("查找日期") != nil && !editor.hasMarkedText()
    })
    let current = draft.document.entries.first { $0.text == before + "，改签" }!
    let pending = query("2026年初伏最后一天",from:current.date)
    UI.sendSearchKey(pending)
    UI.precondition(waitForInterface { UI.lookup("选用日期") == nil && panel.attachedSheet != nil })
    click("取消")
    UI.precondition(waitForInterface { panel.attachedSheet == nil })
    UI.precondition(draft.save())
    let readBack = AppState(defaults:defaults).noteDocument
    UI.precondition(readBack.entries.map(\.date) == document.entries.map(\.date) &&
                    readBack.entries.contains { $0.text == before + "，改签" })
    print("PASS: opening the move sheet commits marked Chinese text and cancelling keeps the edit on its original day")

    // The note picker historically accepts dates outside the calendar's searchable years.
    let legacy = engine.date(1899,12,31)
    var applied: Date?
    let picker = NoteMoveDatePicker(count:1,initialDate:legacy,cancel:{},apply:{ applied = $0 })
        .environmentObject(state).environment(\.accessibilityEnabled,true)
        .environment(\.locale,Locale(identifier:"ja_JP@calendar=japanese"))
        .environment(\.timeZone,TimeZone(secondsFromGMT:-28800)!)
    let host = NSHostingView(rootView:picker.background(.background))
    let legacyPanel = CalendarPanel(contentRect:NSRect(x:60,y:60,width:310,height:210),
                                    styleMask:[.titled,.nonactivatingPanel],backing:.buffered,defer:false)
    legacyPanel.contentView = host
    legacyPanel.makeKeyAndOrderFront(nil)
    defer { legacyPanel.orderOut(nil); legacyPanel.contentView = nil }
    UI.precondition(waitForInterface { legacyPanel.isKeyWindow && datePicker(in:host).map { engine.key($0.dateValue) == "1899-12-31" } == true },
                    "The native picker should keep 1899. key=\(legacyPanel.isKeyWindow), day=\(String(describing:datePicker(in:host)?.dateValue))")
    click("查找日期")
    let old = UI.searchField("1899-12-31")
    UI.precondition(waitForInterface { UI.displays("查找支持 1901—2100 年") })
    UI.sendSearchKey(old)
    UI.precondition(waitForInterface { UI.displays("请输入 1901—2100 年内的有效日期") && applied == nil },
                    "Out-of-range Return should show guidance without submission")
    let legacyField = UI.searchField("1899-12-31")
    UI.sendSearchKey(legacyField,escape:true)
    let closed = waitForInterface { UI.lookup("选用日期") == nil }
    if !closed, let window = legacyField.window { UI.capture("legacy-after-escape",in:window) }
    UI.precondition(closed,"Esc should close the lookup. key=\(legacyField.window?.isKeyWindow == true), active=\(NSApp.isActive), text=\(legacyField.string)")
    let control = datePicker(in:host)!
    UI.precondition(engine.key(control.dateValue) == "1899-12-31")
    UI.capture("move-old-date",in:legacyPanel)
    control.dateValue = engine.date(1900,1,2)
    UI.precondition(control.sendAction(control.action,to:control.target))
    click("移动")
    UI.precondition(waitForInterface { applied.map(engine.key) == "1900-01-02" })
    print("PASS: an out-of-range note is never silently clamped, and the native date can still be edited under another locale and timezone")
}
