import AppKit
import SwiftUI
import PDFKit
import CalendarCore

/// Wait for observable UI state while servicing both AppKit events and SwiftUI/main-actor work.
@MainActor func waitForInterface(timeout: TimeInterval = 2, _ condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    repeat {
        // Process queued key-window changes before sampling focus or dispatching another shortcut.
        for _ in 0..<32 {
            guard let event = NSApp.nextEvent(matching:.any,until:.distantPast,inMode:.default,dequeue:true) else { break }
            NSApp.sendEvent(event)
        }
        RunLoop.main.run(until:min(deadline,Date().addingTimeInterval(0.02)))
        if condition() { return true }
    } while Date() < deadline
    return false
}

@MainActor final class NoteProbeMode: ObservableObject {
    @Published var editing = false
    @Published var collapsed = false
}
struct NoteRowProbe: View {
    @ObservedObject var mode: NoteProbeMode
    let entry: NoteEntry
    var body: some View {
        NoteRow(entry:entry,tags:[],undo:UndoManager(),isEditing:mode.editing,isCollapsed:mode.collapsed,batchMode:false,isSelected:false,allDates:false,
                edit:{ _ in },startEditing:{ mode.collapsed = false; mode.editing = true },endEditing:{},
                toggleCollapsed:{ mode.collapsed.toggle() },toggleSelected:{},delete:{},reschedule:{ _ in })
            .frame(width:360).fixedSize(horizontal:false,vertical:true)
    }
}

