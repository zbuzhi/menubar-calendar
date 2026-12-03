import AppKit
import SwiftUI
import CalendarCore

@MainActor func checkTypedDateJump(state: AppState, open: () -> Bool) {
    let originalDate = state.selected
    defer { state.jump(to:originalDate) }
    precondition(waitForInterface { InteractionChecks.lookup("前往") == nil })
    precondition(open())

    var input: NSTextView?
    precondition(waitForInterface {
        input = NSApp.windows.filter(\.isVisible).compactMap { $0.firstResponder as? NSTextView }.first {
            $0.isFieldEditor && $0.string == state.engine.key(originalDate)
        }
        return input != nil
    },"Opening the date jump must focus the ISO date field")
    let editor = input!
    let returnKey = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,
                                      windowNumber:editor.window!.windowNumber,context:nil,characters:"\r",
                                      charactersIgnoringModifiers:"\r",isARepeat:false,keyCode:36)!
    editor.selectAll(nil)
    editor.insertText("2027-02-29",replacementRange:editor.selectedRange())
    NSApp.sendEvent(returnKey)
    precondition(waitForInterface {
        InteractionChecks.elements().contains {
            $0.label.hasPrefix("请输入 1901") ||
                (InteractionChecks.attribute("accessibilityValue",of:$0.element) as? String)?.hasPrefix("请输入 1901") == true
        }
    },"Invalid input must explain the accepted dates in the open popover")
    precondition(state.selected == originalDate)
    InteractionChecks.capture("calendar-date-jump-input",in:editor.window!)
    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }
    pasteboard.setString(" 2028-02-29 ",forType:.string)
    editor.selectAll(nil)
    precondition(editor.readSelection(from:pasteboard,type:.string))
    NSApp.sendEvent(returnKey)
    precondition(waitForInterface {
        state.engine.key(state.selected) == "2028-02-29" && InteractionChecks.lookup("前往") == nil
    },"Return must navigate to the pasted leap day and close the popover")
    print("PASS: typed invalid date keeps the calendar in place; pasting a leap day and pressing Return jumps to it")
}

private struct ReducedMonthPagingProbe: View {
    @ObservedObject var state: AppState
    var body: some View {
        CalendarMonthPager(month:state.month,calendar:state.engine.calendar,reduced:true,navigate:{ [displayedMonth = state.month] step in
            guard state.engine.calendar.isDate(state.month,equalTo:displayedMonth,toGranularity:.month) else { return }
            state.shift(step)
        }) {
            CalendarMonthGrid(month:$0)
        }.environmentObject(state).frame(width:420,height:800,alignment:.top)
    }
}

