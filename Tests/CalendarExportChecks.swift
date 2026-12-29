import AppKit
import SwiftUI
import CalendarCore

extension InteractionChecks {
    @MainActor static func checkCalendarExport() throws {
        let suite = "org.calendar.file-checks." + UUID().uuidString
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite,isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let defaults = UserDefaults(suiteName:suite)!, clipboard = NSPasteboard.withUniqueName()
        defer {
            defaults.removePersistentDomain(forName:suite)
            clipboard.releaseGlobally()
            try? FileManager.default.removeItem(at:folder)
        }
        let state = AppState(defaults:defaults,pasteboard:clipboard), e = state.engine
        let panel = CalendarPanel(contentRect:NSRect(x:40,y:40,width:356,height:396),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        defer { panel.orderOut(nil); panel.contentView = nil }
        func show<Content: View>(_ view: Content,width: CGFloat,height: CGFloat,dark: Bool = false) {
            let host = NSHostingView(rootView:view.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
                .background(.background).environmentObject(state).environment(\.accessibilityEnabled,true)
                .environment(\.colorScheme,dark ? .dark : .light).transaction { $0.disablesAnimations = true })
            host.sizingOptions = []
            panel.contentView = host
            panel.setContentSize(NSSize(width:width,height:height))
            panel.makeKeyAndOrderFront(nil)
        }
        func click(_ label: String) { precondition(press(button(label)),"Press \(label)") }
        let realDestination = state.calendarExportDestination
        var names: [String] = []
        state.calendarExportDestination = { dialog in
            let name = dialog.nameFieldStringValue
            precondition(!dialog.isExtensionHidden && dialog.canCreateDirectories && dialog.allowedContentTypes.first?.preferredFilenameExtension == "ics")
            names.append(name)
            return folder.appendingPathComponent(name)
        }
        func save(_ title: String,count: Int,contains expected: String,line: UInt = #line) throws {
            let next = names.count+1
            let before = clipboard.changeCount
            click("导出" + title + "日历文件")
            precondition(names.count == next && names.last == title + ".ics","Wrong file \(names)",line:line)
            let text = try String(contentsOf:folder.appendingPathComponent(title + ".ics"),encoding:.utf8)
            precondition(text.contains(expected) && text.components(separatedBy:"BEGIN:VEVENT").count == count + 1,line:line)
            precondition(state.toast == "已导出 \(count) 个日程" && clipboard.changeCount == before,line:line)
        }
        let winter = e.date(2027,1,12)
        state.select(winter)
        let originalMonth = state.month
        var jumped = false
        show(CalendarSeasonOverview(kind:.winterNine,reference:winter) { _ in jumped = true },width:356,height:398)
        try save("2026年冬至起数九",count:9,contains:"DTSTART;VALUE=DATE:20261231\r\nDTEND;VALUE=DATE:20270109")
        capture("calendar-file-winter",in:panel)
        click("上一年时令")
        try save("2025年冬至起数九",count:9,contains:"UID:winter-nine-2025-1@")
        capture("calendar-file-prev",in:panel)
        click("回到所选数九年度")
        click("时令，三伏")
        click("上一年时令")
        try save("2026年三伏",count:3,contains:"中伏共 20 天")
        click("复制全部三伏")
        precondition(clipboard.string(forType:.string)?.contains("2026-08-13") == true && !jumped)
        print("PASS: exporting winter from January uses its solstice year, changing years and seasons exports exactly the visible periods")

        show(CalendarTermOverview(reference:winter) { _ in jumped = true },width:368,height:460,dark:true)
        click("下一年节气")
        try save("2028年二十四节气",count:24,contains:"交节时刻约为北京时间")
        capture("calendar-file-terms",in:panel)
        click("复制全年节气")
        precondition(clipboard.string(forType:.string)?.hasPrefix("2028 年二十四节气") == true && !jumped)
        print("PASS: all 24 terms reflect the browsed year and exporting leaves the existing copy action intact")

        show(CalendarHolidayOverview(year:2026) { _ in jumped = true },width:356,height:516)
        try save("2026年假期与补班",count:13,contains:"DTEND;VALUE=DATE:20261008\r\nSUMMARY:休 · 国庆节")
        capture("calendar-file-holidays",in:panel)
        click("回到所选假期年度")
        try save("2027年假期与补班",count:12,contains:"DTSTART;VALUE=DATE:20270205\r\nDTEND;VALUE=DATE:20270214")
        capture("calendar-file-2027",in:panel)
        click("下一年假期")
        let empty = button("导出2028年假期与补班日历文件")
        precondition((empty as AnyObject).isAccessibilityEnabled?() == false)
        state.saveCalendar(.holidays(year:2028,periods:[]))
        precondition(names.count == 6 && state.selected == winter && state.month == originalMonth && !jumped)
        print("PASS: missing schedules have no export action, browsing and saving leave the selected date and month unchanged")

        click("上一年假期")
        let original = try Data(contentsOf:folder.appendingPathComponent(names.last!))
        state.calendarExportDestination = { _ in folder }
        click("导出2027年假期与补班日历文件")
        precondition(state.toast?.contains("日历文件未保存") == true)
        let after = try Data(contentsOf:folder.appendingPathComponent(names.last!))
        precondition(original == after)
        print("PASS: write errors are visible and leave earlier calendar files intact")

        state.toast = nil
        func cancelDialog(_ action: () -> Void,line: UInt = #line) {
            var observed: [Int] = []
            let timer = Timer(timeInterval:0.2,repeats:true) { timer in
                MainActor.assumeIsolated {
                    guard AppFileDialog.isPresenting, let dialog = NSApp.modalWindow as? NSSavePanel else { return }
                    observed.append(dialog.level.rawValue)
                    guard observed.count >= 3 else { return }
                    dialog.cancel(nil)
                    timer.invalidate()
                }
            }
            RunLoop.main.add(timer,forMode:.modalPanel)
            defer { timer.invalidate() }
            action()
            precondition(observed.count == 3 && observed.allSatisfy { $0 > NSWindow.Level.statusBar.rawValue } && !AppFileDialog.isPresenting,
                         "Expected an active file dialog above the calendar, observed \(observed)",line:line)
        }
        panel.level = .statusBar
        state.calendarExportDestination = { savePanel in
            savePanel.directoryURL = folder
            return realDestination(savePanel)
        }
        cancelDialog { click("导出2027年假期与补班日历文件") }
        let cancelled = try Data(contentsOf:folder.appendingPathComponent(names.last!))
        precondition(state.toast == nil && original == cancelled)
        precondition(state.selected == winter && state.month == originalMonth && !jumped)
        print("PASS: cancelling the native save dialog above the panel leaves the file and selection intact")

        let notes = state.noteDocument
        cancelDialog { state.exportNotes() }
        cancelDialog {
            let open = NSOpenPanel()
            open.directoryURL = folder
            let response = AppFileDialog.run(open,near:panel)
            precondition(response == .cancel)
        }
        precondition(state.noteDocument == notes && state.toast == nil)
        print("PASS: note backup and open dialogs retain their level during runModal and return without writing on cancel")

        let current = state.selected
        state.calendarExportDestination = { dialog in
            let name = dialog.nameFieldStringValue
            names.append(name)
            return folder.appendingPathComponent(name)
        }
        show(CalendarDateDetails(),width:390,height:300)
        precondition(waitForInterface {
            NSApp.modalWindow == nil && panel.isKeyWindow &&
                !NSApp.windows.contains { $0 is NSSavePanel && $0.isVisible } && lookup("三九第4天") != nil
        },"The calendar needs focus back after closing the file dialog")
        click("三九第4天")
        precondition(waitForInterface { state.calendarDetail == .seasons && lookup("复制全部数九") != nil },
                     "The season popover should open after the file dialog, key=\(panel.isKeyWindow)")
        try save("2026年冬至起数九",count:9,contains:"SUMMARY:三九")
        precondition(waitForInterface { state.calendarDetail == nil && lookup("复制全部数九") == nil && state.selected == current })
        print("PASS: exporting through the actual season popover dismisses it and preserves the selected date")
    }
}