/// Uses an isolated .app domain; never sends mouse/keyboard events to other apps.
@main struct InteractionChecks {
    // Keep the failing source location visible in optimized, stripped test builds.
    static func precondition(_ condition: @autoclosure () -> Bool, _ message: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) {
        if !condition() { fatalError("Interface check failed: \(message())",file:(file),line:line) }
    }
    @MainActor static func main() throws {
        setbuf(stdout,nil)
        var options = Array(CommandLine.arguments.dropFirst())
        var resultFile: URL?
        if let option = options.firstIndex(of:"--result-file") {
            guard options.indices.contains(option + 1) else { exit(2) }
            resultFile = URL(fileURLWithPath:options[option + 1])
            options.removeSubrange(option...option + 1)
        }
        var passed = false
        defer { if passed, let resultFile { try? Data("passed".utf8).write(to:resultFile,options:.atomic) } }
        if options == ["--verify-autosave"] {
            let stored = AppState().noteDocument.entries.first?.text ?? ""
            precondition(stored.contains("保留的小记，追加"))
            print("PASS: autosaved text is readable in a separate process")
            passed = true
            return
        }
        // The Python launcher checks this same list before opening a window, then runs each
        // requested group in its own process. Only an empty selection runs the main suite.
        let focused: [String:@MainActor () throws -> Void] = [
            "--verify-accessibility":checkCalendarAccessibility,
            "--verify-calendar-colors":checkCalendarColors,
            "--verify-calendar-export":checkCalendarExport,
            "--verify-calendar-return":checkCalendarFromNoteGroup,
            "--verify-convenience":checkConvenience,
            "--verify-daily":{
                try checkCachedHolidayYears()
                try checkNoteRecoveryStorage()
                checkCalendarCopies()
                checkMakeupCountdown()
                try checkWorkdayCoverage()
                checkNoteReschedule()
            },
            "--verify-date-shortcuts":checkCalendarShortcuts,
            "--verify-display":{
                checkDisplayRegressions()
                try checkNoteCalendarFollowing()
                checkNoteSearchScroll()
                try checkNoteExport()
            },
            "--verify-formats":{
                checkStatusFormats(AppDelegate())
                checkClockCopy()
            },
            "--verify-holiday-endpoints":checkHolidayEndpoints,
            "--verify-holiday-input":checkHolidaySearch,
            "--verify-holiday-plan":checkMakeupCountdown,
            "--verify-holiday-settings":checkHolidaySettings,
            "--verify-long-queries":checkLongDateQueries,
            "--verify-month-paging":checkMonthPaging,
            "--verify-moon":checkMoonOverview,
            "--verify-note-handoff":checkNoteWindowHandoff,
            "--verify-note-move":{ checkNoteReschedule(customDate:true) },
            "--verify-note-tags":checkWrappedTagReorder,
            "--verify-overviews":checkOverviews,
            "--verify-season-days":checkSeasonDayInput,
            "--verify-season-endpoints":checkSeasonEndpoints,
            "--verify-season-menu":checkSeasonMenu,
            "--verify-season-span":checkSeasonSpan,
            "--verify-solar-terms":checkTermBoundaries,
            "--verify-workday-coverage":{
                try checkWorkdayCoverage()
                try checkCachedHolidayYears()
            },
            "--verify-workday-search":checkWorkdaySearch
        ]
        if options == ["--list"] {
            print(focused.keys.sorted().joined(separator:"\n"))
            return
        }
        guard options.isEmpty || (options.count == 1 && focused[options[0]] != nil) else {
            print("Expected a single interface group. Use check-interface.py --list for all options.")
            exit(2)
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        if let option = options.first, let check = focused[option] {
            print("Running \(option)")
            try check()
            passed = true
            return
        }
        checkCalendarAccessibility()
        checkCalendarColors()
        checkSeasonMenu()
        checkSeasonDayInput()
        checkHolidaySearch()
        checkWorkdaySearch()
        checkLongDateQueries()
        // Keep checks outside a main-queue callback so nested AppKit loops can run autosave tasks.
        try runChecks(app)
        try checkMonthPaging()
        checkWrappedTagReorder()
        checkDisplayRegressions()
        try checkNoteCalendarFollowing()
        checkNoteSearchScroll()
        checkNoteDisclosure()
        try checkRefraction()
        passed = true
    }
    @MainActor static func checkOverviews() throws {
        checkMoonOverview()
        checkSeasonSpan()
        checkSeasonEndpoints()
        try checkTermBoundaries()
        checkHolidayEndpoints()
    }
    @MainActor static func checkConvenience() throws {
        checkNoteCommandHints()
        checkCalendarFromNoteGroup()
        checkCalendarShortcuts()
        checkMakeupCountdown()
        checkHolidaySettings()
        checkCalendarCopies()
        try checkWorkdayCoverage()
        try checkCalendarExport()
        try checkCachedHolidayYears()
        try checkNoteRecoveryStorage()
        try checkNoteCopies()
        checkNoteReschedule(customDate:true)
        checkNoteReschedule()
    }
    @MainActor static func launchForChecks(_ delegate: AppDelegate) {
        delegate.applicationDidFinishLaunching(Notification(name:NSApplication.didFinishLaunchingNotification))
        // Outside-click cases supply explicit coordinates. Live clicks in other apps must not dismiss the fixture.
        if let monitor = delegate.globalClickMonitor {
            NSEvent.removeMonitor(monitor)
            delegate.globalClickMonitor = nil
        }
    }
    // SwiftUI's accessibility nodes respond to AppKit selectors but don't declare NSAccessibilityProtocol.
    @MainActor static func attribute(_ selector: String,of object: NSObject) -> Any? {
        let action = NSSelectorFromString(selector)
        return object.responds(to:action) ? object.perform(action)?.takeUnretainedValue() : nil
    }
    @MainActor static func press(_ object: NSObject) -> Bool { (object as AnyObject).accessibilityPerformPress?() == true }
    @MainActor static func elements() -> [(label: String, element: NSObject)] {
        var visited: Set<ObjectIdentifier> = []
        func walk(_ object: Any) -> [(String,NSObject)] {
            guard let element = object as? NSObject,
                  visited.insert(ObjectIdentifier(element)).inserted else { return [] }
            let label = attribute("accessibilityLabel",of:element) as? String
                ?? attribute("accessibilityTitle",of:element) as? String ?? ""
            let children = attribute("accessibilityChildren",of:element) as? [Any] ?? []
            return [(label,element)] + children.flatMap(walk)
        }
        return NSApp.windows.filter(\.isVisible).compactMap(\.contentView).flatMap(walk)
    }
    @MainActor static func lookup(_ label: String) -> NSObject? {
        elements().first {
            $0.label.hasPrefix(label) && attribute("accessibilityRole",of:$0.element) as? String == NSAccessibility.Role.button.rawValue
        }?.element
    }
    @MainActor static func button(_ label: String) -> NSObject {
        var result: NSObject?
        precondition(waitForInterface { result = lookup(label); return result != nil },
                     "Missing accessibility button \(label); labels: \(elements().map(\.label).filter { !$0.isEmpty }.prefix(18))")
        return result!
    }

    @MainActor static func capture(_ name: String, in window: NSWindow, backing: NSColor? = nil) {
        guard let output = ProcessInfo.processInfo.environment["CALENDAR_NOTE_TEST_OUTPUT"],
              let view = window.contentView else { return }
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { return }
        view.cacheDisplay(in:view.bounds,to:bitmap)
        // Native popovers draw their glass outside the captured content view.
        if let backing, let context = NSGraphicsContext(bitmapImageRep:bitmap)?.cgContext {
            context.setBlendMode(.destinationOver)
            context.setFillColor(backing.cgColor)
            context.fill(CGRect(x:0,y:0,width:bitmap.pixelsWide,height:bitmap.pixelsHigh))
        }
        let directory = URL(fileURLWithPath:output,isDirectory:true)
        try? FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        try? bitmap.representation(using:.png,properties:[:])?.write(to:directory.appendingPathComponent(name + ".png"))
    }

    @MainActor static func checkCalendarColors() {
        let suite = "org.calendar.colors." + UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        let state = AppState(defaults:defaults)
        let e = state.engine
        state.updateCurrentDay(e.date(2027,1,8))
        state.jump(to:e.date(2027,1,30))
        let panel = CalendarPanel(contentRect:NSRect(x:40,y:40,width:390,height:470),
                                  styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        defer { panel.orderOut(nil); panel.contentView = nil }
        func display(_ dark: Bool) {
            let host = NSHostingView(rootView:VStack(spacing:12) {
                CalendarMonthGrid(month:state.month,hoverEnabled:false)
                CalendarDateDetails()
            }.padding(16).frame(maxWidth:.infinity,maxHeight:.infinity).background(.background)
                .environmentObject(state).environment(\.colorScheme,dark ? .dark : .light)
                .environment(\.accessibilityEnabled,true).transaction { $0.disablesAnimations = true })
            host.sizingOptions = []
            panel.contentView = host
            panel.makeKeyAndOrderFront(nil)
        }
        // Render the actual control's bounds. Text antialiasing means only some
        // pixels are close to the nominal sRGB foreground, especially at 9 pt.
        func inkDistance(_ control: AnyObject,_ ink: CalendarCore.RGBColor) -> Double {
            let host = panel.contentView!
            host.layoutSubtreeIfNeeded()
            let rect = host.convert(panel.convertFromScreen(control.accessibilityFrame!()),from:nil).intersection(host.bounds)
            guard rect.width > 1,rect.height > 1,let bitmap = host.bitmapImageRepForCachingDisplay(in:rect) else { return 1 }
            host.cacheDisplay(in:rect,to:bitmap)
            // colorAt can tag the raw P3 components as calibrated RGB. Match
            // the target to the bitmap's actual profile before comparing them.
            let color = NSColor(srgbRed:ink.red,green:ink.green,blue:ink.blue,alpha:1)
            guard let target = color.usingColorSpace(bitmap.colorSpace) else { return 1 }
            var nearest = 1.0
            for y in 0..<bitmap.pixelsHigh {
                for x in 0..<bitmap.pixelsWide {
                    guard let p = bitmap.colorAt(x:x,y:y), p.alphaComponent > 0.9 else { continue }
                    nearest = min(nearest,max(abs(p.redComponent-target.redComponent),abs(p.greenComponent-target.greenComponent),abs(p.blueComponent-target.blueComponent)))
                    if nearest < 0.02 { return nearest }
                }
            }
            return nearest
        }
        func expect(_ label: String,_ ink: CalendarCore.RGBColor,line: UInt = #line) {
            let gap = inkDistance(button(label),ink)
            precondition(gap < 0.13,"Expected palette ink in \(label), gap \(gap) for \(ink)",line:line)
        }
        for dark in [true,false] {
            state.preferences.theme = "system"
            state.preferences.accent = "blue"
            display(dark)
            _ = button("五九第4天")
            capture(dark ? "calendar-ink-dark" : "calendar-ink-light",in:panel)
            for name in ThemeColors.names {
                state.preferences.accent = name
                RunLoop.main.run(until:Date().addingTimeInterval(0.04))
                let ink = ThemeColors.ink(name,dark:dark)
                expect("2027年1月27日",ink)
                expect("五九第4天",ink)
                expect("2027年1月30日",ThemeColors.selection(name))
            }
            state.preferences.theme = dark ? "dark" : "light"
            state.preferences.seasonal = true
            state.jump(to:e.date(2026,12,31))
            display(dark)
            _ = button("二九第1天")
            let winter = ThemeColors.ink("blue",dark:dark)
            expect("2026年12月22日",winter)
            expect("2027年1月1日",winter)
            expect("2027年1月1日",ThemeColors.ink("rose",dark:dark))
            capture(dark ? "adjacent-ink-dark" : "adjacent-ink-light",in:panel)
            state.preferences.seasonal = false
            state.jump(to:e.date(2027,1,30))
        }
        print("PASS: twelve accents in both window appearances reach the month and date details, preserving the selected background")
        print("PASS: winter-solstice labels, the adjacent New Year and rest markers retain the seasonal palette")

        state.preferences.clock = false
        state.preferences.accent = "blue"
        for dark in [false,true] {
            state.preferences.theme = dark ? "dark" : "light"
            state.annual = true
            let host = NSHostingView(rootView:CalendarView(embedded:true,heightOverride:650).background(.background)
                .environmentObject(state).environment(\.colorScheme,dark ? .dark : .light)
                .environment(\.accessibilityEnabled,true))
            host.sizingOptions = []
            panel.contentView = host
            panel.setContentSize(NSSize(width:state.calendarWidth,height:650))
            panel.makeKeyAndOrderFront(nil)
            // LazyVGrid in a scroll view exposes its visible buttons on hit testing.
            let point = panel.convertPoint(toScreen:NSPoint(x:state.calendarWidth/6,y:650-112))
            var january: NSObject?
            precondition(waitForInterface {
                january = host.accessibilityHitTest(point) as? NSObject
                return january.flatMap { attribute("accessibilityRole",of:$0) as? String } == "AXButton"
            },"The first month must be clickable")
            capture(dark ? "year-ink-dark" : "year-ink-light",in:panel)
            let title = attribute("accessibilityLabel",of:january!) as? String ?? ""
            precondition(title == "2027年1月","Unexpected first month: \(title)")
            precondition(inkDistance(january!,ThemeColors.ink("rose",dark:dark)) < 0.13)
            precondition(press(january!))
            precondition(waitForInterface { !state.annual && e.key(state.month) == "2027-01-01" })
            precondition(attribute("accessibilityValue",of:button("跳到指定日期")) as? String == "2027年1月")
        }
        print("PASS: annual rest days use the month palette and the January tile still reopens the correct month")
    }

    @MainActor static func checkMoonOverview() {
        let suite = "org.calendar.moon." + UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        let state = AppState(defaults:defaults)
        let e = state.engine
        let panel = CalendarPanel(contentRect:NSRect(x:40,y:40,width:390,height:280),
                                  styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        defer { panel.orderOut(nil); panel.contentView = nil }
        state.preferences.showMoon = true
        state.availableHeight = 350
        func display(_ date: Date,dark: Bool = false) {
            state.jump(to:date)
            state.preferences.theme = dark ? "dark" : "light"
            let host = NSHostingView(rootView:CalendarDateDetails().padding(16).environmentObject(state)
                .environment(\.colorScheme,dark ? .dark : .light)
                .environment(\.accessibilityEnabled,true).transaction { $0.disablesAnimations = true })
            host.sizingOptions = []
            panel.contentView = host
            panel.makeKeyAndOrderFront(nil)
        }
        func open(_ name: String,_ image: String,dark: Bool = false) {
            precondition(press(button("月相，" + name)))
            var popup: NSWindow?
            precondition(waitForInterface {
                popup = NSApp.windows.first { $0.isVisible && $0 !== panel && (300..<350).contains($0.frame.width) }
                return popup != nil && displays("从所选日起") && displays("正午月龄")
            },"Expected a native four-event popover")
            precondition(popup!.frame.height <= state.availableHeight,"Moon popover exceeds a short viewport")
            let rows = elements().filter { $0.label.hasPrefix("查看") && $0.label.contains("，约 ") }
            precondition(rows.count == 4)
            for row in rows {
                let frame = (row.element as AnyObject).accessibilityFrame!()
                precondition(frame.width >= 255 && frame.height >= 26)
            }
            capture(image,in:popup!,backing:NSColor(white:dark ? 0.13 : 0.97,alpha:1))
        }
        func expectDismissed() {
            precondition(waitForInterface { !displays("月相小窗") && state.calendarDetail == nil })
        }
        display(e.date(2026,12,31,hour:23,minute:59))
        open("下弦月","moon-december")
        let selected = button("查看下弦月，2026-12-31 周四，约 02:59")
        precondition(attribute("accessibilityValue",of:selected) as? String == "所选日")
        let full = button("查看满月，2027-01-22 周五，约 20:17")
        precondition(attribute("accessibilityValue",of:full) as? String == "距所选日 22 天")
        precondition(press(full))
        expectDismissed()
        precondition(e.key(state.selected) == "2027-01-22" && e.key(state.month).hasPrefix("2027-01-"))
        print("PASS: on December 31 the short moon popover fits four labelled events, including the selected day and January's full moon")

        display(e.date(2027,1,22,hour:0),dark:true)
        open("满月","moon-january-dark",dark:true)
        precondition(press(button("查看新月，2027-02-06 周六，约 23:56")))
        expectDismissed()
        precondition(e.key(state.selected) == "2027-02-06")
        _ = button("月相，新月")
        print("PASS: a dark full-moon view opens the next new moon and updates the day label across months")

        display(e.date(2100,12,31))
        open("新月","moon-upper")
        let unavailable = button("查看上弦月，2101-01-07")
        precondition((unavailable as AnyObject).isAccessibilityEnabled?() == false)
        state.calendarSession = UUID()
        expectDismissed()
        precondition(e.key(state.selected) == "2100-12-31")
        display(e.date(1901,1,1))
        open(MoonDay(date:state.selected,engine:e).name,"moon-lower")
        state.preferences.showMoon = false
        expectDismissed()
        precondition(lookup("月相，") == nil)
        state.preferences.showMoon = true
        _ = button("月相，")
        precondition(!displays("月相小窗"))
        print("PASS: disabled dates beyond 2100, ending the calendar session, and turning the moon setting off and on preserve the selection")

        for dark in [false,true] {
            let host = NSHostingView(rootView:HStack(spacing:0) {
                ForEach(0..<4,id:\.self) { i in
                    MoonDisc(fraction:Double(i) / 4).frame(width:64,height:64)
                }
            }.background(dark ? Color.black : Color.white).environment(\.colorScheme,dark ? .dark : .light))
            host.sizingOptions = []
            panel.contentView = host
            panel.setContentSize(NSSize(width:256,height:64))
            panel.makeKeyAndOrderFront(nil)
            func brightness() -> [CGFloat] {
                guard let bitmap = host.bitmapImageRepForCachingDisplay(in:host.bounds) else { return [] }
                host.cacheDisplay(in:host.bounds,to:bitmap)
                return (0..<8).compactMap { i in
                    bitmap.colorAt(x:(2*i+1)*bitmap.pixelsWide/16,y:bitmap.pixelsHigh/2)?.usingColorSpace(.sRGB)?.brightnessComponent
                }
            }
            precondition(waitForInterface {
                let samples = brightness()
                return samples.count == 8 && samples.map { $0 > 0.65 } == [false,false,false,true,true,true,true,false]
            },"Expected new, right-lit, full and left-lit discs, got \(brightness())")
            capture(dark ? "moon-discs-dark" : "moon-discs-light",in:panel)
        }
        print("PASS: actual disc pixels in light and dark show new, right-lit first quarter, full, and left-lit last quarter")
    }

    @MainActor static func checkCalendarAccessibility() {
        let suite = "org.calendar.accessibility." + UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        let state = AppState(defaults:defaults)
        state.preferences.material = "solid"
        state.preferences.clock = true
        state.preferences.clockTemplate = "北京时间"
        state.select(state.engine.date(2026,11,11))
        state.onShowSettings = { [weak state] in state?.settingsPresented = true }
        let panel = CalendarPanel(contentRect:CGRect(x:40,y:40,width:420,height:760),styleMask:[.borderless],backing:.buffered,defer:false)
        panel.isReleasedWhenClosed = false
        let host = NSHostingView(rootView:WorkspaceView().environmentObject(state).environment(\.accessibilityEnabled,true))
        panel.contentView = host
        panel.makeKeyAndOrderFront(nil)
        defer { panel.orderOut(nil); panel.contentView = nil }

        let jump = button("跳到指定日期")
        precondition(attribute("accessibilityValue",of:jump) as? String == "2026年11月")
        precondition(press(jump))
        _ = button("前往")
        state.calendarSession = UUID()
        precondition(waitForInterface { lookup("前往") == nil },"Closing the calendar session must dismiss the jump popover")
        precondition(press(button("跳到指定日期")))
        precondition(press(button("前往")))
        checkTypedDateJump(state:state,open:{ press(button("跳到指定日期")) })
        // AppKit's scroll view doesn't materialize its AX descendants in this local test.
        // Probe the date grid directly while keeping the same application state.
        panel.contentView = NSHostingView(rootView:CalendarMonthGrid(month:state.month,hoverEnabled:false)
            .environmentObject(state).environment(\.accessibilityEnabled,true))
        precondition(press(button("2026年11月12日")))
        precondition(waitForInterface { state.engine.key(state.selected) == "2026-11-12" })
        panel.contentView = host
        precondition(press(button("下个月")))
        precondition(waitForInterface { state.engine.key(state.month) == "2026-12-01" && state.engine.key(state.selected) == "2026-11-12" })
        precondition(press(button("上个月")))
        precondition(waitForInterface { state.engine.key(state.month) == "2026-11-01" })
        let clock = button("复制当前时间")
        precondition(attribute("accessibilityValue",of:clock) as? String == "北京时间")
        precondition(press(clock))
        _ = button("复制底部时钟格式")
        state.calendarVisible = false
        precondition(waitForInterface { lookup("复制当前时间") == nil && lookup("复制底部时钟格式") == nil },
                     "Hiding the calendar must unmount the clock and its copy popover")
        state.calendarVisible = true
        precondition(press(button("复制当前时间")))
        precondition(press(button("管理复制格式")))
        precondition(waitForInterface { state.settingsPresented && state.settingsTab == "formats" && state.formatTarget == "copy" })
        precondition(press(button("通用，")))
        precondition(waitForInterface { state.settingsTab == "general" })
        state.settingsPresented = false
        state.preferences.showMoon = true
        state.preferences.showNotes = true
        panel.contentView = NSHostingView(rootView:CalendarDateDetails()
            .padding(20).environmentObject(state).environment(\.accessibilityEnabled,true))
        func moonPresented() -> Bool {
            elements().contains {
                $0.label == "月相小窗" || attribute("accessibilityValue",of:$0.element) as? String == "月相小窗"
            }
        }
        precondition(attribute("accessibilityValue",of:button("小记，")) as? String == "未打开")
        state.noteEditorDate = state.selected
        state.updateDisplayedNoteDay(state.engine.key(state.selected))
        precondition(waitForInterface {
            lookup("小记，").flatMap { attribute("accessibilityValue",of:$0) as? String } == "已打开"
        })
        precondition(press(button("月相，")))
        precondition(waitForInterface { moonPresented() })
        state.calendarSession = UUID()
        precondition(waitForInterface { !moonPresented() },"Ending the calendar session must dismiss the moon popover")
        precondition(press(button("月相，")))
        precondition(waitForInterface { moonPresented() })
        state.preferences.showMoon = false
        precondition(waitForInterface { !moonPresented() })
        state.preferences.showMoon = true
        _ = button("月相，")
        precondition(!moonPresented(),"Restoring the moon setting must start with its popover dismissed")
        print("PASS: accessibility actions activate date jump, a day, the clock popover and settings navigation")
        print("PASS: note button reports its active date and moon popover dismisses with the session or its setting")
    }
    @MainActor static func checkSeasonMenu() {
        let suite = "org.calendar.season-menu." + UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!, board = NSPasteboard.withUniqueName()
        defer { defaults.removePersistentDomain(forName:suite); board.releaseGlobally() }
        let state = AppState(defaults:defaults,pasteboard:board)
        let original = "🌙 {HH}时{mm}分 [· {term}]"
        let preset = DateFormats.seasonMenuTemplate
        let clock = state.preferences.clockTemplate, copy = state.preferences.copyTemplate
        precondition(state.preferences.menuTemplate == DateFormats.defaultMenuTemplate)
        state.preferences.menuTemplate = original
        state.preferences.showWinterNine = false
        state.preferences.showSanFu = false
        let panel = CalendarPanel(contentRect:NSRect(x:40,y:40,width:350,height:540),
                                  styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        defer { panel.orderOut(nil); panel.contentView = nil }
        panel.contentView = NSHostingView(rootView:FormatEditor().padding().frame(width:350)
            .background(.background).environmentObject(state).environment(\.accessibilityEnabled,true)
            .transaction { $0.disablesAnimations = true })
        panel.makeKeyAndOrderFront(nil)
        precondition(press(button("数九与三伏")))
        _ = button("撤销选择")
        precondition(state.preferences.menuTemplate == preset)
        precondition(state.preferences.clockTemplate == clock && state.preferences.copyTemplate == copy)
        precondition(state.preferences.showWinterNine == false && state.preferences.showSanFu == false)
        capture("season-menu-selected",in:panel)
        let restored = AppState(defaults:defaults,pasteboard:board)
        precondition(restored.preferences.menuTemplate == preset)
        restored.copy(preset,date:state.engine.date(2027,1,12,hour:9,minute:5))
        precondition(board.string(forType:.string) == "1月12日 周二 09:05 · 三九第4天")
        precondition(press(button("数九与三伏")) && press(button("撤销选择")))
        precondition(waitForInterface { state.preferences.menuTemplate == original && lookup("撤销选择") == nil })
        print("PASS: seasonal menu style persists, copies actual day progress and restores the custom template including optional text")
        precondition(press(button("更多样式")))
        precondition(press(button("数九与三伏")))
        precondition(press(button("编辑位置，底部时钟")))
        precondition(waitForInterface {
            state.formatTarget == "clock" && lookup("数九与三伏") == nil && lookup("撤销选择") == nil
        })
        precondition(press(button("编辑位置，菜单栏")))
        precondition(press(button("默认菜单栏")))
        _ = button("撤销选择")
        precondition(state.preferences.menuTemplate == DateFormats.defaultMenuTemplate)
        state.preferences.menuTemplate = "{lunar}"
        precondition(waitForInterface { lookup("撤销选择") == nil })
        precondition(press(button("数九与三伏")))
        precondition(state.preferences.clockTemplate == clock && state.preferences.copyTemplate == copy)
        print("PASS: default style, expanded choices, target switching and manual edits preserve unrelated formats")
        for dark in [false,true] {
            let width: CGFloat = dark ? 390 : 620
            state.preferences.theme = dark ? "dark" : "light"
            let host = NSHostingView(rootView:SettingsView(initialTab:"formats",width:width,height:710)
                .environmentObject(state).environment(\.accessibilityEnabled,true))
            panel.contentView = host
            panel.setContentSize(NSSize(width:width,height:710))
            panel.makeKeyAndOrderFront(nil)
            RunLoop.main.run(until:Date().addingTimeInterval(0.15))
            capture(dark ? "season-menu-dark" : "season-menu-light",in:panel)
        }
        let delegate = AppDelegate()
        let saved = delegate.state.preferences
        let item = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        defer { NSStatusBar.system.removeStatusItem(item); delegate.state.preferences = saved }
        delegate.statusItem = item
        delegate.state.preferences.menuTemplate = preset
        let e = delegate.state.engine
        for bold in [false,true] {
            delegate.state.preferences.boldText = bold
            for (date,title) in [
                (e.date(2026,12,21,hour:23,minute:59),"12月21日 周一 23:59"),
                (e.date(2026,12,22,hour:0),"12月22日 周二 00:00 · 一九第1天"),
                (e.date(2027,1,12,hour:9,minute:5),"1月12日 周二 09:05 · 三九第4天"),
                (e.date(2027,3,13,hour:0),"3月13日 周六 00:00"),
                (e.date(2026,8,13,hour:23,minute:59),"8月13日 周四 23:59 · 中伏第20天"),
                (e.date(2026,8,14,hour:0),"8月14日 周五 00:00 · 末伏第1天")
            ] {
                delegate.updateStatus(at:date)
                precondition(item.button?.title == title && item.button?.toolTip?.hasPrefix(title) == true)
                precondition(item.length == NSStatusItem.variableLength,"The season preset should fit without truncation")
            }
        }
        print("PASS: actual status button and tooltip update at midnight and fit even with bold twenty-day middle Fu")
    }

    @MainActor static func checkStatusFormats(_ delegate: AppDelegate) {
        let item = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        defer { NSStatusBar.system.removeStatusItem(item) }
        delegate.statusItem = item
        let date = delegate.state.engine.date(2026,12,31,hour:23,minute:59,second:10)
        let longTitle = String(repeating:"菜单栏完整文本",count:12)
        delegate.state.preferences.menuTemplate = longTitle
        delegate.updateStatus(at:date)
        precondition(item.length == 240 && item.button?.toolTip?.hasPrefix(longTitle) == true)
        precondition(item.button?.toolTip?.contains("点击打开") == true && item.button?.toolTip?.contains("⌃⌥空格") == false)
        delegate.state.preferences.menuTemplate = "{HH}:{mm}"
        delegate.updateStatus(at:date)
        precondition(item.length == NSStatusItem.variableLength && item.button?.title == "23:59")
        item.button?.toolTip = "unchanged"
        delegate.updateStatus(at:date.addingTimeInterval(1))
        precondition(item.button?.toolTip == "unchanged")
        delegate.updateStatus(at:date.addingTimeInterval(50))
        precondition(item.button?.title == "00:00")
        precondition(delegate.state.engine.key(delegate.state.currentDay) == "2027-01-01")
        delegate.state.preferences.menuTemplate = "{HH}:{mm}:{ss}"
        delegate.updateStatus(at:date)
        delegate.updateStatus(at:date.addingTimeInterval(1))
        precondition(item.button?.title == "23:59:11")
        let beforeHoliday = delegate.state.engine.date(2026,9,30,hour:23,minute:59)
        delegate.refreshSystemTime(at:beforeHoliday)
        delegate.state.select(beforeHoliday)
        let afterHolidayStarts = beforeHoliday.addingTimeInterval(90)
        delegate.refreshSystemTime(at:afterHolidayStarts)
        precondition(delegate.state.clockStart == afterHolidayStarts)
        precondition(item.button?.title == "00:00:30")
        let engine = delegate.state.engine
        let selected = delegate.state.selected
        precondition(engine.key(selected) == "2026-10-01")
        precondition(delegate.state.holidays.status(selected,engine:engine)?.status == .rest)
        print("PASS: menu bar width is bounded and only templates with seconds refresh every second")
    }
    @MainActor static func checkClockCopy() {
        let suite = "org.calendar.clock." + UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        let clipboard = NSPasteboard.withUniqueName()
        defer { defaults.removePersistentDomain(forName:suite); clipboard.releaseGlobally() }
        let state = AppState(defaults:defaults,pasteboard:clipboard)
        let e = state.engine
        state.preferences.clockTemplate = "{HH}:{mm}:{ss}"
        state.preferences.copyTemplate = "{yyyy}/{MM}/{dd} {HH}:{mm}:{ss}"
        state.select(e.date(2026,12,31))
        let panel = CalendarPanel(contentRect:CGRect(x:40,y:40,width:420,height:730),
                                  styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.contentView = NSHostingView(rootView:WorkspaceView().environmentObject(state).environment(\.accessibilityEnabled,true))
        panel.makeKeyAndOrderFront(nil)
        defer { panel.orderOut(nil); panel.contentView = nil }
        precondition(attribute("accessibilityValue",of:button("跳到指定日期")) as? String == "2026年12月")
        // The in-process AX tree stops at the calendar scroll view. Host its detail and clock directly.
        panel.contentView = NSHostingView(rootView:VStack(spacing:12) {
            CalendarDateDetails()
            ClockView()
        }.padding(16).background(.background).environmentObject(state).environment(\.accessibilityEnabled,true))
        panel.setContentSize(NSSize(width:420,height:280))
        precondition(waitForInterface { displays("星期四") && displays("12月31日") },"December 31 must display Thursday")
        func currentClock() -> String? {
            guard let clock = lookup("复制当前时间") else { return nil }
            return attribute("accessibilityValue",of:clock) as? String
        }
        precondition(waitForInterface { currentClock() == e.format(Date(),"HH:mm:ss") })
        let previous = currentClock()
        precondition(waitForInterface(timeout:3) {
            currentClock() != previous && currentClock() == e.format(Date(),"HH:mm:ss")
        },"The displayed time must keep advancing while its formatter is reused")
        precondition(press(button("复制当前时间")))
        let copy = button("复制默认格式")
        let before = Date()
        precondition(press(copy))
        let expected = [before,Date()].map { e.format($0,"yyyy/MM/dd HH:mm:ss") }
        precondition(expected.contains(clipboard.string(forType:.string) ?? ""))
        precondition(e.key(state.selected) == "2026-12-31")
        print("PASS: selected month and weekday stay put as the live clock advances and copies a fresh current timestamp")
    }

    @MainActor static func checkDisplayRegressions() {
        let panel = NSPanel(contentRect:CGRect(x:40,y:40,width:100,height:80),styleMask:[.borderless],backing:.buffered,defer:false)
        let clip = NSClipView(frame:CGRect(x:0,y:0,width:100,height:80))
        let hover = HoverTrackingView(frame:CGRect(x:0,y:0,width:100,height:220))
        clip.documentView = hover
        panel.contentView = clip
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil); panel.contentView = nil }
        clip.scroll(to:.zero)
        let tall = CGRect(x:0,y:0,width:100,height:100)
        let short = CGRect(x:0,y:112,width:100,height:24)
        hover.configure(frames:[tall,short],color:.systemBlue,mode:"off")
        let position = hover.convert(CGPoint(x:50,y:70),to:nil)
        let event = NSEvent.mouseEvent(with:.mouseMoved,location:position,modifierFlags:[],timestamp:1,
                                      windowNumber:panel.windowNumber,context:nil,eventNumber:1,clickCount:0,pressure:0)!
        hover.mouseMoved(with:event)
        precondition(hover.subviews.first?.alphaValue == 1 && hover.subviews.first?.frame.height == 98)
        hover.configure(frames:[tall,short],color:.systemBlue,mode:"off",rowStyle:true)
        precondition(hover.subviews.first?.frame == tall)
        clip.scroll(to:CGPoint(x:0,y:100))
        hover.updateTrackingAreas()
        precondition(hover.subviews.first?.alphaValue == 0,"Scrolling past the hovered cell must clear its lens")

        let tag = NoteTag(name:"计划 *重点*\n## 阶段")
        let note = NoteEntry(date:"2026-10-24",text:"保留 **正文**",tagIDs:[tag.id])
        let document = NoteDocument(tags:[tag],entries:[note])
        let markdown = NoteExport.markdown(document,title:"小记 [备份]")
        precondition(markdown.hasPrefix("# 小记 \\[备份\\]"))
        precondition(markdown.contains("## 计划 \\*重点\\* \\#\\# 阶段\n"))
        precondition(markdown.contains("保留 **正文**"))
        print("PASS: clipped hover clears after scrolling, and Markdown headings preserve literal tag names")

        let delegate = AppDelegate()
        checkStatusFormats(delegate)
        checkClockCopy()

        let notesPanel = CalendarPanel(contentRect:CGRect(x:40,y:40,width:370,height:260),styleMask:[.borderless],backing:.buffered,defer:false)
        let mode = NoteProbeMode()
        mode.collapsed = true
        let entry = NoteEntry(date:"2026-10-01",text:"## **长文**\n" + String(repeating:"正文继续换行。",count:18))
        let host = NSHostingView(rootView:NoteRowProbe(mode:mode,entry:entry).environmentObject(delegate.state))
        notesPanel.contentView = host
        notesPanel.orderFrontRegardless()
        defer { notesPanel.orderOut(nil); notesPanel.contentView = nil }
        func find<T: NSView>(_ type: T.Type,in view: NSView) -> T? {
            (view as? T) ?? view.subviews.lazy.compactMap { find(type,in:$0) }.first
        }
        precondition(waitForInterface { find(NoteInlineText.Label.self,in:host) != nil })
        let summary = find(NoteInlineText.Label.self,in:host)!
        summary.activated?(0,NoteEditAnchor(view:summary))
        let expectedCaret = (entry.text as NSString).range(of:"长文").location
        precondition(waitForInterface {
            guard let editor = find(GrowingNoteTextView.self,in:host) else { return false }
            return !mode.collapsed && notesPanel.firstResponder === editor && editor.selectedRange().location == expectedCaret
        },"Opening a folded note must focus the full editor at the clicked summary offset")
        print("PASS: a collapsed Markdown note resumes editing at the source caret; wake-style refresh crosses a holiday boundary")
    }
    @MainActor static func checkWrappedTagReorder() {
        let width: CGFloat = 180
        let strip = NoteTabStrip.StripView(frame:CGRect(x:0,y:0,width:width,height:32))
        let tags = (1...6).map { NoteTag(name:"需要换行的长标签\($0)") }
        var moved: UUID?
        strip.configure(NoteTabStrip(tags:tags,selected:nil,accent:.systemBlue,mode:"off",select:{ _ in },
                                    move:{ source,_ in moved = source },context:{ _ in NSMenu() },
                                    wraps:true,maximumHeight:96),viewport:width)
        let frames = NoteTabStrip.frames(tags:tags,selected:nil,width:width,wraps:true)
        let target = frames.last!
        strip.drag(tags[0].id,to:CGPoint(x:target.midX,y:target.midY))
        precondition(moved == tags[0].id)
        precondition(strip.configuration?.tags.last?.id == tags[0].id)
        precondition(strip.configuration?.wraps == true && strip.configuration?.maximumHeight == 96)
        precondition(strip.bounds.width == width && strip.bounds.height > 32)
        print("PASS: reordering long note tags retains multiline layout and the viewport height limit")
    }
    @MainActor static func checkNoteCalendarFollowing() throws {
        let suite = "org.calendar.note-following." + UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        let state = AppState(defaults:defaults)
        let first = state.engine.date(2026,10,24), second = state.engine.date(2026,10,25)
        state.select(first)
        precondition(!state.notesFollowCalendarDate)
        var document = NoteDocument()
        document.entries = [NoteEntry(date:"2026-10-24",text:"切换前的正文"),
                            NoteEntry(date:"2026-10-25",text:"次日第一条"),
                            NoteEntry(date:"2026-10-25",text:"次日第二条")]
        precondition(state.saveNotes(document))
        let panel = CalendarPanel(contentRect:NSRect(x:40,y:40,width:470,height:570),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        let host = NoteHostingView(rootView:NoteEditor(date:first,initialEditingID:document.entries[0].id,fitsWindow:true).environmentObject(state))
        panel.contentView = host; panel.orderFrontRegardless()
        defer { panel.orderOut(nil); panel.contentView = nil }
        func settle() { RunLoop.main.run(until:Date().addingTimeInterval(0.15)); host.layoutSubtreeIfNeeded() }
        func descendants<T: NSView>(_ view: NSView,_ type: T.Type) -> [T] {
            (view as? T).map { [$0] } ?? view.subviews.flatMap { descendants($0,type) }
        }
        func expectDay(_ date: Date,_ rows: Int) {
            let title = NoteDateRange(scope:.day,anchor:date,from:date,through:date,engine:state.engine).title(scope:.day,anchor:date,engine:state.engine)
            let navigation = descendants(host,NoteNativeDateNavigation.Area.self).first!
            precondition((navigation.subviews.first as? NSButton)?.toolTip == title + " · 选择日期范围")
            precondition(descendants(host,NoteRowSettings.Area.self).count == rows)
            precondition(state.displayedNoteDay == state.engine.key(date))
        }
        settle()
        let text = descendants(host,GrowingNoteTextView.self).first!
        precondition(panel.makeFirstResponder(text))
        let addition = "，已保存"
        text.setMarkedText(addition,selectedRange:NSRange(location:addition.utf16.count,length:0),
                           replacementRange:NSRange(location:text.string.utf16.count,length:0))
        precondition(text.hasMarkedText() && NSApp.keyWindow !== panel)
        state.activeNoteDraft?.save()
        precondition(state.noteDocument.entries(date:"2026-10-24").first?.text == "切换前的正文，已保存",
                     "Saving must commit the note window's marked text while another window owns focus")
        state.select(second); settle(); expectDay(first,1)
        state.preferences.notesFollowCalendarDate = true
        settle(); expectDay(second,2)
        precondition(state.noteDocument.entries(date:"2026-10-24").first?.text == "切换前的正文，已保存")
        precondition(AppState(defaults:defaults).notesFollowCalendarDate)
        // Calendar following also works after navigating independently inside the note.
        let navigation = descendants(host,NoteNativeDateNavigation.Area.self).first!
        (navigation.subviews[2] as! NSButton).performClick(nil)
        settle(); expectDay(state.engine.date(2026,10,26),0)
        state.select(first); settle(); expectDay(first,1)
        state.select(second); settle(); expectDay(second,2)
        state.preferences.notesFollowCalendarDate = false
        state.select(first); settle(); expectDay(second,2)
        precondition(!AppState(defaults:defaults).notesFollowCalendarDate)
        state.preferences.notesFollowCalendarDate = true
        settle(); expectDay(first,1)
        state.today(); settle()
        expectDay(state.selected,state.noteDocument.entries(date:state.engine.key(state.selected)).count)
        print("PASS: optional calendar following saves edits, switches visible dates and rows, supports today and independent note navigation, and persists across restarts")
    }
    @MainActor static func checkCalendarFromNoteGroup() {
        let delegate = AppDelegate()
        let state = delegate.state
        let previous = state.noteDocument
        let preferences = state.preferences
        let wasPinned = state.notePinned
        launchForChecks(delegate)
        defer {
            state.noteEditorDate = nil
            state.notePinned = wasPinned
            state.preferences = preferences
            precondition(state.saveNotes(previous))
            delegate.hidePanel()
            delegate.applicationWillTerminate(Notification(name:NSApplication.willTerminateNotification))
            NSStatusBar.system.removeStatusItem(delegate.statusItem)
        }
        let first = state.engine.date(2026,10,24)
        let second = state.engine.date(2026,10,25)
        let entries = [NoteEntry(date:"2026-10-24",text:"归档第一天"),
                       NoteEntry(date:"2026-10-25",text:"归档第二天"),
                       NoteEntry(date:"2026-10-25",text:"不匹配的正文")]
        precondition(state.saveNotes(NoteDocument(tags:[],entries:entries)))
        state.notePinned = false
        state.preferences.notesFollowCalendarDate = true
        state.select(second)
        state.annual = true
        delegate.openTodayNote()
        let note = delegate.noteWindow!.panel
        let host = NoteHostingView(rootView:NoteEditor(date:second,fitsWindow:true,initialScope:.all,initialSearch:"归档")
            .environmentObject(state).environment(\.accessibilityEnabled,true))
        host.sizingOptions = []
        note.contentView = host
        note.makeKeyAndOrderFront(nil)
        func descendants<T: NSView>(_ view: NSView,of type: T.Type) -> [T] {
            (view as? T).map { [$0] } ?? view.subviews.flatMap { descendants($0,of:type) }
        }
        func rows() -> [NoteRowSettings.Area] { descendants(host,of:NoteRowSettings.Area.self) }
        precondition(waitForInterface {
            state.displayedNoteDay == nil && state.activeNoteDraft?.editorWindow === note && rows().count == 2
        })
        let frame = note.frame
        let draft = state.activeNoteDraft
        // The first group heading occupies the space between the viewport top and the first row.
        let scroll = rows()[0].enclosingScrollView!
        let viewport = scroll.contentView.convert(scroll.contentView.bounds,to:nil)
        let firstRowTop = rows().map { $0.convert($0.bounds,to:nil).maxY }.max()!
        let point = NSPoint(x:viewport.midX,y:(viewport.maxY + firstRowTop) / 2)
        for kind in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
            let event = NSEvent.mouseEvent(with:kind,location:point,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                windowNumber:note.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:kind == .leftMouseDown ? 1 : 0)!
            NSApp.postEvent(event,atStart:false)
        }
        precondition(waitForInterface {
            delegate.panel.isVisible && !state.annual && state.engine.calendar.isDate(state.selected,inSameDayAs:first) &&
            note.isVisible && note.frame == frame && state.activeNoteDraft === draft && state.displayedNoteDay == nil
        },"Opening a group at \(point) must preserve its note window and filter. Selected \(state.engine.key(state.selected)), frame \(note.frame), original \(frame)")
        precondition(rows().count == 2)
        if let screen = note.screen, max(frame.minX - screen.visibleFrame.minX,screen.visibleFrame.maxX - frame.maxX) >= delegate.panel.frame.width + 10 {
            precondition(!delegate.panel.frame.intersects(frame))
        }
        capture("note-search-open-calendar",in:note)
        func pressCalendarEscape() {
            let event = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                windowNumber:delegate.panel.windowNumber,context:nil,characters:"\u{1b}",charactersIgnoringModifiers:"\u{1b}",
                isARepeat:false,keyCode:53)!
            NSApp.postEvent(event,atStart:false)
        }
        func returnedToSearch() -> Bool {
            !delegate.panel.isVisible && note.isKeyWindow && note.contentView === host && note.frame == frame &&
                state.activeNoteDraft === draft && state.displayedNoteDay == nil && rows().count == 2
        }
        func returnDiagnostics() -> String {
            "calendar=\(delegate.panel.isVisible), note=\(note.isVisible), key=\(note.isKeyWindow), " +
            "active=\(NSApp.isActive), window=\(String(describing:NSApp.keyWindow?.title)), " +
            "host=\(note.contentView === host), frame=\(note.frame == frame), draft=\(state.activeNoteDraft === draft), " +
            "allDates=\(state.displayedNoteDay == nil), rows=\(rows().count)"
        }
        let originalMonth = state.month
        for detail in [AppState.CalendarDetail.terms,.seasons] {
            state.calendarDetail = detail
            precondition(waitForInterface { state.calendarDetail == detail && delegate.panel.isVisible })
            let right = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                windowNumber:delegate.panel.windowNumber,context:nil,characters:"\u{f703}",charactersIgnoringModifiers:"\u{f703}",
                isARepeat:false,keyCode:124)!
            NSApp.sendEvent(right)
            precondition(state.month == originalMonth && state.calendarDetail == detail)
            pressCalendarEscape()
            precondition(waitForInterface {
                delegate.panel.isVisible && state.calendarDetail == nil && note.isVisible && state.month == originalMonth
            },"Escape must dismiss the overview before the calendar or its source note")
        }
        print("PASS: calendar keyboard routing protects the month behind term and seasonal overviews and dismisses only the popover")
        state.showComparison()
        let endpoint = state.comparisonDate
        var picker: NSDatePicker?
        precondition(waitForInterface {
            picker = descendants(delegate.panel.contentView!,of:NSDatePicker.self).first
            return picker != nil && !delegate.layoutPending
        },"The comparison must still provide the native end date picker")
        delegate.panel.makeFirstResponder(picker)
        state.calendarDetail = .comparisonEnd
        var search: NSWindow?
        precondition(waitForInterface {
            search = NSApp.windows.first { window in
                guard window.isVisible, window !== delegate.panel, window !== note,
                      let field = window.firstResponder as? NSTextView else { return false }
                return field.isFieldEditor && field.string == state.engine.key(endpoint)
            }
            return state.calendarDetail == .comparisonEnd && search != nil
        },"Endpoint search needs a focused text field, detail=\(String(describing:state.calendarDetail)), app=\(NSApp.isActive), windows=\(NSApp.windows.filter(\.isVisible).map { ($0.frame, $0.isKeyWindow, ($0.firstResponder as? NSTextView)?.string ?? "-") })")
        for (code,key) in [(UInt16(126),"\u{f700}"),(UInt16(124),"\u{f703}")] {
            NSApp.sendEvent(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                windowNumber:delegate.panel.windowNumber,context:nil,characters:key,charactersIgnoringModifiers:key,
                isARepeat:false,keyCode:code)!)
        }
        pressCalendarEscape()
        precondition(waitForInterface {
            delegate.panel.isVisible && state.calendarDetail == nil && state.month == originalMonth &&
                state.comparisonDate == endpoint && search?.isVisible != true
        },"Keys delivered to the parent window should not edit the endpoint or month beneath the search")
        state.comparison = false
        print("PASS: arrows cannot change the native picker or month behind an endpoint search and Escape keeps the comparison")
        delegate.showSettings()
        pressCalendarEscape()
        precondition(waitForInterface { delegate.panel.isVisible && !state.settingsPresented },"First Escape must dismiss settings")
        pressCalendarEscape()
        precondition(waitForInterface { returnedToSearch() },"Second Escape must return to the same filtered note. \(returnDiagnostics())")
        // Exercise the immediate toggle as well as the case after the panel has become key.
        for attempt in 1...10 {
            state.onShowCalendarFromNote?()
            if attempt.isMultiple(of:2) {
                precondition(waitForInterface { delegate.panel.isKeyWindow && !delegate.layoutPending },
                             "Calendar did not get focus on turn \(attempt). \(returnDiagnostics())")
            }
            delegate.statusClicked()
            precondition(waitForInterface { returnedToSearch() },"Toggling the status item must return to the note that opened the calendar on turn \(attempt). \(returnDiagnostics())")
        }
        state.onShowCalendarFromNote?()
        state.select(second)
        precondition(waitForInterface { state.isShowingNote(on:second) },
                     "An ordinary date selection after looking up a note must still follow the calendar")
        let anchor = delegate.statusItemFrame ?? .zero
        state.pinned = false
        delegate.handleOutsideClick(at:NSPoint(x:anchor.minX - 20,y:anchor.minY - 20))
        precondition(waitForInterface { !delegate.panel.isVisible && !note.isVisible })
        print("PASS: calendar lookup preserves the note search, Escape and the menu bar restore focus, ordinary day selection follows, and outside clicks dismiss unpinned windows")
    }