@MainActor func checkMonthPaging() throws {
    func precondition(_ condition: @autoclosure () -> Bool, _ message: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) {
        if !condition() { fatalError("Month paging check failed: \(message())",file:(file),line:line) }
    }
    let suite = "org.calendar.month-paging." + UUID().uuidString
    let defaults = UserDefaults(suiteName:suite)!
    defer { defaults.removePersistentDomain(forName:suite) }
    let state = AppState(defaults:defaults)
    state.preferences.material = "solid"
    state.preferences.clock = false
    state.select(state.engine.date(2026,2,12))
    let selected = state.selected
    let panel = NSPanel(contentRect:NSRect(x:40,y:40,width:420,height:800),styleMask:[.borderless],backing:.buffered,defer:false)
    panel.isReleasedWhenClosed = false
    panel.hidesOnDeactivate = false
    let host = NSHostingView(rootView:CalendarView(heightOverride:800).environmentObject(state))
    panel.contentView = host; panel.orderFrontRegardless()
    defer { panel.orderOut(nil); panel.contentView = nil }
    func settle(_ delay: Double = 0.08) {
        RunLoop.main.run(until:Date().addingTimeInterval(delay)); host.layoutSubtreeIfNeeded()
    }
    func descendants<T: NSView>(_ view: NSView,_ type: T.Type) -> [T] {
        (view as? T).map { [$0] } ?? view.subviews.flatMap { descendants($0,type) }
    }
    func area() -> CalendarTrackpadSwipe.Area { descendants(host,CalendarTrackpadSwipe.Area.self).first! }
    func expectMonth(_ year: Int, _ month: Int, file: StaticString = #filePath, line: UInt = #line) {
        precondition(state.engine.calendar.component(.year,from:state.month) == year,file:file,line:line)
        precondition(state.engine.calendar.component(.month,from:state.month) == month,
                     "Expected \(year)-\(month), got \(state.engine.key(state.month)); panelVisible=\(panel.isVisible)",file:file,line:line)
        precondition(state.selected == selected)
    }
    func waitForMonth(_ expected: Date) {
        precondition(waitForInterface {
            host.layoutSubtreeIfNeeded()
            return state.engine.calendar.isDate(state.month,equalTo:expected,toGranularity:.month) && area().configuration?.enabled == true
        },"Month transition must finish; expected \(state.engine.key(expected)), got \(state.engine.key(state.month))")
    }
    func image(_ name: String, view: NSView? = nil) throws -> NSBitmapImageRep {
        let source = view ?? host
        let bitmap = source.bitmapImageRepForCachingDisplay(in:source.bounds)!
        source.cacheDisplay(in:source.bounds,to:bitmap)
        if let path = ProcessInfo.processInfo.environment["CALENDAR_NOTE_TEST_OUTPUT"] {
            let directory = URL(fileURLWithPath:path,isDirectory:true)
            try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
            try bitmap.representation(using:.png,properties:[:])!.write(to:directory.appendingPathComponent(name + ".png"))
        }
        return bitmap
    }
    func swipe(_ distance: CGFloat, cancelled: Bool = false) {
        let step = cancelled ? 0 : MonthSwipe.step(for:distance)
        let target = state.engine.calendar.date(byAdding:.month,value:step,to:state.month)!
        let expected = (1901...2100).contains(state.engine.calendar.component(.year,from:target)) ? target : state.month
        let tracker = area()
        tracker.receive(x:0,y:0,phase:.began)
        precondition(tracker.receive(x:distance,y:1,phase:.changed))
        precondition(tracker.receive(x:0,y:0,phase:cancelled ? .cancelled : .ended))
        waitForMonth(expected)
    }
    settle()
    let initialHeight = area().frame.height
    let before = try image("month-before")
    let tracker = area()
    precondition(!tracker.receive(x:0,y:0,phase:.began,inside:false))
    precondition(!tracker.receive(x:-140,y:0,phase:.changed))
    precondition(!tracker.receive(x:0,y:0,phase:.ended))
    precondition(!tracker.receive(x:0,y:0,phase:.began))
    precondition(tracker.receive(x:-120,y:2,phase:.changed,inside:false))
    settle()
    let dragging = try image("month-drag-left")
    var changed = 0
    for y in stride(from:0,to:before.pixelsHigh,by:3) { for x in stride(from:0,to:before.pixelsWide,by:3) {
        let a = before.colorAt(x:x,y:y)!.usingColorSpace(.deviceRGB)!
        let b = dragging.colorAt(x:x,y:y)!.usingColorSpace(.deviceRGB)!
        if abs(a.redComponent-b.redComponent) + abs(a.greenComponent-b.greenComponent) + abs(a.blueComponent-b.blueComponent) > 0.2 { changed += 1 }
    } }
    precondition(changed > 100, "The rendered month must move during the gesture")
    expectMonth(2026,2)
    precondition(tracker.receive(x:0,y:0,phase:.ended,inside:false))
    // Momentum both during and after settling must never advance another month.
    for _ in 0..<10 { precondition(tracker.receive(x:-90,y:0,phase:.changed,momentum:true,inside:false)) }
    waitForMonth(state.engine.date(2026,3,1)); expectMonth(2026,3)
    precondition(tracker.receive(x:-90,y:0,phase:.changed,momentum:true))
    precondition(area().frame.height > initialHeight, "Six-week months must keep their last row")
    _ = try image("month-next")
    swipe(120); expectMonth(2026,2)
    precondition(abs(area().frame.height - initialHeight) < 1)
    swipe(-24); expectMonth(2026,2)
    swipe(-120,cancelled:true); expectMonth(2026,2)
    precondition(!area().receive(x:2,y:20,phase:.began))
    precondition(!area().receive(x:-160,y:4,phase:.changed))
    precondition(!area().receive(x:0,y:0,phase:.ended))
    expectMonth(2026,2)
    state.month = state.engine.date(2026,12,31); settle()
    swipe(-100); expectMonth(2027,1)
    swipe(100); expectMonth(2026,12)
    state.month = state.engine.date(1901,1,1); settle()
    precondition(state.shiftedPage(-1) == nil)
    swipe(140); expectMonth(1901,1)
    swipe(-140); expectMonth(1901,2)
    state.month = state.engine.date(2100,12,1); settle()
    precondition(state.shiftedPage(1) == nil)
    swipe(-140); expectMonth(2100,12)
    swipe(140); expectMonth(2100,11)
    // A disappearing grid must not commit a delayed page change after switching to annual view.
    area().receive(x:-100,y:0,phase:.began)
    area().receive(x:0,y:0,phase:.ended)
    state.annual = true; settle(0.32); expectMonth(2100,11)
    precondition(descendants(host,CalendarTrackpadSwipe.Area.self).isEmpty)
    state.month = state.engine.date(2026,2,1); state.annual = false
    settle()
    area().receive(x:-100,y:0,phase:.began)
    area().receive(x:0,y:0,phase:.ended)
    panel.orderOut(nil); state.calendarSession = UUID()
    settle(0.32); expectMonth(2026,2)
    panel.orderFrontRegardless()
    let reducedHost = NSHostingView(rootView:ReducedMonthPagingProbe(state:state))
    panel.contentView = reducedHost; settle()
    reducedHost.layoutSubtreeIfNeeded()
    let reducedTracker = descendants(reducedHost,CalendarTrackpadSwipe.Area.self).first!
    let reducedBefore = try image("month-reduced-before",view:reducedHost)
    expectMonth(2026,2)
    reducedTracker.receive(x:-120,y:0,phase:.began); settle()
    expectMonth(2026,2)
    let reducedDuring = try image("month-reduced-during",view:reducedHost)
    precondition(reducedBefore.representation(using:.png,properties:[:]) == reducedDuring.representation(using:.png,properties:[:]),
                 "Reduce Motion must keep the grid still during the gesture")
    reducedTracker.receive(x:0,y:0,phase:.ended); expectMonth(2026,3)
    state.select(state.engine.date(2028,1,31))
    state.shift(1)
    precondition(state.engine.key(state.month) == "2028-02-01")
    precondition(state.engine.key(state.selected) == "2028-01-31")
    state.annual = true
    state.shift(1)
    precondition(state.engine.key(state.month) == "2029-02-01")
    state.annual = false
    state.updateCurrentDay(state.engine.date(2026,12,31))
    state.select(state.currentDay)
    state.shift(-1)
    state.updateCurrentDay(state.engine.date(2027,1,1,hour:0))
    precondition(state.engine.key(state.selected) == "2027-01-01")
    precondition(state.engine.key(state.month) == "2026-11-01")
    state.select(state.currentDay)
    state.updateCurrentDay(state.engine.date(2027,2,1,hour:0))
    precondition(state.engine.key(state.month) == "2027-02-01")
    let compactHost = NSHostingView(rootView:CalendarView(heightOverride:360).environmentObject(state))
    panel.contentView = compactHost
    panel.setContentSize(NSSize(width:420,height:360))
    precondition(waitForInterface { !descendants(compactHost,NSScrollView.self).isEmpty })
    let scroll = descendants(compactHost,NSScrollView.self).first!
    func comparisonVisible() -> Bool {
        guard let document = scroll.documentView else { return false }
        let visible = scroll.documentVisibleRect
        return visible.minY > 120 && document.bounds.maxY - visible.maxY <= 16
    }
    state.showComparison(from:state.engine.date(2026,11,11))
    precondition(waitForInterface { comparisonVisible() },"Opening comparison must reveal its results in a short viewport")
    scroll.contentView.scroll(to:.zero)
    scroll.reflectScrolledClipView(scroll.contentView)
    precondition(scroll.contentView.bounds.origin.y < 1)
    state.showComparison(from:state.engine.date(2026,11,12))
    precondition(waitForInterface {
        comparisonVisible() && state.engine.key(state.selected) == "2026-11-12"
    },"Comparing another day must reveal the existing comparison panel again")
    _ = try image("date-comparison-short",view:compactHost)
    let jumpDate = state.engine.date(2026,11,15)
    state.jump(to:jumpDate)
    precondition(waitForInterface {
        state.selected == jumpDate && state.comparison && scroll.documentVisibleRect.minY < 1
    },"Jumping within the month must reveal the grid and keep comparison open")
    _ = try image("date-jump-short",view:compactHost)
    state.showComparison(from:jumpDate)
    precondition(waitForInterface { comparisonVisible() })
    state.shift(1,revealGrid:true)
    precondition(waitForInterface {
        state.engine.calendar.isDate(state.month,equalTo:state.engine.date(2026,12,1),toGranularity:.month) &&
            state.selected == jumpDate && scroll.documentVisibleRect.minY < 1
    },"Paging with the header or arrow keys must show the new grid and retain the selected date")
    state.showComparison()
    precondition(waitForInterface { comparisonVisible() })
    state.today()
    precondition(waitForInterface {
        state.engine.calendar.isDate(state.selected,inSameDayAs:Date()) && scroll.documentVisibleRect.minY < 1
    },"Today must return from comparison to the grid")
    state.annual = true
    precondition(waitForInterface { descendants(compactHost,CalendarTrackpadSwipe.Area.self).isEmpty })
    state.today()
    precondition(waitForInterface {
        !state.annual && !descendants(compactHost,CalendarTrackpadSwipe.Area.self).isEmpty && scroll.documentVisibleRect.minY < 1
    },"Today must restore the month grid from the annual view")
    state.annual = true
    precondition(waitForInterface { descendants(compactHost,CalendarTrackpadSwipe.Area.self).isEmpty })
    let annualScroll = descendants(compactHost,NSScrollView.self).first!
    precondition(waitForInterface {
        (annualScroll.documentView?.bounds.height ?? 0) > annualScroll.contentView.bounds.height + 150
    })
    annualScroll.contentView.scroll(to:NSPoint(x:0,y:140))
    annualScroll.reflectScrolledClipView(annualScroll.contentView)
    precondition(annualScroll.documentVisibleRect.minY > 100)
    let nextYear = state.selectedYear + 1
    state.shift(1,revealGrid:true)
    precondition(waitForInterface {
        state.selectedYear == nextYear && descendants(compactHost,NSScrollView.self).first!.documentVisibleRect.minY < 1
    },"Changing years must show the first row of the new annual grid (year \(state.selectedYear), offset \(annualScroll.documentVisibleRect.minY))")
    _ = try image("annual-after-paging-short",view:compactHost)
    print("PASS: rendered trackpad paging, single-step momentum, short/cancelled swipe rebound, vertical scrolling, variable week rows, year rollover, range boundaries and dismissal")
    print("PASS: Reduce Motion keeps the rendered grid still and switches months immediately on release")
    print("PASS: opening and retargeting date comparison reveals it in a short calendar viewport")
    print("PASS: date jump and Today return to the grid from comparison and annual views")
    print("PASS: header and keyboard paging reveal the new month or year without changing selection")
}
