import AppKit
import SwiftUI
import CalendarCore

@MainActor func checkNoteReschedule() {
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
    let panel = CalendarPanel(contentRect:NSRect(x:40,y:40,width:470,height:570),styleMask:[.borderless],backing:.buffered,defer:false)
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
    func selectMenuItem(_ path: [String],from label: String) {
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
        choice.menu.performActionForItem(at:choice.index)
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
}