    @MainActor static func checkNoteSearchScroll() {
        let suite = "org.calendar.note-search-scroll." + UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        let state = AppState(defaults:defaults)
        state.setNoteEditorSize(NSSize(width:380,height:300))
        let date = state.engine.date(2026,10,24)
        var document = NoteDocument()
        document.entries = (0..<40).map { index in
            NoteEntry(date:"2026-10-24",text:(index.isMultiple(of:2) ? "项目" : "日常") + "记录 \(index)",
                      now:date.addingTimeInterval(Double(index)))
        }
        precondition(state.saveNotes(document))
        let panel = CalendarPanel(contentRect:CGRect(x:40,y:40,width:380,height:300),styleMask:[.borderless],backing:.buffered,defer:false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        let host = NoteHostingView(rootView:NoteEditor(date:date,fitsWindow:true,initiallyBatchMode:true).environmentObject(state))
        host.sizingOptions = []
        panel.contentView = host
        NSApp.activate(ignoringOtherApps:true)
        panel.makeKeyAndOrderFront(nil)
        defer { panel.orderOut(nil); panel.contentView = nil }
        func findScroll(_ view: NSView) -> NSScrollView? {
            (view as? NSScrollView) ?? view.subviews.lazy.compactMap(findScroll).first
        }
        precondition(waitForInterface { state.onNoteFind != nil && findScroll(host) != nil })
        state.onNoteFind?()
        precondition(waitForInterface { (panel.firstResponder as? NSTextView)?.isFieldEditor == true },
                     "Find must focus the native search field")
        let scroll = findScroll(host)!
        precondition(scroll.contentView.bounds.height >= 80,
                     "Search and batch controls must leave room for a note row and its metadata in a 300-point window")
        let field = panel.firstResponder as! NSTextView
        scroll.contentView.scroll(to:NSPoint(x:0,y:360))
        scroll.reflectScrolledClipView(scroll.contentView)
        precondition(scroll.documentVisibleRect.minY > 140)
        field.insertText("项目",replacementRange:field.selectedRange())
        precondition(waitForInterface {
            field.string == "项目" && scroll.documentVisibleRect.minY < 1 &&
                (scroll.documentView?.bounds.height ?? 0) > scroll.contentView.bounds.height + 140
        },"Changing the query must scroll to the start of the long result list")
        precondition(panel.firstResponder === field,"Searching must keep the text field focused")
        print("PASS: searching from deep in a short note viewport reveals the start of the results and retains focus")
        print("PASS: search and batch controls leave \(Int(scroll.contentView.bounds.height)) points for the results")

        // Edit one of 20 matches until it stops matching, then select all before leaving that row.
        let editHost = NoteHostingView(rootView:NoteEditor(date:date,initialEditingID:document.entries[0].id,
            fitsWindow:true,initialSearch:"项目",initiallyBatchMode:true)
            .environmentObject(state).environment(\.accessibilityEnabled,true))
        editHost.sizingOptions = []
        panel.contentView = editHost
        precondition(waitForInterface {
            guard let editor = panel.firstResponder as? NSTextView else { return false }
            return !editor.isFieldEditor && editor.string == document.entries[0].text
        },"A matching note must be ready for editing")
        let editor = panel.firstResponder as! NSTextView
        editor.insertText("已经改名",replacementRange:NSRange(location:0,length:editor.string.utf16.count))
        func containsText(_ text: String) -> Bool {
            elements().contains { $0.label == text || attribute("accessibilityValue",of:$0.element) as? String == text }
        }
        precondition(waitForInterface { containsText("19 条") && editor.window === panel },
                     "The editor should remain mounted when its text no longer matches")
        precondition(press(button("全选")))
        precondition(waitForInterface { containsText("已选 19 条") && lookup("取消全选") != nil },
                     "Select All must exclude the mounted editor that stopped matching")
        capture("note-batch-matching-selection",in:panel)
        print("PASS: native bulk selection matches the 19 search results while the edited nonmatch is still displayed")
    }
    @MainActor static func checkNoteWindowHandoff() {
        let delegate = AppDelegate()
        let state = delegate.state
        let previous = state.noteDocument
        launchForChecks(delegate)
        defer {
            state.noteEditorDate = nil
            precondition(state.saveNotes(previous))
            delegate.hidePanel()
            delegate.applicationWillTerminate(Notification(name:NSApplication.willTerminateNotification))
            NSStatusBar.system.removeStatusItem(delegate.statusItem)
        }
        let first = state.engine.date(2026,10,24)
        let second = state.engine.date(2026,10,25)
        var fixture = NoteDocument()
        let other = NoteEntry(date:"2026-10-25",text:"次日已有记录",now:second)
        fixture.entries = [other]
        precondition(state.saveNotes(fixture))
        state.select(first)
        NSApp.activate(ignoringOtherApps:true)
        delegate.showPopover()
        state.noteEditorDate = first
        let note = delegate.noteWindow!.panel
        precondition(waitForInterface {
            note.isVisible && !delegate.layoutPending && state.activeNoteDraft?.editorWindow === note && state.onNoteAdd != nil
        },
                     "The isolated note must mount before exercising keyboard shortcuts")
        note.makeKeyAndOrderFront(nil)
        precondition(waitForInterface { note.isKeyWindow },
                     "The mounted note must own keyboard focus: visible=\(note.isVisible), key=\(String(describing:NSApp.keyWindow?.title)), active=\(NSApp.isActive)")
        let editMenu = NSApp.mainMenu!.items[1].submenu!
        @discardableResult func command(_ letter: String, _ code: UInt16, in window: NSWindow, line: UInt = #line) -> Bool {
            precondition(waitForInterface {
                NSApp.keyWindow === window && (window !== note ||
                    (state.activeNoteDraft?.editorWindow === note && state.onNoteAdd != nil && state.onNoteFind != nil))
            },"Command-\(letter) target is not ready: key=\(String(describing:NSApp.keyWindow?.title)), target=\(window.title), isKey=\(window.isKeyWindow), visible=\(window.isVisible), appActive=\(NSApp.isActive), day=\(String(describing:state.displayedNoteDay))",line:line)
            editMenu.update()
            let key = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:.command,timestamp:0,
                                        windowNumber:window.windowNumber,context:nil,characters:letter,
                                        charactersIgnoringModifiers:letter,isARepeat:false,keyCode:code)!
            return NSApp.mainMenu?.performKeyEquivalent(with:key) == true
        }
        func editor(line: UInt = #line) -> GrowingNoteTextView {
            precondition(waitForInterface { note.firstResponder is GrowingNoteTextView },
                         "Expected a focused editor: key=\(String(describing:NSApp.keyWindow?.title)), responder=\(String(describing:note.firstResponder)), day=\(String(describing:state.displayedNoteDay)), entries=\(state.activeNoteDraft?.document.entries.count ?? -1)",line:line)
            return note.firstResponder as! GrowingNoteTextView
        }
        func appendMarked(_ text: GrowingNoteTextView,_ value: String) {
            let before = text.string
            text.setSelectedRange(NSRange(location:before.utf16.count,length:0))
            text.setMarkedText(value,selectedRange:NSRange(location:value.utf16.count,length:0),
                               replacementRange:NSRange(location:NSNotFound,length:0))
            precondition(text.hasMarkedText() && text.string == before + value,"The test composition must append at the end of the note")
        }
        precondition(command("n",45,in:note))
        let text = editor()
        text.insertText("窗口切换",replacementRange:NSRange(location:0,length:0))
        appendMarked(text,"，输入法已提交")
        NSApp.sendEvent(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:.command,
            timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:note.windowNumber,context:nil,
            characters:"j",charactersIgnoringModifiers:"j",isARepeat:false,keyCode:38)!)
        precondition(state.calendarDetail == nil && note.isKeyWindow && note.firstResponder === text &&
                     text.string == "窗口切换，输入法已提交" && text.hasMarkedText(),
                     "Command-J must not open a date picker or interrupt composition in the note editor")
        print("PASS: date search does not interrupt marked Chinese text in the key note window")
        delegate.showSettings()
        precondition(waitForInterface { delegate.panel.isKeyWindow && AppState().noteDocument.entries(date:"2026-10-24").first?.text == "窗口切换，输入法已提交" },
                     "Switching from notes to settings must immediately save composed Chinese text")
        let outsideClick = NSEvent.mouseEvent(with:.leftMouseUp,location:NSPoint(x:3,y:3),modifierFlags:[],
            timestamp:0,windowNumber:delegate.panel.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:0)!
        NSApp.postEvent(outsideClick,atStart:true)
        _ = waitForInterface { true }
        precondition(delegate.panel.isKeyWindow)
        let draft = state.activeNoteDraft!
        let savedText = text.string
        precondition(draft.undo.canUndo)
        editMenu.update()
        for (letter,code) in [("n",45),("f",3),("s",1),("z",6)] {
            let item = editMenu.items.first { $0.keyEquivalent == letter }!
            precondition(!delegate.validateMenuItem(item),"Calendar must not enable the note shortcut Command-\(letter)")
            command(letter,UInt16(code),in:delegate.panel)
        }
        precondition(draft.document.entries.count == 2 && text.string == savedText,
                     "Calendar shortcuts must not modify the background note")
        capture("calendar-settings-during-note-session",in:delegate.panel)
        note.makeKeyAndOrderFront(nil)
        precondition(waitForInterface { note.isKeyWindow && note.firstResponder === text },
                     "Returning from settings must preserve the same in-progress editor")
        print("PASS: switching from the note panel to settings saves marked text and preserves the editor on return")
        print("PASS: calendar and settings cannot invoke add, find, save or undo in the background note")

