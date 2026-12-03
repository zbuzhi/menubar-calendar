import AppKit
import SwiftUI

@MainActor func checkCalendarCopies() {
    let suite = "org.calendar.copy-checks." + UUID().uuidString
    let defaults = UserDefaults(suiteName:suite)!
    let pasteboard = NSPasteboard.withUniqueName()
    defer { defaults.removePersistentDomain(forName:suite); pasteboard.releaseGlobally() }
    let state = AppState(defaults:defaults,pasteboard:pasteboard)
    let panel = CalendarPanel(contentRect:NSRect(x:40,y:40,width:350,height:230),styleMask:[.borderless],backing:.buffered,defer:false)
    panel.isReleasedWhenClosed = false
    defer { panel.orderOut(nil); panel.contentView = nil }

    let selected = state.engine.date(2026,11,11)
    state.select(selected)
    let day = state.engine.date(2026,12,3)
    // Host the date cell's menu contents directly to exercise the same copy button.
    panel.contentView = NSHostingView(rootView:VStack { CalendarDayActions(date:day) }
        .environmentObject(state).environment(\.accessibilityEnabled,true))
    panel.makeKeyAndOrderFront(nil)
    precondition(InteractionChecks.press(InteractionChecks.button("复制该日期 · 中文日期与星期")))
    precondition(pasteboard.string(forType:.string) == "2026年12月3日 星期四")
    precondition(state.selected == selected,"Copying a date cell must preserve the selection")
    print("PASS: the date cell action copies its Chinese date and weekday even when another month is selected")

    panel.contentView = NSHostingView(rootView:CalendarDateComparison().padding(12)
        .environmentObject(state).environment(\.accessibilityEnabled,true))
    func checkComparison(_ start: Date,_ end: Date,_ expected: String,line: UInt = #line) {
        state.select(start)
        state.comparisonDate = end
        precondition(InteractionChecks.press(InteractionChecks.button("复制日期对比结果")),line:line)
        let actual = pasteboard.string(forType:.string)
        precondition(actual == expected,"Unexpected copied comparison: \(actual ?? "<empty>")",line:line)
        precondition(state.selected == start && state.comparisonDate == end,line:line)
    }
    checkComparison(day,day,"起点：2026-12-03\n终点：2026-12-03\n相差 0 天 · 0 周 0 天\n其中 0 个工作日（不含较早日期）")
    checkComparison(state.engine.date(2026,10,10),state.engine.date(2026,10,1),
                    "起点：2026-10-10\n终点：2026-10-01\n相差 9 天 · 1 周 2 天\n其中 3 个工作日（不含较早日期）")
    checkComparison(state.engine.date(2099,1,1),state.engine.date(2099,1,2),
                    "起点：2099-01-01\n终点：2099-01-02\n相差 1 天 · 0 周 1 天\n部分年份调休未收录，无法准确计算工作日")
    print("PASS: copying a comparison preserves endpoint order, same-day zero, holiday overrides and unknown workdays")
}