        appendMarked(text,"，手动保存")
        let saveItem = editMenu.items.first { $0.keyEquivalent == "s" }!
        precondition(NSApp.keyWindow === note && state.activeNoteDraft === draft && draft.editorWindow === note,
                     "Command-S must target the active note after returning from settings")
        precondition(delegate.validateMenuItem(saveItem),"The note must enable Command-S after focus returns")
        precondition(command("s",1,in:note))
        precondition(saveItem.isEnabled && saveItem.target === delegate)
        precondition(!text.hasMarkedText(),"Command-S left marked text in the editor")
        precondition(note.firstResponder === text,"Command-S ended editing")
        let expectedText = "窗口切换，输入法已提交，手动保存"
        let savedDraftText = draft.document.entries(date:"2026-10-24").first?.text
        precondition(text.string == expectedText,"Unexpected editor text after Command-S: \(text.string)")
        precondition(savedDraftText == expectedText,"Command-S draft: \(String(describing:savedDraftText))")
        let storedText = AppState().noteDocument.entries(date:"2026-10-24").first?.text
        precondition(storedText == expectedText,"Command-S storage: \(String(describing:storedText)), status: \(draft.saveStatus)")
        let selection = (text.string as NSString).range(of:"窗口切换")
        text.setSelectedRange(selection)
        state.notePinned = true
        precondition(waitForInterface {
            note.isKeyWindow && NSApp.keyWindow === note && !delegate.panel.isVisible && note.firstResponder === text
        },"The pinned note must retain focus before reopening the calendar")
        delegate.statusClicked()
        precondition(waitForInterface { delegate.panel.isVisible && delegate.panel.isKeyWindow },
                     "The calendar must reopen and accept focus after pinning the note; visible=\(delegate.panel.isVisible), noteKey=\(note.isKeyWindow), active=\(NSApp.isActive)")
        delegate.statusClicked()
        precondition(!delegate.panel.isVisible && note.isVisible)
        precondition(waitForInterface {
            note.isKeyWindow && NSApp.keyWindow === note && note.firstResponder === text && text.selectedRange() == selection
        },"Menu toggles must keep the fixed note's editor and selection")
        capture("note-editor-after-window-switch",in:note)
        print("PASS: Command-S commits marked text without ending editing, and menu toggles preserve a pinned note's selection")

        appendMarked(text,"，切日保存")
        state.noteEditorDate = second
        precondition(waitForInterface { state.activeNoteDraft?.editorWindow === note && state.activeNoteDraft !== draft })
        precondition(AppState().noteDocument.entries(date:"2026-10-24").first?.text.hasSuffix("切日保存") == true)
        precondition(command("n",45,in:note))
        let nextText = editor()
        appendMarked(nextText,"关闭前的中文")
        state.onNoteClose?()
        precondition(!note.isVisible)
        let reopened = AppState().noteDocument.entries(date:"2026-10-25")
        precondition(reopened.contains(other),"Closing a draft must retain the existing note on the same day")
        precondition(reopened.contains { $0.text == "关闭前的中文" },"Closing must save a new note that only contains marked text")
        state.notePinned = false
        delegate.showPopover()
        state.noteEditorDate = second
        precondition(waitForInterface { note.isKeyWindow && state.onNoteAdd != nil },
                     "Reopening a closed note must restore editing. visible=\(note.isVisible), key=\(String(describing:NSApp.keyWindow?.title)), mounted=\(state.onNoteAdd != nil)")
        precondition(command("n",45,in:note))
        _ = editor()
        delegate.statusClicked()
        precondition(!note.isVisible && AppState().noteDocument.entries(date:"2026-10-25") == reopened)
        print("PASS: date changes and close save active composition, preserve other notes, and skip an unused blank draft on reopen")
        delegate.showPopover()
        state.noteEditorDate = second
        precondition(waitForInterface { note.isKeyWindow && state.onNoteFind != nil })
        precondition(command("f",3,in:note))
        precondition(waitForInterface { (note.firstResponder as? NSTextView)?.isFieldEditor == true },
                     "Command-F must focus search once the note window is active")
        func findDateNavigation(in view: NSView) -> NoteNativeDateNavigation.Area? {
            (view as? NoteNativeDateNavigation.Area) ?? view.subviews.lazy.compactMap { findDateNavigation(in:$0) }.first
        }
        let navigation = findDateNavigation(in:note.contentView!)!
        precondition(state.isShowingNote(on:second))
        (navigation.subviews[1] as! NSButton).performClick(nil)
        precondition(waitForInterface { state.isShowingNote(on:first) && !state.isShowingNote(on:second) },
                     "Internal note navigation must update the day shown by the calendar")
        state.toggleNoteEditor(second)
        precondition(waitForInterface { note.isVisible && state.isShowingNote(on:second) },
                     "The calendar must reopen the original date after the note has browsed away from it")
        precondition(command("n",45,in:note))
        let sameDayEditor = editor()
        appendMarked(sameDayEditor,"同日仍可继续")
        let sameDayDraft = state.activeNoteDraft
        state.noteEditorDate = second
        precondition(note.firstResponder === sameDayEditor && state.activeNoteDraft === sameDayDraft && sameDayEditor.hasMarkedText(),
                     "The day context action must reuse the editor when that day is already showing")
        state.toggleNoteEditor(second)
        precondition(!note.isVisible && !state.isShowingNote(on:second))
        precondition(AppState().noteDocument.entries(date:"2026-10-25").contains { $0.text == "同日仍可继续" })
        print("PASS: internal day changes update calendar note state, reopen the requested day, and keep same-day editing intact")

        delegate.hidePanel()
        let yesterday = state.engine.calendar.date(byAdding:.day,value:-1,to:Date())!
        state.select(yesterday)
        let statusMenu = delegate.makeContextMenu()
        let todayItem = statusMenu.indexOfItem(withTitle:"打开今天的小记")
        precondition(todayItem >= 0)
        statusMenu.performActionForItem(at:todayItem)
        let today = Date()
        precondition(waitForInterface { note.isKeyWindow && state.isShowingNote(on:today) })
        precondition(!delegate.panel.isVisible && !state.calendarVisible && state.selected == yesterday)
        let bounds = note.screen!.visibleFrame.insetBy(dx:12,dy:12)
        let expectedX = max(bounds.minX,min(delegate.panel.frame.maxX - note.frame.width,bounds.maxX - note.frame.width))
        precondition(abs(note.frame.minX - expectedX) <= 1 && note.screen!.visibleFrame.contains(note.frame))
        precondition(delegate.noteWindow?.anchorPanel?.isVisible != true)
        print("PASS: the native status menu opens today's note under the menu bar and preserves the calendar's browsed day")

        precondition(command("n",45,in:note))
        let todayText = editor()
        appendMarked(todayText,"今日草稿")
        statusMenu.performActionForItem(at:todayItem)
        precondition(note.firstResponder === todayText && todayText.hasMarkedText())
        delegate.showPopover()
        precondition(waitForInterface { delegate.panel.isKeyWindow && !delegate.layoutPending },
                     "The calendar must receive focus before selecting another note day")
        let calendarFrame = delegate.panel.frame
        let room = max(calendarFrame.minX - bounds.minX,bounds.maxX - calendarFrame.maxX)
        if room >= note.frame.width + 10 {
            precondition(!note.frame.intersects(calendarFrame),"Automatically placed notes should make room for the calendar")
        }
        state.noteEditorDate = yesterday
        precondition(waitForInterface { note.isKeyWindow && state.isShowingNote(on:yesterday) })
        state.notePinned = true
        let pinnedFrame = note.frame
        precondition(waitForInterface { note.isKeyWindow && NSApp.keyWindow === note },
                     "Pinning the active note must preserve its keyboard focus after hiding the calendar")
        precondition(command("n",45,in:note))
        appendMarked(editor(),"菜单切日保存在昨天")
        statusMenu.performActionForItem(at:todayItem)
        precondition(waitForInterface { state.isShowingNote(on:today) && note.isKeyWindow })
        let saved = AppState().noteDocument
        precondition(saved.entries(date:state.engine.key(yesterday)).contains { $0.text == "菜单切日保存在昨天" })
        precondition(saved.entries(date:state.engine.key(today)).contains { $0.text == "今日草稿" })
        precondition(!delegate.panel.isVisible && note.frame == pinnedFrame)
        let outside = NSPoint(x:bounds.minX,y:bounds.minY)
        // A click in another window must leave the pinned note open without taking focus back.
        delegate.showPopover()
        precondition(waitForInterface { delegate.panel.isKeyWindow && !delegate.layoutPending })
        let otherWindow = CalendarPanel(contentRect:NSRect(x:40,y:40,width:140,height:80),
                                        styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        otherWindow.makeKeyAndOrderFront(nil)
        precondition(waitForInterface { otherWindow.isKeyWindow })
        delegate.handleOutsideClick(at:outside)
        precondition(waitForInterface {
            !delegate.panel.isVisible && note.isVisible && note.frame == pinnedFrame && otherWindow.isKeyWindow
        },"Outside dismissal must leave the active window in charge of input")
        otherWindow.orderOut(nil)
        print("PASS: dismissing the calendar from another window never takes focus back for a pinned note")
        delegate.handleOutsideClick(at:outside)
        precondition(note.isVisible)
        state.notePinned = false
        delegate.handleOutsideClick(at:outside)
        precondition(!note.isVisible)
        print("PASS: the today action reuses active composition, saves the previous day, and respects pinning and outside dismissal")

        state.noteEditorDate = first
        precondition(waitForInterface {
            note.isVisible && state.isShowingNote(on:first) && state.activeNoteDraft?.editorWindow === note
        })
        let guardedDraft = state.activeNoteDraft!
        let host = note.contentView!
        let invalid = NoteEntry(date:state.engine.key(first),text:"保存失败后保留",dueMinutes:1440,now:first)
        guardedDraft.change { $0.entries.append(invalid) }
        let unsaved = guardedDraft.document
        func checkPreserved(line: UInt = #line) {
            precondition(note.isVisible && note.contentView === host && state.activeNoteDraft === guardedDraft &&
                         state.noteEditorDate == first && state.isShowingNote(on:first) &&
                         guardedDraft.document == unsaved && guardedDraft.undo.canUndo,
                         "A failed save must preserve the window, day, draft and undo history",line:line)
        }
        state.noteEditorDate = second
        checkPreserved()
        state.onNoteClose?()
        checkPreserved()
        precondition(delegate.noteWindow?.windowShouldClose(note) == false)
        checkPreserved()
        delegate.handleOutsideClick(at:outside)
        checkPreserved()
        precondition(delegate.applicationShouldTerminate(NSApp) == .terminateCancel)
        checkPreserved()
        precondition(AppState().noteDocument == saved,"An invalid draft must not replace the last good document")

        var corrected = invalid
        corrected.dueMinutes = 540
        guardedDraft.change { $0.entries[$0.entries.count - 1] = corrected }
        precondition(guardedDraft.save() && AppState().noteDocument.entries.contains(corrected))
        precondition(delegate.applicationShouldTerminate(NSApp) == .terminateNow)
        state.noteEditorDate = second
        precondition(waitForInterface { state.isShowingNote(on:second) && state.activeNoteDraft !== guardedDraft })
        state.onNoteClose?()
        precondition(!note.isVisible)
        print("PASS: failed saves block date changes, close, outside dismissal and termination until the draft is corrected")
    }
    @MainActor static func checkRefraction() throws {
        let panel = CalendarPanel(contentRect:NSRect(x:40,y:40,width:360,height:80),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        let host = NSHostingView(rootView:Text("REFRACTION 0123456789 ABCDEF\n真正的文字镜片折射放大").font(.system(size:20)).foregroundStyle(.black)
            .frame(width:360,height:80,alignment:.topLeading).background(.white).overlay { NoteRefraction(active:true,revision:"fixture") })
        panel.contentView = host; panel.orderFrontRegardless()
        RunLoop.main.run(until:Date().addingTimeInterval(0.1))
        func lenses(_ view: NSView) -> [NoteRefraction.Lens] { (view as? NoteRefraction.Lens).map { [$0] } ?? view.subviews.flatMap { lenses($0) } }
        let lens = lenses(host).first!
        func bitmap() -> NSBitmapImageRep {
            host.layoutSubtreeIfNeeded()
            let bitmap = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
            host.cacheDisplay(in:host.bounds,to:bitmap); return bitmap
        }
        let before = bitmap()
        func move(_ x: CGFloat) {
            let point = lens.convert(NSPoint(x:x,y:12),to:nil)
            lens.mouseMoved(with:NSEvent.mouseEvent(with:.mouseMoved,location:point,modifierFlags:[],timestamp:1,windowNumber:panel.windowNumber,context:nil,eventNumber:1,clickCount:0,pressure:0)!)
            RunLoop.main.run(until:Date().addingTimeInterval(0.15))
        }
        move(80)
        let after = bitmap(), scale = CGFloat(before.pixelsWide) / 360
        var changed = 0, changedOutside = 0
        for y in 0..<before.pixelsHigh { for x in 0..<before.pixelsWide {
            let a = before.colorAt(x:x,y:y)!.usingColorSpace(.deviceRGB)!, b = after.colorAt(x:x,y:y)!.usingColorSpace(.deviceRGB)!
            let delta = abs(a.redComponent-b.redComponent) + abs(a.greenComponent-b.greenComponent) + abs(a.blueComponent-b.blueComponent)
            if delta > 0.12 { changed += 1; if CGFloat(x) > 180 * scale { changedOutside += 1 } }
        } }
        precondition(changed > 30 && changedOutside < 5)
        move(90); precondition(lens.snapshotCount == 1)
        if let path = ProcessInfo.processInfo.environment["CALENDAR_NOTE_TEST_OUTPUT"] {
            let directory = URL(fileURLWithPath:path,isDirectory:true)
            try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
            try before.representation(using:.png,properties:[:])!.write(to:directory.appendingPathComponent("refraction-before.png"))
            try after.representation(using:.png,properties:[:])!.write(to:directory.appendingPathComponent("refraction-after.png"))
        }
        print("PASS: rendered glyphs refract locally (\(changed) changed pixels), outer text stays fixed, one cached texture; GPU render \(String(format:"%.2f",lens.renderMilliseconds)) ms")
        panel.orderOut(nil); panel.contentView = nil
    }
    @MainActor static func checkNoteDisclosure() {
        let suite = "org.calendar.note-disclosure." + UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        let state = AppState(defaults:defaults)
        var document = NoteDocument(); document.entries = [NoteEntry(date:"2026-10-24",text:"不应被导航挤动的正文")]
        precondition(state.saveNotes(document))
        let notesPanel = CalendarPanel(contentRect:NSRect(x:40,y:40,width:470,height:570),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        notesPanel.isReleasedWhenClosed = false
        notesPanel.hidesOnDeactivate = false
        let collapsedHost = NoteHostingView(rootView:NoteEditor(date:state.engine.date(2026,10,24),fitsWindow:true).environmentObject(state))
        notesPanel.contentView = collapsedHost; notesPanel.orderFrontRegardless()
        RunLoop.main.run(until:Date().addingTimeInterval(0.15))
        func noteStrips(_ view: NSView) -> [NoteTabStrip.StripView] {
            (view as? NoteTabStrip.StripView).map { [$0] } ?? view.subviews.flatMap { noteStrips($0) }
        }
        precondition(noteStrips(collapsedHost).isEmpty)
        func rows(_ view: NSView) -> [NoteRowSettings.Area] { (view as? NoteRowSettings.Area).map { [$0] } ?? view.subviews.flatMap { rows($0) } }
        let collapsedRowY = rows(collapsedHost).first!.convert(.zero,to:nil).y
        document.tags += (0..<50).map { NoteTag(name:"类别\($0)") }
        precondition(state.saveNotes(document))
        let expandedNote = NoteHostingView(rootView:NoteEditor(date:state.engine.date(2026,10,24),fitsWindow:true,initiallyExpandedTags:true).environmentObject(state).transaction { $0.animation = nil; $0.disablesAnimations = true })
        expandedNote.sizingOptions = []; notesPanel.contentView = expandedNote
        RunLoop.main.run(until:Date().addingTimeInterval(0.3))
        // Native popovers host their content in a separate window.
        func visibleStrips() -> [NoteTabStrip.StripView] {
            NSApp.windows.filter(\.isVisible).compactMap(\.contentView).flatMap(noteStrips)
        }
        let expandedStrip = visibleStrips().first!
        precondition(expandedStrip.bounds.height > expandedStrip.enclosingScrollView!.contentSize.height)
        precondition(expandedStrip.enclosingScrollView!.bounds.height <= 260)
        precondition(abs(rows(expandedNote).first!.convert(.zero,to:nil).y - collapsedRowY) < 1)
        let many = (0..<14).map { NoteTag(name:"分类\($0)") }
        let frames = NoteTabStrip.frames(tags:many,selected:nil,width:280,wraps:true)
        precondition(frames.allSatisfy { $0.maxX <= 280 } && frames.last!.minY > frames.first!.minY)
        precondition(!rows(expandedNote).first!.configuration!.canCollapse)
        expandedStrip.configuration!.select(state.noteDocument.tags.first!.id)
        RunLoop.main.run(until:Date().addingTimeInterval(0.5))
        if let remaining = visibleStrips().first {
            FileHandle.standardError.write(Data("Tag transition: visible=\(!remaining.isHiddenOrHasHiddenAncestor), frame=\(remaining.convert(remaining.bounds,to:expandedNote)), selected=\(String(describing:remaining.configuration?.selected))\n".utf8))
        }
        precondition(visibleStrips().isEmpty)
        print("PASS: floating tags keep row geometry fixed, wrap within reserved width, select and collapse; single-line notes cannot fold")
        notesPanel.orderOut(nil); notesPanel.contentView = nil
    }
    @MainActor static func checkNoteExport() throws {
        var exported = NoteDocument()
        exported.tags[0].name = String(repeating:"跨页排版验证标签",count:7)
        let longBody = (1...85).map { "\($0). 长文本完整显示与分页验证，**重点内容**、普通文字和换行。" }.joined(separator:"\n")
        exported.entries = [NoteEntry(date:"2026-10-24",text:"# 今天的计划\n\n- 整理需求\n- **确认进度**\n\n> 保持界面简单\n\n" + longBody + "\n\n最后一条正文-END",tagIDs:[exported.tags[0].id,exported.tags[1].id],dueMinutes:1110)]
        let md = NoteExport.markdown(exported,title:"小记导出验证")
        precondition(md.components(separatedBy:"最后一条正文-END").count == 2)
        precondition(md.contains("预计 18:30") && md.contains("**确认进度**"))
        let pdfData = try NoteExport.pdf(exported,title:"小记导出验证")
        let pdf = PDFDocument(data:pdfData)!
        precondition(pdf.pageCount > 1)
        precondition(pdf.string!.contains("最后一条正文-END"))
        for index in 0..<pdf.pageCount {
            precondition(pdf.page(at:index)?.string?.contains("\(index + 1) / \(pdf.pageCount)") == true)
        }
        if let path = ProcessInfo.processInfo.environment["CALENDAR_NOTE_TEST_OUTPUT"] {
            let directory = URL(fileURLWithPath:path,isDirectory:true)
            try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
            try pdfData.write(to:directory.appendingPathComponent("notes-export.pdf"))
            try md.write(to:directory.appendingPathComponent("notes-export.md"),atomically:true,encoding:.utf8)
            for index in [0,pdf.pageCount - 1] {
                let pageImage = pdf.page(at:index)!.thumbnail(of:NSSize(width:595,height:842),for:.mediaBox)
                let png = NSBitmapImageRep(data:pageImage.tiffRepresentation!)!.representation(using:.png,properties:[:])!
                try png.write(to:directory.appendingPathComponent("notes-export-page-\(index + 1).png"))
            }
        }
        print("PASS: text-only Markdown and native multipage PDF export without duplicate records")
    }
    @MainActor static func runChecks(_ app: NSApplication) throws {
        let defaults = UserDefaults.standard
        defer { if let domain = Bundle.main.bundleIdentifier { defaults.removePersistentDomain(forName:domain) } }

        var original = Preferences()
        original.theme = "dark"
        original.zodiac = "text"
        original.clockTemplate = "{HH}:{mm}:{ss}"
        original.favorites = [SavedFormat(name:"自用",template:"{yyyy}年{M}月{d}日")]
        var oldJSON = try JSONSerialization.jsonObject(with:JSONEncoder().encode(original)) as! [String:Any]
        for key in ["boldText","glassStyle","glassTint","notesFollowCalendarDate"] { oldJSON.removeValue(forKey:key) }
        defaults.set(try JSONSerialization.data(withJSONObject:oldJSON),forKey:"preferences.v1")
        // Recreate a v1-only installation even when the handoff process already saved test notes.
        defaults.removeObject(forKey:"notes.v3")
        defaults.removeObject(forKey:"notes.v2")
        defaults.set(["2026-10-24":"保留的小记"],forKey:"notes.v1")

        let delegate = AppDelegate()
        app.delegate = delegate
        launchForChecks(delegate)
        let state = delegate.state
        precondition(state.preferences.theme == "dark" && state.preferences.zodiac == "text")
        precondition(state.preferences.favorites.first?.name == "自用" && !state.usesBoldText)
        precondition(state.preferences.clock && state.preferences.traditional == "ke")
        precondition(state.preferences.clockTemplate == "{HH}:{mm}:{ss}")
        precondition(!state.notesFollowCalendarDate)
        state.preferences.boldText = true
        state.preferences.glassStyle = "regular"
        state.preferences.glassTint = 0.4
        let restored = AppState()
        precondition(restored.usesBoldText && restored.preferences.glassStyle == "regular")
        precondition(restored.preferences.glassTint == 0.4)
        precondition(restored.noteDocument.entries(date:"2026-10-24").first?.text == "保留的小记")
        print("PASS: old settings, favorites and notes survive new preference options")

        precondition(defaults.dictionary(forKey:"notes.v1")?["2026-10-24"] as? String == "保留的小记")
        let legacyID = restored.noteDocument.entries[0].id
        precondition(AppState().noteDocument.entries[0].id == legacyID)
        let tag = restored.noteDocument.tags[0]
        var document = restored.noteDocument
        document.entries.append(NoteEntry(date:"2026-10-25",text:"跨日工作",tagIDs:[tag.id],isCompleted:true))
        precondition(restored.saveNotes(document))
        let reloaded = AppState()
        precondition(reloaded.noteDocument.entries.count == 2)
        precondition(reloaded.noteDocument.entries(date:"2026-10-24").count == 1)
        precondition(reloaded.noteDocument.entries(tagID:tag.id).first?.isCompleted == true)
        precondition(reloaded.noteDocument.entries[0].id == legacyID)
        print("PASS: migration retains v1, stable IDs and structured notes survive restart")

        let draft = NoteDraft()
        draft.document = document
        draft.undo.groupsByEvent = false
        draft.undo.beginUndoGrouping()
        draft.change { $0.entries.removeAll { $0.date == "2026-10-24" } }
        draft.undo.endUndoGrouping()
        precondition(draft.document.entries.count == 1)
        draft.undo.undo()
        precondition(draft.document == document)
        draft.undo.redo()
        precondition(draft.document.entries.count == 1)
        print("PASS: whole-document undo and redo retain other dates")

        var future = document
        future.schemaVersion = 99
        let futureData = try future.encoded()
        defaults.set(futureData,forKey:"notes.v3")
        let protected = AppState()
        precondition(protected.notesReadOnly && !protected.saveNotes(NoteDocument()))
        precondition(defaults.data(forKey:"notes.v3") == futureData)
        defaults.set(try document.encoded(),forKey:"notes.v3")
        let saveKey = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:.command,timestamp:0,
                                      windowNumber:0,context:nil,characters:"s",charactersIgnoringModifiers:"s",
                                      isARepeat:false,keyCode:1)!
        let saveItem = NSApp.mainMenu!.items[1].submenu!.items.first { $0.keyEquivalent == "s" }!
        precondition(!delegate.validateMenuItem(saveItem))
        let undoKey = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:.command,timestamp:0,
                                      windowNumber:0,context:nil,characters:"z",charactersIgnoringModifiers:"z",
                                      isARepeat:false,keyCode:6)!
        print("PASS: future versions remain untouched; native editing shortcuts installed")

        // Exercise native text selection and undo through our own isolated editor window.
        let editorWindow = CalendarPanel(contentRect:NSRect(x:0,y:0,width:476,height:600),
                                    styleMask:[.titled,.nonactivatingPanel],backing:.buffered,defer:false)
        editorWindow.isReleasedWhenClosed = false
        // Match NoteWindowController: switching focus must not hide and dismantle the editor.
        editorWindow.hidesOnDeactivate = false
        let editorHost = NoteHostingView(rootView:NoteEditor(date:state.engine.date(2026,10,24),fitsWindow:true).environmentObject(state))
        editorHost.sizingOptions = []
        editorWindow.contentView = editorHost
        NSApp.activate(ignoringOtherApps:true)
        editorWindow.makeKeyAndOrderFront(nil)
        func textViews(_ view: NSView) -> [NSTextView] {
            (view as? NSTextView).map { [$0] } ?? view.subviews.flatMap(textViews)
        }
        func noteRow(in view: NSView) -> NoteRowSettings.Area? {
            (view as? NoteRowSettings.Area) ?? view.subviews.lazy.compactMap { noteRow(in:$0) }.first
        }
        precondition(waitForInterface { editorWindow.isKeyWindow && noteRow(in:editorHost)?.configuration != nil },
                     "The migrated note row must mount in the key window")
        noteRow(in:editorHost)?.configuration?.edit()
        var mountedEditor: GrowingNoteTextView?
        precondition(waitForInterface {
            mountedEditor = textViews(editorWindow.contentView!).compactMap { $0 as? GrowingNoteTextView }
                .first { $0.string == "保留的小记" }
            return mountedEditor != nil
        },"The migrated note must mount with its saved text")
        let text: NSTextView = mountedEditor!
        precondition(editorWindow.makeFirstResponder(text))
        text.insertText("，追加",replacementRange:NSRange(location:text.string.utf16.count,length:0))
        RunLoop.main.run(until:Date().addingTimeInterval(0.05))
        precondition(text.string == "保留的小记，追加")
        precondition(NSApp.mainMenu!.performKeyEquivalent(with:undoKey))
        RunLoop.main.run(until:Date().addingTimeInterval(0.05))
        precondition(text.string == "保留的小记")
        let selectKey = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:.command,timestamp:0,
                                        windowNumber:editorWindow.windowNumber,context:nil,characters:"a",
                                        charactersIgnoringModifiers:"a",isARepeat:false,keyCode:0)!
        precondition(NSApp.mainMenu!.performKeyEquivalent(with:selectKey))
        precondition(text.selectedRange().length == text.string.utf16.count)
        let redoKey = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[.command,.shift],timestamp:0,
                                      windowNumber:editorWindow.windowNumber,context:nil,characters:"Z",
                                      charactersIgnoringModifiers:"Z",isARepeat:false,keyCode:6)!
        precondition(state.activeNoteDraft?.undo.canRedo == true)
        precondition(NSApp.mainMenu!.performKeyEquivalent(with:redoKey))
        RunLoop.main.run(until:Date().addingTimeInterval(0.05))
        precondition(text.string == "保留的小记，追加")
        RunLoop.main.run(until:Date().addingTimeInterval(0.55))
        precondition(state.noteDocument.entries(date:"2026-10-24").first?.text == "保留的小记，追加")
        precondition(AppState().noteDocument.entries(date:"2026-10-24").first?.text == "保留的小记，追加")
        let reload = Process(); reload.executableURL = Bundle.main.executableURL
        reload.arguments = ["--verify-autosave"]
        try reload.run(); reload.waitUntilExit(); precondition(reload.terminationStatus == 0)
        precondition(NSApp.mainMenu!.performKeyEquivalent(with:saveKey))
        precondition(editorWindow.isVisible)
        precondition(text.string == "保留的小记，追加")
        precondition(text.enclosingScrollView?.documentView !== text)
        precondition(!text.isHorizontallyResizable)

        let beforeFormatting = text.string
        func markdownKey(_ key: String,_ code: UInt16 = 0) {
            let event = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:.command,timestamp:0,
                                        windowNumber:editorWindow.windowNumber,context:nil,characters:key,
                                        charactersIgnoringModifiers:key,isARepeat:false,keyCode:code)!
            precondition(text.performKeyEquivalent(with:event))
        }
        text.setSelectedRange((text.string as NSString).range(of:"保留"))
        markdownKey("b"); precondition(text.string.hasPrefix("**保留**"))
        markdownKey("u"); precondition(text.string.hasPrefix("**<u>保留</u>**"))
        let formatted = NoteMarkdown.inline(text.string)
        precondition(String(formatted.characters) == beforeFormatting)
        precondition(formatted.runs.contains { $0.underlineStyle != nil && $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true })
        let pdfInline = NoteMarkdown.attributedInline(text.string,font:.systemFont(ofSize:12))
        precondition((pdfInline.attribute(.underlineStyle,at:0,effectiveRange:nil) as? Int) == NSUnderlineStyle.single.rawValue)
        markdownKey("u"); markdownKey("b"); precondition(text.string == beforeFormatting)
        for key in ["i","e"] {
            text.setSelectedRange((text.string as NSString).range(of:"保留"))
            markdownKey(key); markdownKey(key); precondition(text.string == beforeFormatting)
        }
        text.setSelectedRange(NSRange(location:0,length:0))
        markdownKey("1"); precondition(text.string == "# " + beforeFormatting)
        markdownKey("2"); precondition(text.string == "## " + beforeFormatting)
        markdownKey("2"); precondition(text.string == beforeFormatting)
        precondition(String(NoteMarkdown.inline("`<u>literal</u>`").characters) == "<u>literal</u>")
        print("PASS: native heading/bold/italic/underline/code shortcuts, toggles and PDF underline")

        let longEdit = "\n" + (1...22).map { "\($0). 不裁切的长正文，继续书写并完整显示。" }.joined(separator:"\n")
        text.insertText(longEdit,replacementRange:NSRange(location:text.string.utf16.count,length:0))
        RunLoop.main.run(until:Date().addingTimeInterval(0.12))
        precondition(text.bounds.height > 350,"Long text height: \(text.bounds.height)")
        precondition(text.string.hasSuffix("22. 不裁切的长正文，继续书写并完整显示。"))
        editorWindow.makeKeyAndOrderFront(nil)
        precondition(editorWindow.makeFirstResponder(text))
        precondition(waitForInterface { editorWindow.isKeyWindow && NSApp.keyWindow === editorWindow && editorWindow.firstResponder === text },
                     "The editor must have keyboard focus before starting composition")
        let composition = "\n输入法完成"
        let expectedBody = text.string + composition
        text.setSelectedRange(NSRange(location:text.string.utf16.count,length:0))
        text.setMarkedText(composition,selectedRange:NSRange(location:composition.utf16.count,length:0),
                           replacementRange:NSRange(location:NSNotFound,length:0))
        precondition(text.hasMarkedText() && text.string == expectedBody,"Composition must be appended before clicking away")
        let outside = NSPoint(x:24,y:editorWindow.contentView!.bounds.height - 48)
        let clickDown = NSEvent.mouseEvent(with:.leftMouseDown,location:outside,modifierFlags:[],timestamp:0,
                                          windowNumber:editorWindow.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
        let clickUp = NSEvent.mouseEvent(with:.leftMouseUp,location:outside,modifierFlags:[],timestamp:0.01,
                                        windowNumber:editorWindow.windowNumber,context:nil,eventNumber:2,clickCount:1,pressure:0)!
        // Keep the matching release available if AppKit starts tracking on mouse-down.
        app.postEvent(clickUp,atStart:true)
        app.sendEvent(clickDown)
        precondition(!text.hasMarkedText() && text.string == expectedBody &&
                     state.activeNoteDraft?.document.entries.first?.text == expectedBody,
                     "The outside mouse-down must commit the complete composition before focus changes")
        precondition(waitForInterface {
            !textViews(editorWindow.contentView!).contains(where:{ $0 === text })
        },"Clicking the header must finish editing; responder=\(String(describing:editorWindow.firstResponder)), hit=\(String(describing:editorWindow.contentView!.hitTest(editorWindow.contentView!.convert(outside,from:nil)))), marked=\(text.hasMarkedText())")
        precondition(state.noteDocument.entries.first?.text == expectedBody,
                     "Click-away must preserve the full body; view=\(text.string == expectedBody), draft=\(state.activeNoteDraft?.document.entries.first?.text == expectedBody)")
        let countBeforeAdd = state.noteDocument.entries.count
        let addKey = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:.command,timestamp:0,
                                     windowNumber:editorWindow.windowNumber,context:nil,characters:"n",
                                     charactersIgnoringModifiers:"n",isARepeat:false,keyCode:45)!
        precondition(NSApp.mainMenu!.performKeyEquivalent(with:addKey))
        precondition(waitForInterface {
            textViews(editorWindow.contentView!).contains(where:{ $0.string.isEmpty && !$0.isFieldEditor && editorWindow.firstResponder === $0 })
        },"Command-N must focus an empty editor; windowVisible=\(editorWindow.isVisible), addCallback=\(state.onNoteAdd != nil)")
        editorWindow.close(); editorWindow.contentView = nil
        RunLoop.main.run(until:Date().addingTimeInterval(0.05))
        precondition(AppState().noteDocument.entries(date:"2026-10-24").first?.text == expectedBody)
        precondition(AppState().noteDocument.entries.count == countBeforeAdd)
        RunLoop.main.run(until:Date().addingTimeInterval(0.05))
        print("PASS: native typing, IME commit, click-away editing, autosave and Command-S without dismissal")

        var clean = NoteDocument()
        let blank = NoteEntry(date:"2026-10-24")
        let taggedBlank = NoteEntry(date:"2026-10-24",tagIDs:[clean.tags[0].id])
        clean.entries = [blank,taggedBlank]
        precondition(clean.cleaned().entries.map(\.id) == [taggedBlank.id])
        let untimedA = NoteEntry(date:"2026-10-24",text:"先追加"), untimedB = NoteEntry(date:"2026-10-24",text:"后追加")
        let late = NoteEntry(date:"2026-10-24",text:"晚上",dueMinutes:1080), early = NoteEntry(date:"2026-10-24",text:"上午",dueMinutes:540)
        clean.entries = [untimedA,late,untimedB,early]
        precondition(clean.displayEntries().map(\.id) == [early.id,late.id,untimedA.id,untimedB.id])
        precondition(!NoteSwipe.shouldConfirmDelete(-75) && NoteSwipe.shouldConfirmDelete(-76))
        var selectedColor: String?
        let colorControl = NoteTagContextMenu(tag:clean.tags[0],rename:{},remove:{},setColor:{ selectedColor = $0 })
        let colorCoordinator = colorControl.makeCoordinator()
        let nativeMenu = colorCoordinator.menu()
        let colorMenu = nativeMenu.items[1].submenu!
        precondition(colorMenu.items.allSatisfy { $0.image != nil && !$0.image!.isTemplate })
        let swatch = NSBitmapImageRep(data:colorMenu.items[0].image!.tiffRepresentation!)!
        let pixel = swatch.colorAt(x:7,y:7)!.usingColorSpace(.deviceRGB)!
        precondition(pixel.blueComponent > pixel.redComponent)
        colorMenu.performActionForItem(at:1)
        precondition(selectedColor == "green")
        print("PASS: empty-draft cleanup, stable deadline ordering, swipe threshold and real-color native menu")

        let tabWindow = CalendarPanel(contentRect:NSRect(x:0,y:0,width:420,height:40),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        tabWindow.isReleasedWhenClosed = false
        tabWindow.hidesOnDeactivate = false
        let strip = NoteTabStrip.StripView(frame:NSRect(x:0,y:0,width:420,height:32))
        var orderedTabs = NoteDocument()
        let movingID = orderedTabs.tags[0].id
        strip.configure(NoteTabStrip(tags:orderedTabs.tags,selected:nil,accent:.systemBlue,mode:"jelly",select:{ _ in },move:{ source,target in orderedTabs.moveTag(source,over:target) },context:{ _ in NSMenu() }),viewport:420)
        tabWindow.contentView = strip; tabWindow.orderFrontRegardless()
        let tabViews = strip.subviews.compactMap { $0 as? NoteTabStrip.StripView.TabView }
        let sourceTab = tabViews.first { $0.id == movingID }!, targetTab = tabViews.filter { $0.id != nil }.max { $0.frame.midX < $1.frame.midX }!
        func tabEvent(_ type: NSEvent.EventType,_ point: NSPoint,_ time: TimeInterval) -> NSEvent {
            NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:time,windowNumber:tabWindow.windowNumber,
                               context:nil,eventNumber:10,clickCount:1,pressure:1)!
        }
        let sourcePoint = strip.convert(NSPoint(x:sourceTab.frame.midX,y:16),to:nil)
        let targetPoint = strip.convert(NSPoint(x:targetTab.frame.midX,y:16),to:nil)
        // Clear synthetic click-away events left by the previous isolated editor check.
        while app.nextEvent(matching:[.leftMouseDragged,.leftMouseUp],until:.distantPast,inMode:.default,dequeue:true) != nil {}
        app.postEvent(tabEvent(.leftMouseDragged,targetPoint,1.4),atStart:false)
        app.postEvent(tabEvent(.leftMouseUp,targetPoint,1.5),atStart:false)
        sourceTab.mouseDown(with:tabEvent(.leftMouseDown,sourcePoint,1))
        precondition(orderedTabs.tags.last?.id == movingID)
        tabWindow.close()
        let probeWindow = CalendarPanel(contentRect:NSRect(x:0,y:0,width:380,height:180),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        probeWindow.isReleasedWhenClosed = false
        probeWindow.hidesOnDeactivate = false
        let mode = NoteProbeMode()
        let probe = NSHostingView(rootView:NoteRowProbe(mode:mode,entry:NoteEntry(date:"2026-10-24",text:"普通小记首行\n第二行保持相同高度")).environmentObject(state))
        probeWindow.contentView = probe; probeWindow.orderFrontRegardless()
        RunLoop.main.run(until:Date().addingTimeInterval(0.1))
        let readingSize = probe.fittingSize
        mode.editing = true
        RunLoop.main.run(until:Date().addingTimeInterval(0.15))
        let editingSize = probe.fittingSize
        if abs(readingSize.height - editingSize.height) > 1 { FileHandle.standardError.write(Data("Row focus size: read=\(readingSize), edit=\(editingSize)\n".utf8)) }
        precondition(abs(readingSize.height - editingSize.height) <= 1)
        let fullWidth = textViews(probe).first { !$0.isFieldEditor }!.bounds.width
        state.noteSimpleDisplay = true
        RunLoop.main.run(until:Date().addingTimeInterval(0.1))
        precondition(AppState().noteSimpleDisplay)
        precondition(textViews(probe).first { !$0.isFieldEditor }!.bounds.width > fullWidth + 20)
        state.noteSimpleDisplay = false
        probeWindow.close(); probeWindow.contentView = nil
        let pale = NoteProgressTint.rgb(0), orange = NoteProgressTint.rgb(0.65), red = NoteProgressTint.rgb(1)
        precondition(orange.red > orange.blue && red.red > red.green * 2 && pale.blue > pale.red)
        print("PASS: native long-press reorder, focus geometry, saved simple mode with wider text and deadline colors")

        delegate.showPopover()
        state.noteEditorDate = state.engine.date(2026,10,24)
        RunLoop.main.run(until:Date().addingTimeInterval(0.1))
        let notesPanel = delegate.noteWindow!.panel
        precondition(notesPanel.isVisible && notesPanel.styleMask.contains(.resizable))
        precondition(delegate.noteWindow!.anchorPanel?.isVisible == true)
        let originalOffset = notesPanel.frame.minX - delegate.panel.frame.minX
        delegate.showSettings()
        if let screen = delegate.panel.screen {
            let room = max(delegate.panel.frame.minX - screen.visibleFrame.minX,screen.visibleFrame.maxX - delegate.panel.frame.maxX)
            if room >= notesPanel.frame.width + 22 {
                precondition(waitForInterface { !notesPanel.frame.intersects(delegate.panel.frame) },
                             "An automatically placed note must leave the expanded settings reachable")
            }
        }
        delegate.toggleSettings()
        precondition(waitForInterface {
            let offset = notesPanel.frame.minX - delegate.panel.frame.minX
            return !state.settingsPresented && !delegate.layoutPending && abs(offset - originalOffset) <= 1
        },"Closing settings must restore the note beside the calendar. Calendar \(delegate.panel.frame), note \(notesPanel.frame), original offset \(originalOffset)")
        let initialCalendarFrame = delegate.panel.frame
        let initialNoteFrame = notesPanel.frame
        let shift: CGFloat = initialNoteFrame.midX < initialCalendarFrame.midX ? -72 : 72
        let shiftedCalendarFrame = initialCalendarFrame.offsetBy(dx:shift,dy:0)
        func placeCalendar(_ frame: NSRect) {
            // Mirror layoutPanel's programmatic placement before the status item can re-anchor it.
            delegate.panel.setFrame(frame,display:true)
            delegate.noteWindow!.calendarFrameChanged(delegate.panel)
        }
        placeCalendar(shiftedCalendarFrame)
        let calendar = delegate.panel.frame, note = notesPanel.frame
        let gap = max(note.minX - calendar.maxX,calendar.minX - note.maxX)
        precondition(abs(calendar.minX - initialCalendarFrame.minX) > 32 && abs(gap - 10) < 2 &&
                     note.origin != initialNoteFrame.origin && delegate.noteWindow!.anchorPanel?.isVisible == true,
                     "Automatic placement: calendar \(initialCalendarFrame) → \(calendar), note \(initialNoteFrame) → \(note)")
        placeCalendar(initialCalendarFrame)
        precondition(notesPanel.frame == initialNoteFrame)
        let originalNoteFrame = notesPanel.frame
        notesPanel.setFrameOrigin(delegate.panel.frame.origin)
        delegate.noteWindow!.updateAnchor(near:delegate.panel)
        precondition(delegate.noteWindow!.anchorPanel?.isVisible == false,"The arrow must stay hidden while the windows overlap")
        let manualNoteFrame = notesPanel.frame
        RunLoop.main.run(until:Date().addingTimeInterval(0.05))
        placeCalendar(shiftedCalendarFrame)
        precondition(notesPanel.frame == manualNoteFrame,"Calendar movement must respect a manually placed note")
        placeCalendar(initialCalendarFrame)
        notesPanel.setFrame(originalNoteFrame,display:true)
        delegate.noteWindow!.updateAnchor(near:delegate.panel)
        precondition(waitForInterface { delegate.noteWindow!.anchorPanel?.isVisible == true },
                     "Restoring adjacent windows must restore their arrow. Calendar \(delegate.panel.frame), note \(notesPanel.frame), expected \(initialCalendarFrame) and \(originalNoteFrame)")
        state.preferences.theme = "light"
        precondition(waitForInterface {
            notesPanel.effectiveAppearance.bestMatch(from:[.aqua,.darkAqua]) == .aqua &&
                delegate.noteWindow!.anchorPanel?.effectiveAppearance.bestMatch(from:[.aqua,.darkAqua]) == .aqua
        },"The open note window and its arrow must adopt the same theme")
        state.preferences.theme = "dark"
        state.toggleNoteEditor(state.engine.date(2026,10,24)); precondition(!notesPanel.isVisible)
        state.toggleNoteEditor(state.engine.date(2026,10,24)); precondition(notesPanel.isVisible)
        if let path = ProcessInfo.processInfo.environment["CALENDAR_NOTE_TEST_OUTPUT"], let view = notesPanel.contentView {
            let directory = URL(fileURLWithPath:path,isDirectory:true)
            try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
            view.layoutSubtreeIfNeeded()
            if let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds) {
                view.cacheDisplay(in:view.bounds,to:bitmap)
                try bitmap.representation(using:.png,properties:[:])?.write(to:directory.appendingPathComponent("notes-native-window.png"))
            }
        }
        let savePanel = NSSavePanel()
        AppFileDialog.prepare(savePanel,near:notesPanel)
        precondition(savePanel.level.rawValue > notesPanel.level.rawValue)
        let visibleScreen = notesPanel.screen!.visibleFrame
        precondition(abs(savePanel.frame.midX - visibleScreen.midX) < 2)
        precondition(abs(savePanel.frame.midY - visibleScreen.midY) < 2)
        var wrappingDocument = state.noteDocument
        wrappingDocument.entries[0].text = String(repeating:"窗口缩放时，正文应该按照当前宽度实时重新换行。",count:24)
        precondition(state.saveNotes(wrappingDocument))
        let adaptive = NoteHostingView(rootView:NoteEditor(date:state.engine.date(2026,10,24),initialEditingID:state.noteDocument.entries.first?.id,fitsWindow:true).environmentObject(state))
        adaptive.sizingOptions = []; notesPanel.contentView = adaptive
        notesPanel.setContentSize(NSSize(width:380,height:650))
        RunLoop.main.run(until:Date().addingTimeInterval(0.15))
        let narrowEditor = textViews(adaptive).first { !$0.isFieldEditor }!
        let narrowHeight = narrowEditor.bounds.height
        let narrowWidth = narrowEditor.bounds.width
        notesPanel.setContentSize(NSSize(width:620,height:650))
        RunLoop.main.run(until:Date().addingTimeInterval(0.15))
        let wideEditor = textViews(adaptive).first { !$0.isFieldEditor }!
        precondition(wideEditor.bounds.width > narrowWidth)
        if wideEditor.bounds.height >= narrowHeight {
            FileHandle.standardError.write(Data("Resize layout: narrow=\(narrowWidth)x\(narrowHeight), wide=\(wideEditor.bounds.size), host=\(adaptive.bounds.size)\n".utf8))
        }
        precondition(wideEditor.bounds.height < narrowHeight)
        precondition(abs(AppState().noteEditorSize.width - 620) < 1)
        precondition(abs(AppState().noteEditorSize.height - 650) < 1)
        state.notePinned = true
        precondition(!delegate.panel.isVisible && notesPanel.isVisible && delegate.noteWindow!.anchorPanel?.isVisible == false)
        delegate.showPopover()
        // Resizing can overlap the calendar. Place the pinned note beside it again before checking the arrow.
        notesPanel.setFrame(originalNoteFrame,display:true)
        delegate.noteWindow!.updateAnchor(near:delegate.panel)
        precondition(delegate.noteWindow!.anchorPanel?.isVisible == true)
        let pinnedOrigin = notesPanel.frame.origin
        notesPanel.setFrameOrigin(NSPoint(x:pinnedOrigin.x + 10,y:pinnedOrigin.y - 8))
        RunLoop.main.run(until:Date().addingTimeInterval(0.05))
        precondition(AppState().notePinned && AppState().noteWindowOrigin == notesPanel.frame.origin)
        delegate.hidePanel()
        precondition(!delegate.panel.isVisible && notesPanel.isVisible && state.noteEditorDate != nil)
        precondition(notesPanel.frame.origin == state.noteWindowOrigin)
        state.onNoteResetSize?()
        precondition(state.noteEditorSize == AppState.defaultNoteEditorSize)
        state.onNoteClose?()
        precondition(!notesPanel.isVisible)
        state.notePinned = false
        print("PASS: adaptive live layout, saved size/position, independent pinning and explicit close")
        print("PASS: automatically placed notes move with the calendar and manually placed notes stay put")

        let storageSuite = "org.menubar-calendar.notes-migration.\(UUID())"
        let migrationDefaults = UserDefaults(suiteName:storageSuite)!
        defer { migrationDefaults.removePersistentDomain(forName:storageSuite) }
        var v2Object = try JSONSerialization.jsonObject(with:document.encoded()) as! [String:Any]
        v2Object["schemaVersion"] = 2
        v2Object["tags"] = (v2Object["tags"] as! [[String:Any]]).map { row in var copy = row; copy.removeValue(forKey:"color"); return copy }
        let v2Data = try JSONSerialization.data(withJSONObject:v2Object)
        migrationDefaults.set(v2Data,forKey:"notes.v2")
        let migrated = AppState(defaults:migrationDefaults)
        precondition(!migrated.notesReadOnly && migrated.noteDocument.schemaVersion == 3)
        precondition(migrated.noteDocument.entries.map(\.id) == document.entries.map(\.id))
        precondition(migrationDefaults.data(forKey:"notes.v2") == v2Data)
        precondition(migrationDefaults.data(forKey:"notes.v3") != nil)
        var categories = migrated.noteDocument
        let first = categories.tags[0].id, second = categories.tags[1].id
        categories.entries[0].tagIDs = [first]
        categories.removeTag(first,transferringTo:second)
        precondition(categories.entries[0].tagIDs == [second] && categories.entries[0].text == document.entries[0].text)
        categories.removeTag(second)
        precondition(categories.entries[0].tagIDs.isEmpty && categories.entries.count == document.entries.count)
        var ordered = NoteDocument()
        let moved = ordered.tags.last!.id, target = ordered.tags.first!.id
        ordered.moveTag(moved,over:target)
        precondition(ordered.tags.first?.id == moved)
        ordered.moveTag(moved,over:ordered.tags.last!.id)
        precondition(ordered.tags.last?.id == moved)
        let e = state.engine
        let timed = NoteEntry(date:"2026-10-24",text:"进度",dueMinutes:18 * 60,now:e.date(2026,10,24,hour:9))
        let halfway = NoteDocument.timeProgress(for:timed,now:e.date(2026,10,24,hour:13,minute:30),engine:e)!
        precondition(abs(halfway - 0.5) < 0.001)
        precondition(NoteDocument.timeProgress(for:timed,now:e.date(2026,10,25),engine:e) == nil)
        precondition(NoteDocument.timeProgress(for:timed,now:e.date(2026,10,24,hour:20),engine:e) == 1)
        let previousDayStart = NoteEntry(date:"2026-10-24",text:"提前添加",dueMinutes:18 * 60,now:e.date(2026,10,23,hour:12))
        precondition(abs(NoteDocument.timeProgress(for:previousDayStart,now:e.date(2026,10,24,hour:9),engine:e)! - 0.7) < 0.001)
        var ranged = NoteDocument()
        let work = ranged.tags[0].id, life = ranged.tags[1].id
        let both = NoteEntry(date:"2026-10-24",text:"同时属于两个标签",tagIDs:[work,life])
        let free = NoteEntry(date:"2026-10-25",text:"未归类")
        ranged.entries = [NoteEntry(date:"2026-10-23",text:"范围之前",tagIDs:[work]),both,free,
                          NoteEntry(date:"2026-10-26",text:"范围之后",tagIDs:[life])]
        precondition(ranged.exportEntries(from:"2026-10-24",through:"2026-10-25",tagIDs:[work,life],includeUntagged:true).map(\.id) == [both.id,free.id])
        precondition(ranged.exportEntries(from:"2026-10-24",through:"2026-10-25",tagIDs:[work,life],includeUntagged:false).map(\.id) == [both.id])
        precondition(ranged.exportEntries(tagIDs:[],includeUntagged:true).map(\.id) == [free.id])
        print("PASS: progress uses actual addition time; inclusive date range, multi-tag union and deduplication")
        let cleanDraft = NoteDraft(); cleanDraft.begin(migrated)
        var newer = migrated.noteDocument
        newer.entries.append(NoteEntry(date:"2026-10-24",text:"其他入口的新内容"))
        precondition(migrated.saveNotes(newer))
        cleanDraft.flush()
        precondition(migrated.noteDocument.entries.last?.text == "其他入口的新内容")
        print("PASS: v2 migration backup, tag transfer/removal/reordering, progress and clean-session safety")

        try checkNoteExport()

        guard let rect = delegate.statusItemFrame else { fatalError("Missing native status item") }
        let menuPoint = NSPoint(x:rect.midX,y:rect.midY)
        let localScreen = delegate.panel.screen ?? NSScreen.main
        if let localScreen {
            print("DISPLAY: frame=\(localScreen.frame), visible=\(localScreen.visibleFrame), scale=\(localScreen.backingScaleFactor), safeTop=\(localScreen.safeAreaInsets.top)")
        }
        let menuItem = delegate.statusItem
        delegate.statusItem = nil
        delegate.showPopover()
        precondition(delegate.panel.isVisible && (delegate.panel.screen?.visibleFrame.contains(delegate.panel.frame) == true),
                     "Opening without a menu-bar anchor must use a visible screen")
        delegate.statusItem = menuItem
        delegate.hidePanel()
        for _ in 0..<6 {
            delegate.statusClicked()
            precondition(delegate.panel.isVisible && state.calendarVisible)
            state.settingsPresented = true
            delegate.handleOutsideClick(at:menuPoint)
            precondition(delegate.panel.isVisible && state.settingsPresented)
            delegate.statusClicked()
            precondition(!delegate.panel.isVisible && !state.calendarVisible && !state.settingsPresented)
        }
        print("PASS: menu mouse-down does not preempt mouse-up; repeated clicks toggle and close settings")
        delegate.showPopover()
        delegate.handleOutsideClick(at:NSPoint(x:rect.minX - 20,y:rect.minY - 20))
        precondition(!delegate.panel.isVisible)
        delegate.showPopover()
        state.pinned = true
        delegate.handleOutsideClick(at:NSPoint(x:rect.minX - 20,y:rect.minY - 20))
        precondition(delegate.panel.isVisible)
        delegate.statusClicked()
        precondition(!delegate.panel.isVisible)
        print("PASS: outside clicks close unpinned panels; explicit menu click closes pinned panels")

        state.openSettings(tab:"formats",target:"copy")
        precondition(delegate.panel.isVisible && state.settingsPresented)
        precondition(state.settingsTab == "formats" && state.formatTarget == "copy")
        state.openSettings(tab:"updates")
        precondition(delegate.panel.isVisible && state.settingsPresented && state.settingsTab == "updates")
        print("PASS: direct settings destinations preserve the calendar and settings panel")
        delegate.hidePanel()
        let originalTemplate = state.preferences.menuTemplate
        state.preferences.menuTemplate = "{HH}:{mm}"
        precondition(delegate.timer?.timeInterval == 60 && (delegate.timer?.fireDate.timeIntervalSince1970 ?? 1).truncatingRemainder(dividingBy:60) == 0)
        delegate.showPopover()
        precondition(delegate.timer?.timeInterval == 1)
        delegate.hidePanel()
        precondition(delegate.timer?.timeInterval == 60)
        state.preferences.menuTemplate = "{HH}:{mm}:{ss}"
        precondition(delegate.timer?.timeInterval == 1)
        state.preferences.menuTemplate = originalTemplate
        print("PASS: the hidden minute-format menu timer aligns to minute boundaries and switches cadence at runtime")
        delegate.applicationWillTerminate(Notification(name:NSApplication.willTerminateNotification))
        NSStatusBar.system.removeStatusItem(delegate.statusItem)
    }
}
