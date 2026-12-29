import AppKit
import SwiftUI
import CalendarCore

@MainActor func checkTypedDateJump(state: AppState, open: () -> Bool) {
    let originalDate = state.selected
    defer { state.jump(to:originalDate) }
    precondition(waitForInterface { InteractionChecks.lookup("前往") == nil })
    precondition(open())

    func focusedInput(_ expected: String) -> NSTextView {
        var input: NSTextView?
        let ready = waitForInterface {
            input = NSApp.windows.filter(\.isVisible).compactMap { $0.firstResponder as? NSTextView }.first {
                $0.isFieldEditor && $0.string == expected
            }
            return input != nil
        }
        if !ready {
            for window in NSApp.windows where window.isVisible {
                print("Date jump window",window.frame,window.isKeyWindow,(window.firstResponder as? NSTextView)?.string ?? "-")
                InteractionChecks.capture("jump-focus-\(window.windowNumber)",in:window)
            }
        }
        InteractionChecks.precondition(ready,"Date jump should focus the field containing \(expected)")
        return input!
    }
    func pressReturn(_ field: NSTextView) {
        NSApp.sendEvent(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,
            windowNumber:field.window!.windowNumber,context:nil,characters:"\r",
            charactersIgnoringModifiers:"\r",isARepeat:false,keyCode:36)!)
    }
    @discardableResult func switchInput(_ mode: String,_ expected: String) -> NSTextView {
        InteractionChecks.precondition(InteractionChecks.press(InteractionChecks.button("跳转历法，" + mode)))
        let field = focusedInput(expected)
        if expected.isEmpty {
            InteractionChecks.precondition(waitForInterface {
                guard let button = InteractionChecks.lookup("前往") else { return false }
                return (button as AnyObject).isAccessibilityEnabled?() == false
            },"An incomplete conversion must disable the default action")
            RunLoop.main.run(until:Date().addingTimeInterval(0.3))
        }
        return field
    }
    let editor = focusedInput(state.engine.key(originalDate))
    editor.selectAll(nil)
    editor.insertText("2027-02-29",replacementRange:editor.selectedRange())
    pressReturn(editor)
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
    pasteboard.setString(" 20280229 ",forType:.string)
    editor.selectAll(nil)
    precondition(editor.readSelection(from:pasteboard,type:.string))
    pressReturn(editor)
    precondition(waitForInterface {
        state.engine.key(state.selected) == "2028-02-29" && InteractionChecks.lookup("前往") == nil
    },"Return must navigate to the pasted leap day and close the popover")
    print("PASS: typed invalid date keeps the calendar in place; pasting a leap day and pressing Return jumps to it")

    func openLunar(_ year: String) -> NSTextView {
        InteractionChecks.precondition(open(),"Reopen date jump")
        InteractionChecks.precondition(InteractionChecks.press(InteractionChecks.button("跳转历法，农历")))
        let field = focusedInput(year)
        func yearFields() -> [String] {
            InteractionChecks.elements().filter {
                InteractionChecks.attribute("accessibilityRole",of:$0.element) as? String == "AXTextField"
            }.flatMap { item in
                // AppKit's active text cell can expose the prompt instead of SwiftUI's label.
                ["accessibilityLabel","accessibilityTitle","accessibilityPlaceholderValue"].compactMap { name -> String? in
                    let value = InteractionChecks.attribute(name,of:item.element)
                    return value as? String ?? (value as? NSAttributedString)?.string
                }
            }
        }
        InteractionChecks.precondition(waitForInterface { yearFields().contains("输入农历年") },
                                       "The lunar year field needs an accessible label, got \(yearFields())")
        return field
    }
    func hasText(_ text: String) -> Bool {
        InteractionChecks.elements().contains {
            $0.label == text || InteractionChecks.attribute("accessibilityValue",of:$0.element) as? String == text
        }
    }

    state.jump(to:state.engine.date(2025,7,25))
    var calendarChoice = LunarJumpSelection(date:state.selected,engine:state.engine)!
    let june = calendarChoice.months.filter { $0.month == 6 }
    InteractionChecks.precondition(june.map(\.isLeapMonth) == [false,true])
    calendarChoice.selectMonth(june[0])
    calendarChoice.day = 30
    calendarChoice.selectMonth(june[1])
    InteractionChecks.precondition(calendarChoice.day == 29 && calendarChoice.date(engine:state.engine) == state.engine.date(2025,8,22,hour:0))
    calendarChoice.editYear("1900",engine:state.engine)
    InteractionChecks.precondition(calendarChoice.month.month == 11 && calendarChoice.month.days.lowerBound == 11)
    calendarChoice.editYear("2101",engine:state.engine)
    InteractionChecks.precondition(calendarChoice.date(engine:state.engine) == nil)
    let leapYear = openLunar("2025")
    InteractionChecks.precondition(waitForInterface {
        hasText("2025-07-25 星期五") && InteractionChecks.lookup("上一个农历年") != nil
    },"Opening on leap June 1 should preserve its Gregorian date")
    if ProcessInfo.processInfo.environment["CALENDAR_NOTE_TEST_OUTPUT"] != nil {
        RunLoop.main.run(until:Date().addingTimeInterval(0.3))
        InteractionChecks.capture("lunar-jump",in:leapYear.window!)
    }
    InteractionChecks.precondition(InteractionChecks.press(InteractionChecks.button("下一个农历年")))
    InteractionChecks.precondition(waitForInterface { hasText("2026-07-14 星期二") },
                                   "The next year should fall back to regular lunar June 1")
    switchInput("公历","2026-07-14")
    switchInput("农历","2026")
    InteractionChecks.precondition(waitForInterface { hasText("2026-07-14 星期二") })
    InteractionChecks.precondition(InteractionChecks.press(InteractionChecks.button("前往")))
    InteractionChecks.precondition(waitForInterface {
        state.engine.key(state.selected) == "2026-07-14" && InteractionChecks.lookup("前往") == nil
    },"The lunar jump should match the preview and dismiss the picker")
    print("PASS: leap June 1 previews correctly and falls back to regular June 1 in the next lunar year")

    let year = openLunar("2026")
    year.selectAll(nil)
    year.insertText("2201",replacementRange:year.selectedRange())
    pressReturn(year)
    InteractionChecks.precondition(waitForInterface {
        state.engine.key(state.selected) == "2026-07-14" && InteractionChecks.lookup("前往") != nil &&
            hasText("请输入 1900—2100 年内的农历年份")
    },"An invalid lunar year must leave the calendar and editor in place")
    let blank = switchInput("公历","")
    InteractionChecks.capture("jump-empty-civil",in:blank.window!)
    pressReturn(blank)
    InteractionChecks.precondition(state.engine.key(state.selected) == "2026-07-14" && InteractionChecks.lookup("前往") != nil)
    let correction = switchInput("农历","2201")
    print("PASS: switching away from an invalid lunar year cannot submit the previous civil date and restores the year on return")
    correction.selectAll(nil)
    correction.insertText("2024",replacementRange:correction.selectedRange())
    InteractionChecks.precondition(waitForInterface { hasText("2024-07-06 星期六") },
                                   "Correcting the lunar year should restore the date preview")
    pressReturn(correction)
    InteractionChecks.precondition(waitForInterface {
        state.engine.key(state.selected) == "2024-07-06" && InteractionChecks.lookup("前往") == nil
    },"Correcting the year and pressing Return should navigate to 2024 lunar June 1")
    print("PASS: an invalid lunar year remains editable and a corrected year submits with Return")

    func preview(_ name: String,_ day: String) {
        InteractionChecks.precondition(waitForInterface {
            InteractionChecks.elements().contains { item in
                let value = InteractionChecks.attribute("accessibilityValue",of:item.element) as? String ?? ""
                return [item.label,value].contains { $0.contains(name) && $0.contains(day) }
            }
        },"Expected a single preview containing \(name) and \(day)")
    }
    func expectJump(_ day: String) {
        InteractionChecks.precondition(waitForInterface {
            state.engine.key(state.selected) == day && InteractionChecks.lookup("前往") == nil
        },"The named date should jump to \(day) and dismiss the picker")
    }

    // Browse a different year from the selected day so that unqualified names must use the visible month.
    state.month = state.engine.date(2026,9,1)
    InteractionChecks.precondition(open())
    let spring = focusedInput("2026-09-01")
    spring.selectAll(nil)
    let selection = NSRange(location:NSNotFound,length:0)
    spring.setMarkedText("lichun",selectedRange:NSRange(location:6,length:0),replacementRange:selection)
    InteractionChecks.precondition(spring.hasMarkedText() && spring.string == "lichun","Pinyin should remain in composition")
    spring.insertText("立春",replacementRange:selection)
    preview("立春","2026-02-04")
    pressReturn(spring)
    expectJump("2026-02-04")

    InteractionChecks.precondition(open())
    let summer = focusedInput("2026-02-04")
    pasteboard.clearContents()
    pasteboard.setString("2026年中伏",forType:.string)
    summer.selectAll(nil)
    InteractionChecks.precondition(summer.readSelection(from:pasteboard,type:.string))
    preview("中伏","2026-07-25")
    InteractionChecks.precondition(InteractionChecks.press(InteractionChecks.button("跳转历法，农历")))
    InteractionChecks.precondition(waitForInterface { hasText("2026-07-25 星期六") },
                                   "Switching to lunar dates must keep the pasted middle San Fu date")
    InteractionChecks.precondition(InteractionChecks.press(InteractionChecks.button("前往")))
    expectJump("2026-07-25")
    print("PASS: a composed solar term uses the browsed year and pasted San Fu survives switching calendars")

    state.jump(to:state.engine.date(2027,1,2))
    InteractionChecks.precondition(open())
    let winter = focusedInput("2027-01-02")
    winter.selectAll(nil)
    winter.insertText("2100年九九",replacementRange:winter.selectedRange())
    pressReturn(winter)
    InteractionChecks.precondition(waitForInterface {
        state.engine.key(state.selected) == "2027-01-02" && InteractionChecks.elements().contains {
            $0.label.hasPrefix("请输入 1901") ||
                (InteractionChecks.attribute("accessibilityValue",of:$0.element) as? String)?.hasPrefix("请输入 1901") == true
        }
    },"An out-of-range winter period must explain the error without jumping")
    let fixed = focusedInput("2100年九九")
    fixed.selectAll(nil)
    fixed.insertText("三九",replacementRange:fixed.selectedRange())
    preview("2026 年冬至 · 三九","2027-01-09")
    InteractionChecks.capture("named-jump",in:fixed.window!)
    switchInput("农历","2026")
    InteractionChecks.precondition(waitForInterface { hasText("2027-01-09 星期六") })
    let restored = switchInput("公历","三九")
    preview("2026 年冬至 · 三九","2027-01-09")
    pressReturn(restored)
    expectJump("2027-01-09")
    print("PASS: correcting an out-of-range winter name in January identifies the preceding solstice and jumps on Return")

    func pasteDate(_ value: String,into field: NSTextView) {
        pasteboard.clearContents()
        field.selectAll(nil)
        InteractionChecks.precondition(pasteboard.setString(value,forType:.string) &&
            field.readSelection(from:pasteboard,type:.string) && field.string == value,"Could not paste \(value)")
    }
    func dateErrorVisible() -> Bool {
        InteractionChecks.elements().contains {
            $0.label.hasPrefix("请输入 1901") ||
                (InteractionChecks.attribute("accessibilityValue",of:$0.element) as? String)?.hasPrefix("请输入 1901") == true
        }
    }
    let beforePaste = state.selected
    let target = state.engine.date(2026,12,3,hour:0)
    let chinese = state.render("{yyyy}年{M}月{d}日 {weekday}",at:target)
    InteractionChecks.precondition(chinese == "2026年12月3日 星期四" && open())
    let dateField = focusedInput(state.engine.key(beforePaste))
    let mismatch = chinese.replacingOccurrences(of:"星期四",with:"星期五")
    pasteDate(mismatch,into:dateField)
    pressReturn(dateField)
    InteractionChecks.precondition(waitForInterface { state.selected == beforePaste && dateErrorVisible() },
                                   "A mismatched pasted weekday must leave the calendar in place")
    let blankYear = switchInput("农历","")
    InteractionChecks.capture("jump-empty-lunar",in:blankYear.window!)
    pressReturn(blankYear)
    InteractionChecks.precondition(state.selected == beforePaste && InteractionChecks.lookup("前往") != nil)
    let corrected = switchInput("公历",mismatch)
    let restoredError = waitForInterface { dateErrorVisible() }
    InteractionChecks.capture("jump-restored-text",in:corrected.window!)
    InteractionChecks.precondition(restoredError,"Returning to the wrong weekday should show the original validation message")
    print("PASS: switching an incorrect weekday to lunar keeps the year blank, and switching back preserves the error and exact text")
    pasteDate(chinese,into:corrected)
    InteractionChecks.precondition(waitForInterface { !dateErrorVisible() },"Correcting the weekday should clear the error")
    InteractionChecks.capture("pasted-chinese-date",in:corrected.window!)
    pressReturn(corrected)
    expectJump("2026-12-03")
    InteractionChecks.precondition(state.selected == target,"The pasted Chinese date should select local midnight")
    print("PASS: a wrong weekday stays editable and the corrected calendar copy jumps to midnight on Return")

    let late = state.engine.date(2026,12,31,hour:23,minute:59,second:59)
    let timestamp = state.render(Preferences().copyTemplate,at:late)
    InteractionChecks.precondition(timestamp == "2026-12-31 23:59:59" && open())
    pasteDate(timestamp,into:focusedInput("2026-12-03"))
    InteractionChecks.precondition(InteractionChecks.press(InteractionChecks.button("跳转历法，农历")))
    InteractionChecks.precondition(waitForInterface { hasText("2026-12-31 星期四") },"The lunar preview should keep the pasted civil day")
    switchInput("公历",timestamp)
    switchInput("农历","2026")
    InteractionChecks.precondition(InteractionChecks.press(InteractionChecks.button("前往")))
    expectJump("2026-12-31")
    InteractionChecks.precondition(state.selected == state.engine.calendar.startOfDay(for:late))
    print("PASS: the default date-time copy remains on December 31 through the lunar preview and jumps to midnight")

    InteractionChecks.precondition(open())
    let newYear = focusedInput("2026-12-31")
    pasteDate("春节",into:newYear)
    preview("春节","2026-02-17")
    InteractionChecks.capture("festival-single",in:newYear.window!)
    pressReturn(newYear)
    expectJump("2026-02-17")
    print("PASS: Spring Festival uses the browsed civil year and jumps to the actual festival on Return")

    InteractionChecks.precondition(open())
    let alias = "2020年中秋"
    pasteDate(alias,into:focusedInput("2026-02-17"))
    preview("中秋节","2020-10-01")
    switchInput("农历","2020")
    InteractionChecks.precondition(waitForInterface { hasText("2020-10-01 星期四") })
    let autumn = switchInput("公历",alias)
    preview("中秋节","2020-10-01")
    pressReturn(autumn)
    expectJump("2020-10-01")
    print("PASS: the Mid-Autumn alias survives a lunar round trip on a day shared with National Day")

    let beforeLaba = state.selected
    func checkLaba(_ query: String,into field: NSTextView,showing result: () -> Bool) {
        pasteDate(query,into:field)
        func blocked() -> Bool {
            guard state.selected == beforeLaba, result(),
                  let button = InteractionChecks.elements().first(where:{
                      $0.label == "前往" && InteractionChecks.attribute("accessibilityRole",of:$0.element) as? String == "AXButton"
                  })?.element else { return false }
            return (button as AnyObject).isAccessibilityEnabled?() == false
        }
        InteractionChecks.precondition(waitForInterface { blocked() },"\(query) should explain the result and disable the default jump")
        pressReturn(field)
        InteractionChecks.precondition(waitForInterface { blocked() },"Return must leave \(query) open without choosing a date")
    }
    InteractionChecks.precondition(open())
    let laba = focusedInput("2020-10-01")
    let picker = laba.window!
    checkLaba("2023年腊八节",into:laba) { hasText("2023 年没有腊八节") }
    InteractionChecks.capture("festival-none",in:picker)
    let secondLaba = "前往腊八节，2022-12-30"
    checkLaba("2022年腊八节",into:focusedInput("2023年腊八节")) {
        InteractionChecks.lookup("前往腊八节，2022-01-10") != nil && InteractionChecks.lookup(secondLaba) != nil
    }
    InteractionChecks.capture("festival-double",in:picker)
    InteractionChecks.precondition(InteractionChecks.press(InteractionChecks.button(secondLaba)))
    expectJump("2022-12-30")
    print("PASS: missing and repeated Laba dates block Return and the second explicit choice jumps to December 30")

    let originalToday = state.currentDay
    defer { state.updateCurrentDay(originalToday) }
    state.updateCurrentDay(state.engine.date(2026,12,26,hour:23))
    InteractionChecks.precondition(open())
    let next = focusedInput("2022-12-30")
    pasteDate("下个春节",into:next)
    preview("春节","2027-02-06")
    InteractionChecks.precondition(waitForInterface { hasText("距今天还有 42 天") })
    InteractionChecks.capture("next-spring",in:next.window!)
    pressReturn(next)
    expectJump("2027-02-06")
    print("PASS: next Spring Festival uses today instead of the browsed year and previews the countdown before Return")

    InteractionChecks.precondition(open())
    pasteDate("下一个三九",into:focusedInput("2027-02-06"))
    preview("2026 年冬至 · 三九","2027-01-09")
    InteractionChecks.precondition(waitForInterface { hasText("距今天还有 14 天") })
    switchInput("农历","2026")
    InteractionChecks.precondition(waitForInterface { hasText("2027-01-09 星期六") })
    let nextWinter = switchInput("公历","下一个三九")
    preview("2026 年冬至 · 三九","2027-01-09")
    pressReturn(nextWinter)
    expectJump("2027-01-09")
    print("PASS: the next winter period retains the solstice year, original query and day through a lunar round trip")

    state.updateCurrentDay(state.engine.date(1942,2,1,hour:0))
    InteractionChecks.precondition(open())
    let earlier = focusedInput("2027-01-09")
    pasteDate("1942-01-31",into:earlier)
    InteractionChecks.precondition(waitForInterface { hasText("1 天前") })
    pressReturn(earlier)
    expectJump("1942-01-31")
    print("PASS: a historical date with a non-midnight start is one civil day ago in the live preview")

    state.updateCurrentDay(state.engine.date(2026,12,26,hour:23))
    InteractionChecks.precondition(open())
    let monday = focusedInput("1942-01-31")
    pasteDate("下周一",into:monday)
    InteractionChecks.precondition(waitForInterface {
        hasText("前往 2026年12月28日 星期一") && hasText("距今天还有 2 天")
    },"The shorthand preview needs both the resolved date and the distance from today")
    state.updateCurrentDay(state.engine.date(2026,12,27,hour:0))
    InteractionChecks.precondition(waitForInterface {
        hasText("距今天还有 1 天") && !hasText("距今天还有 2 天")
    },"Midnight should refresh an open relative-date preview")
    InteractionChecks.capture("jump-next-monday",in:monday.window!)
    pressReturn(monday)
    expectJump("2026-12-28")
    print("PASS: an open next-Monday preview refreshes its countdown at midnight and submits the displayed day")

    state.updateCurrentDay(state.engine.date(2026,12,28))
    InteractionChecks.precondition(open())
    let weekday = focusedInput("2026-12-28")
    pasteDate("下周",into:weekday)
    pressReturn(weekday)
    InteractionChecks.precondition(waitForInterface {
        hasText("请核对星期与日期范围，例如本周五、下周日或下一个周五。") &&
        state.engine.key(state.selected) == "2026-12-28"
    })
    pasteDate("下一个星期五",into:weekday)
    InteractionChecks.precondition(waitForInterface {
        hasText("前往 2027年1月1日 星期五") && hasText("距今天还有 4 天")
    })
    InteractionChecks.capture("jump-first-friday",in:weekday.window!)
    pasteDate("下周五",into:weekday)
    InteractionChecks.precondition(waitForInterface {
        hasText("前往 2027年1月8日 星期五") && hasText("距今天还有 11 天")
    })
    pressReturn(weekday)
    expectJump("2027-01-08")
    print("PASS: incomplete week input is editable and the first upcoming Friday differs from Friday of next week")
}

extension InteractionChecks {
    @MainActor static func searchField(_ value: String) -> NSTextView {
        var field: NSTextView?
        precondition(waitForInterface {
            field = NSApp.windows.filter(\.isVisible).compactMap { $0.firstResponder as? NSTextView }
                .first { $0.isFieldEditor && $0.string == value }
            return field != nil
        },"Expected focused date input \(value.prefix(40)), found \(NSApp.windows.filter(\.isVisible).map { ($0.isKeyWindow,($0.firstResponder as? NSTextView)?.string.prefix(40) ?? "no editor") })")
        return field!
    }
    @MainActor static func pasteSearch(_ text: String,into field: NSTextView) {
        let clipboard = NSPasteboard.withUniqueName()
        defer { clipboard.releaseGlobally() }
        clipboard.setString(text,forType:.string)
        field.selectAll(nil)
        precondition(field.readSelection(from:clipboard,type:.string))
    }
    @MainActor static func sendSearchKey(_ field: NSTextView,escape: Bool = false) {
        let key = escape ? "\u{1b}" : "\r"
        NSApp.sendEvent(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
            windowNumber:field.window!.windowNumber,context:nil,characters:key,charactersIgnoringModifiers:key,
            isARepeat:false,keyCode:escape ? 53 : 36)!)
    }
    @MainActor static func displays(_ text: String) -> Bool {
        elements().contains {
            $0.label.contains(text) || (attribute("accessibilityValue",of:$0.element) as? String)?.contains(text) == true
        }
    }

    @MainActor static func checkSeasonDayInput() {
        let suite = "org.calendar.season-checks." + UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        let clipboard = NSPasteboard.withUniqueName()
        defer { defaults.removePersistentDomain(forName:suite); clipboard.releaseGlobally() }
        let state = AppState(defaults:defaults,pasteboard:clipboard)
        let e = state.engine
        state.select(e.date(2027,1,9))
        let panel = CalendarPanel(contentRect:NSRect(x:40,y:40,width:420,height:760),styleMask:[.borderless],backing:.buffered,defer:false)
        panel.isReleasedWhenClosed = false
        panel.contentView = NSHostingView(rootView:WorkspaceView().environmentObject(state).environment(\.accessibilityEnabled,true))
        panel.makeKeyAndOrderFront(nil)
        defer { panel.orderOut(nil); panel.contentView = nil }
        func click(_ label: String) { precondition(press(button(label)),"Press \(label)") }
        func expectDay(_ key: String) {
            precondition(waitForInterface { e.key(state.selected) == key && lookup("前往") == nil },"Expected jump to \(key)")
        }
        click("跳到指定日期")
        let winter = searchField("2027-01-09")
        pasteSearch("数九",into:winter)
        precondition(waitForInterface { displays("按冬至年份查整轮") })
        pasteSearch("数九第二十二天",into:winter)
        precondition(waitForInterface { displays("数九第22天 · 三九第4天") && displays("2027-01-12 星期二") })
        capture("season-whole-winter",in:winter.window!)
        pasteSearch("三九",into:winter)
        precondition(waitForInterface { displays("也可输入「三九第4天」") })
        pasteSearch("三九第4天",into:winter)
        precondition(waitForInterface { displays("2026 年冬至 · 三九第4天") && displays("2027-01-12 星期二") })
        capture("season-day-winter",in:winter.window!)
        click("跳转历法，农历")
        _ = searchField("2026")
        precondition(waitForInterface { displays("2027-01-12 星期二") })
        click("跳转历法，公历")
        sendSearchKey(searchField("三九第4天"))
        expectDay("2027-01-12")
        precondition(WinterNine(date:state.selected,engine:e)?.title == "三九第4天")
        print("PASS: pasting winter progress in January, switching calendars and pressing Return preserves the solstice year and title")

        click("跳到指定日期")
        let summer = searchField("2027-01-12")
        pasteSearch("2025年三伏天第31天",into:summer)
        sendSearchKey(summer)
        precondition(waitForInterface { displays("2025 年三伏共 30 天") && e.key(state.selected) == "2027-01-12" })
        pasteSearch("2026年三伏天第三十一天",into:summer)
        precondition(waitForInterface { displays("三伏第31天 · 末伏第1天") && displays("2026-08-14 星期五") })
        capture("season-whole-summer",in:summer.window!)
        pasteSearch("2025年中伏第20天",into:summer)
        sendSearchKey(summer)
        precondition(waitForInterface {
            guard let button = lookup("前往") else { return false }
            return displays("2025 年中伏共 10 天") && (button as AnyObject).isAccessibilityEnabled?() == false &&
                summer.string == "2025年中伏第20天" && e.key(state.selected) == "2027-01-12"
        },"A short middle period must not spill over into the last period")
        capture("season-day-invalid",in:summer.window!)
        pasteSearch("2025年中伏最后一天",into:summer)
        precondition(waitForInterface { displays("中伏第10天") && displays("2025-08-08 星期五") })
        pasteSearch("2026年中伏第二十天",into:summer)
        precondition(waitForInterface { displays("中伏第20天") && displays("2026-08-13 星期四") })
        click("前往")
        expectDay("2026-08-13")
        precondition(SanFu(date:state.selected,engine:e)?.title == "中伏第20天")
        print("PASS: a ten-day San Fu rejects day 20, allows the last day, and a corrected Chinese ordinal jumps in a long year")

        let original = state.selected, month = state.month
        state.comparisonDate = e.date(2027,1,3)
        panel.contentView = NSHostingView(rootView:CalendarDateComparison().padding(12)
            .environmentObject(state).environment(\.accessibilityEnabled,true))
        panel.setContentSize(NSSize(width:390,height:190))
        click("查找终点")
        let endpoint = searchField("2027-01-03")
        pasteSearch("数九最后一天",into:endpoint)
        precondition(waitForInterface { displays("数九第81天 · 九九第9天") && displays("2027-03-12 星期五") })
        pasteSearch("三九第10天",into:endpoint)
        sendSearchKey(endpoint)
        precondition(waitForInterface { displays("2026 年冬至 · 三九共 9 天") && e.key(state.comparisonDate) == "2027-01-03" })
        pasteSearch("三九最后一天",into:endpoint)
        precondition(waitForInterface { displays("三九第9天") && displays("2027-01-17 星期日") })
        capture("season-day-end",in:endpoint.window!)
        sendSearchKey(endpoint,escape:true)
        precondition(waitForInterface { lookup("设为终点") == nil && e.key(state.comparisonDate) == "2027-01-03" })
        click("查找终点")
        let again = searchField("2027-01-03")
        pasteSearch("三九最后一天",into:again)
        sendSearchKey(again)
        precondition(waitForInterface { e.key(state.comparisonDate) == "2027-01-17" && state.selected == original &&
            state.month == month && lookup("设为终点") == nil })
        click("复制日期对比结果")
        precondition(clipboard.string(forType:.string)?.hasPrefix("起点：2026-08-13\n终点：2027-01-17\n相差 157 天") == true)
        print("PASS: invalid winter endpoints cannot submit, Escape discards a last day and confirming copies both dates without moving the month")
    }

    @MainActor static func checkSeasonSpan() {
        let suite = "org.calendar.season-span." + UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        let clipboard = NSPasteboard.withUniqueName()
        defer { defaults.removePersistentDomain(forName:suite); clipboard.releaseGlobally() }
        let state = AppState(defaults:defaults,pasteboard:clipboard)
        let e = state.engine
        let panel = CalendarPanel(contentRect:NSRect(x:40,y:40,width:420,height:760),
                                  styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        state.updateCurrentDay(e.date(2026,12,26))
        state.jump(to:e.date(2027,1,1))
        panel.contentView = NSHostingView(rootView:WorkspaceView().environmentObject(state).environment(\.accessibilityEnabled,true))
        panel.makeKeyAndOrderFront(nil)
        defer { panel.orderOut(nil); panel.contentView = nil }
        func click(_ label: String) { precondition(press(button(label)),"Press \(label)") }
        func open(_ query: String) -> NSTextView {
            panel.makeKeyAndOrderFront(nil)
            click("跳到指定日期")
            let field = searchField(e.key(state.selected))
            pasteSearch(query,into:field)
            return field
        }
        func jumped(_ key: String,line: UInt = #line) {
            precondition(waitForInterface { state.calendarDetail == nil && e.key(state.selected) == key },
                         "Expected \(key), got \(e.key(state.selected))",line:line)
        }
        let winter = open("数九")
        precondition(waitForInterface { displays("2026 年冬至起 · 数九") && displays("共 81 天") })
        _ = button("前往数九首日，2026-12-22 周二")
        capture("winter-span",in:winter.window!,backing:NSColor(white:0.97,alpha:1))
        click("前往数九末日，2027-03-12 周五")
        jumped("2027-03-12")
        let summer = open("2025年三伏天")
        precondition(waitForInterface { displays("共 30 天") && lookup("前往三伏末日，2025-08-18") != nil })
        pasteSearch("2026年三伏",into:summer)
        precondition(waitForInterface { displays("共 40 天") && lookup("前往三伏末日，2026-08-23") != nil })
        capture("summer-span",in:summer.window!,backing:NSColor(white:0.97,alpha:1))
        sendSearchKey(summer)
        jumped("2026-07-15")
        print("PASS: whole names resolve to both winter years and short and long San Fu periods, with active endpoints and Return")

        let edge = open("1900年数九")
        precondition((button("前往数九首日，1900-12-22") as AnyObject).isAccessibilityEnabled?() == false)
        sendSearchKey(edge)
        precondition(waitForInterface { displays("仅可前往 1901—2100 年内的日期") && e.key(state.selected) == "2026-07-15" })
        _ = button("前往数九末日，1901-03-12")
        pasteSearch("2100年数九",into:edge)
        precondition((button("前往数九末日，2101-03-") as AnyObject).isAccessibilityEnabled?() == false)
        capture("late-winter",in:edge.window!,backing:NSColor(white:0.97,alpha:1))
        pasteSearch("下个三伏天",into:edge)
        _ = button("前往三伏首日，2027-07-20")
        sendSearchKey(edge,escape:true)
        jumped("2026-07-15")
        print("PASS: out-of-range winter endpoints are disabled, an unsupported first day blocks Return and Escape leaves the month intact")

        state.availableHeight = 350
        let host = NSHostingView(rootView:CalendarDateDetails().padding(16).environmentObject(state)
            .environment(\.accessibilityEnabled,true).transaction { $0.disablesAnimations = true })
        host.sizingOptions = []
        panel.contentView = host
        panel.setContentSize(NSSize(width:390,height:280))
        func overview(_ label: String = "三伏与数九总览",kind: String) -> NSWindow {
            panel.makeKeyAndOrderFront(nil)
            click(label)
            _ = button("复制全部" + kind)
            let popover = NSApp.windows.first { $0.isVisible && $0 !== panel && (340..<390).contains($0.frame.width) }
            precondition(popover != nil && popover!.frame.height <= state.availableHeight)
            return popover!
        }
        state.jump(to:e.date(2027,3,13))
        let spring = overview(kind:"三伏")
        let first = button("跳到初伏首日，2027-07-20")
        precondition(attribute("accessibilityValue",of:first) as? String == "距所选日 129 天")
        capture("before-summer",in:spring,backing:NSColor(white:0.97,alpha:1))
        precondition(press(first))
        jumped("2027-07-20")
        state.jump(to:e.date(2026,8,24))
        let autumn = overview(kind:"数九")
        _ = button("跳到一九首日，2026-12-22")
        capture("before-winter",in:autumn,backing:NSColor(white:0.97,alpha:1))
        click("上一年时令")
        _ = button("回到所选数九年度")
        precondition(lookup("跳到一九首日") == nil)
        click("回到所选数九年度")
        click("跳到一九首日，2026-12-22")
        jumped("2026-12-22")
        print("PASS: the day after either season ends opens the next one in a short panel and its countdown survives year browsing")

        state.preferences.showWinterNine = false
        state.jump(to:e.date(2026,10,3))
        _ = overview("三伏总览",kind:"三伏")
        precondition(lookup("时令，数九") == nil)
        click("查看末伏末日，2026-08-23")
        jumped("2026-08-23")
        state.preferences.showWinterNine = true
        state.preferences.showSanFu = false
        state.jump(to:e.date(2026,5,1))
        _ = overview("数九总览",kind:"数九")
        precondition(lookup("时令，三伏") == nil)
        click("跳到一九首日，2026-12-22")
        jumped("2026-12-22")
        print("PASS: each independent seasonal switch overrides the default without hiding the remaining schedule")

        var applied: Date?
        let move = NoteMoveDatePicker(count:1,initialDate:e.date(2027,1,8),cancel:{},apply:{ applied = $0 })
        panel.contentView = NSHostingView(rootView:move.background(.background).environmentObject(state)
            .environment(\.colorScheme,.dark).environment(\.accessibilityEnabled,true))
        panel.setContentSize(NSSize(width:310,height:180))
        panel.makeKeyAndOrderFront(nil)
        click("查找日期")
        let note = searchField("2027-01-08")
        pasteSearch("数九",into:note)
        _ = button("选用日期，数九末日，2027-03-12")
        capture("winter-note",in:note.window!,backing:NSColor(white:0.13,alpha:1))
        click("选用日期，数九末日，2027-03-12")
        precondition(waitForInterface { lookup("选用日期") == nil && applied == nil })
        click("移动")
        precondition(applied.map(e.key) == "2027-03-12")
        print("PASS: dark note lookup shows the winter end in the following year and waits for explicit confirmation")
    }

    @MainActor static func checkHolidaySearch() {
        let suite = "org.calendar.holiday-search." + UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        let clipboard = NSPasteboard.withUniqueName()
        defer { defaults.removePersistentDomain(forName:suite); clipboard.releaseGlobally() }
        let state = AppState(defaults:defaults,pasteboard:clipboard)
        let e = state.engine
        state.updateCurrentDay(e.date(2026,12,26))
        state.select(e.date(2027,1,9))
        let panel = CalendarPanel(contentRect:NSRect(x:40,y:40,width:420,height:760),
                                  styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.contentView = NSHostingView(rootView:WorkspaceView().environmentObject(state).environment(\.accessibilityEnabled,true))
        panel.makeKeyAndOrderFront(nil)
        defer { panel.orderOut(nil); panel.contentView = nil }
        func click(_ label: String) {
            if ["跳到指定日期","查找终点","查找日期"].contains(label) {
                panel.makeKeyAndOrderFront(nil)
                precondition(waitForInterface { panel.isKeyWindow })
            }
            precondition(press(button(label)),"Press \(label)")
        }
        func expect(_ label: String,line: UInt = #line) {
            precondition(waitForInterface { displays(label) },"Expected \(label)",line:line)
        }
        func jumped(_ key: String,line: UInt = #line) {
            precondition(waitForInterface { e.key(state.selected) == key && lookup("前往") == nil },
                         "Expected jump to \(key)",line:line)
        }
        click("跳到指定日期")
        let festival = searchField("2027-01-09")
        pasteSearch("春节",into:festival)
        expect("2027-02-06 星期六")
        capture("festival-day",in:festival.window!,backing:NSColor(white:0.97,alpha:1))
        click("查看春节假期")
        let spring = searchField("2027年春节假期")
        expect("第 1 / 9 天")
        _ = button("前往春节假期首日，2027-02-05 周五")
        capture("spring-break",in:spring.window!,backing:NSColor(white:0.97,alpha:1))
        click("前往春节假期末日，2027-02-13 周六")
        jumped("2027-02-13")
        print("PASS: the festival is February 6, its published nine-day break starts on February 5 and the end action jumps to February 13")

        click("跳到指定日期")
        let day = searchField("2027-02-13")
        pasteSearch("春节假期第10天",into:day)
        sendSearchKey(day)
        expect("春节假期共 9 天，请输入第 1 至 9 天")
        precondition(e.key(state.selected) == "2027-02-13" && lookup("前往春节假期首日") == nil)
        pasteSearch("端午假期第二天",into:day)
        expect("端午节假期只有 1 天")
        pasteSearch("中秋假期",into:day)
        expect("2027-09-15 星期三")
        precondition(lookup("前往中秋节假期末日") == nil)
        capture("single-day-break",in:day.window!,backing:NSColor(white:0.97,alpha:1))
        pasteSearch("五一假期第3天",into:day)
        expect("第 3 / 5 天")
        click("跳转历法，农历")
        _ = searchField("2027")
        expect("2027-05-03 星期一")
        click("跳转历法，公历")
        sendSearchKey(searchField("五一假期第3天"))
        jumped("2027-05-03")
        print("PASS: a single day has one date, invalid ordinals cannot be submitted and the May holiday query survives lunar conversion")

        click("跳到指定日期")
        let next = searchField("2027-05-03")
        pasteSearch("下个假期",into:next)
        expect("2027 年元旦假期")
        expect("距今天还有 6 天")
        state.updateCurrentDay(e.date(2027,1,1,hour:0))
        expect("2027 年春节假期")
        expect("距今天还有 35 天")
        sendSearchKey(next)
        jumped("2027-02-05")
        print("PASS: a live next-break preview skips the period that just began at midnight and Return uses the new start")

        let start = state.selected, month = state.month
        state.comparisonDate = e.date(2026,10,8)
        state.holidays = HolidayCalendar(years:[2026])
        panel.contentView = NSHostingView(rootView:CalendarDateComparison().padding(12)
            .environmentObject(state).environment(\.accessibilityEnabled,true))
        panel.setContentSize(NSSize(width:400,height:290))
        click("查找终点")
        let endpoint = searchField("2026-10-08")
        pasteSearch("下次补班",into:endpoint)
        expect("2027 年调休未收录，暂时查不到假期和补班")
        sendSearchKey(endpoint)
        precondition(e.key(state.comparisonDate) == "2026-10-08")
        capture("missing-schedule",in:endpoint.window!,backing:NSColor(white:0.97,alpha:1))
        state.holidays = HolidayCalendar()
        expect("2027-01-31 星期日")
        expect("比起点早 5 天")
        capture("next-makeup",in:endpoint.window!,backing:NSColor(white:0.97,alpha:1))
        pasteSearch("2027年国庆假期",into:endpoint)
        click("设为终点，国庆节假期首日，2027-10-01 周五")
        precondition(waitForInterface { e.key(state.comparisonDate) == "2027-10-01" && lookup("设为终点") == nil })
        precondition(state.selected == start && state.month == month)
        print("PASS: missing coverage blocks a comparison, a new table restores Sunday makeup and the first-day action changes only the endpoint")

        var applied: Date?
        let move = NoteMoveDatePicker(count:2,initialDate:e.date(2027,2,1),cancel:{},apply:{ applied = $0 })
        panel.contentView = NSHostingView(rootView:move.background(.background).environmentObject(state)
            .environment(\.colorScheme,.dark).environment(\.accessibilityEnabled,true))
        panel.setContentSize(NSSize(width:310,height:180))
        click("查找日期")
        let note = searchField("2027-02-01")
        pasteSearch("春节假期最后一天",into:note)
        expect("第 9 / 9 天")
        capture("holiday-note",in:note.window!,backing:NSColor(white:0.13,alpha:1))
        sendSearchKey(note,escape:true)
        precondition(waitForInterface { lookup("选用日期") == nil && applied == nil })
        click("查找日期")
        pasteSearch("春节假期",into:searchField("2027-02-01"))
        click("选用日期，春节假期末日，2027-02-13")
        precondition(waitForInterface { lookup("选用日期") == nil && applied == nil })
        click("移动")
        precondition(applied.map(e.key) == "2027-02-13")
        print("PASS: cancelling keeps the original note draft and choosing the break end still waits for Move")
    }

    @MainActor static func checkWorkdaySearch() {
        let suite = "org.calendar.workday-search." + UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        let clipboard = NSPasteboard.withUniqueName()
        defer { defaults.removePersistentDomain(forName:suite); clipboard.releaseGlobally() }
        let state = AppState(defaults:defaults,pasteboard:clipboard)
        let e = state.engine
        state.updateCurrentDay(e.date(2026,9,30,hour:23,minute:59))
        state.select(e.date(2024,5,19))
        let panel = CalendarPanel(contentRect:NSRect(x:40,y:40,width:420,height:760),
                                  styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.isReleasedWhenClosed = false
        panel.contentView = NSHostingView(rootView:WorkspaceView().environmentObject(state).environment(\.accessibilityEnabled,true))
        panel.makeKeyAndOrderFront(nil)
        defer { panel.orderOut(nil); panel.contentView = nil }
        func click(_ name: String) {
            if ["跳到指定日期","查找终点","查找日期"].contains(name) {
                panel.makeKeyAndOrderFront(nil)
                precondition(waitForInterface { panel.isKeyWindow },"Expected a focused panel for \(name)")
            }
            precondition(press(button(name)),"Press \(name)")
        }
        func expect(_ date: String,_ description: String) {
            precondition(waitForInterface { displays(date) && displays(description) },"Expected \(date) and \(description)")
        }
        click("跳到指定日期")
        let field = searchField("2024-05-19")
        pasteSearch("3个工作日",into:field)
        sendSearchKey(field)
        precondition(waitForInterface { displays("请输入下个工作日") && e.key(state.selected) == "2024-05-19" })
        pasteSearch("+99999工作日",into:field)
        precondition(waitForInterface { displays("工作日超出 1901—2100 年范围") })
        pasteSearch("+3",into:field)
        expect("2026年10月3日 星期六","距今天还有 3 天")
        pasteSearch("+3工作日",into:field)
        expect("2026-10-10 星期六","距今天还有 10 天")
        capture("workday-search",in:field.window!)
        state.updateCurrentDay(e.date(2026,10,1,hour:0))
        expect("2026-10-10 星期六","距今天还有 9 天")
        sendSearchKey(field)
        precondition(waitForInterface { state.selected == e.supportedDate(from:"2026-10-10") && lookup("前往") == nil })
        print("PASS: signed workdays differ from ordinary days through the October holiday and refresh at midnight before jumping")

        state.updateCurrentDay(e.date(2026,10,11))
        let start = state.selected, month = state.month
        state.comparisonDate = e.date(2026,12,15)
        panel.contentView = NSHostingView(rootView:CalendarDateComparison().padding(12)
            .environmentObject(state).environment(\.accessibilityEnabled,true))
        panel.setContentSize(NSSize(width:390,height:190))
        click("查找终点")
        let end = searchField("2026-12-15")
        pasteSearch("上一个工作日",into:end)
        expect("2026-10-10 星期六","与起点同一天")
        sendSearchKey(end,escape:true)
        precondition(waitForInterface { lookup("设为终点") == nil && e.key(state.comparisonDate) == "2026-12-15" })
        state.updateCurrentDay(e.date(2026,12,31))
        let complete = state.holidays
        state.holidays = HolidayCalendar(years:[2026])
        click("查找终点")
        let pending = searchField("2026-12-15")
        pasteSearch("下个工作日",into:pending)
        sendSearchKey(pending)
        precondition(waitForInterface {
            guard let action = lookup("设为终点") else { return false }
            return displays("2027 年调休未收录") && (action as AnyObject).isAccessibilityEnabled?() == false &&
                e.key(state.comparisonDate) == "2026-12-15"
        },"Missing coverage cannot change the original endpoint")
        capture("workday-missing",in:pending.window!)
        state.holidays = complete
        expect("2027-01-04 星期一","比起点晚 86 天")
        sendSearchKey(pending)
        precondition(waitForInterface {
            e.key(state.comparisonDate) == "2027-01-04" && state.selected == start && state.month == month && lookup("设为终点") == nil
        })
        click("复制日期对比结果")
        precondition(clipboard.string(forType:.string)?.hasPrefix("起点：2026-10-10\n终点：2027-01-04\n相差 86 天") == true)
        print("PASS: a previous makeup day can be discarded, missing year blocks Return, new coverage updates the open search and copies the comparison")

        state.updateCurrentDay(e.date(2026,2,13))
        var applied: Date?
        let move = NoteMoveDatePicker(count:2,initialDate:e.date(2025,5,1),cancel:{},apply:{ applied = $0 })
        panel.contentView = NSHostingView(rootView:move.background(.background)
            .environmentObject(state).environment(\.accessibilityEnabled,true))
        panel.setContentSize(NSSize(width:310,height:180))
        click("查找日期")
        let note = searchField("2025-05-01")
        pasteSearch("1个工作日后",into:note)
        expect("2026-02-14 星期六","距今天还有 1 天")
        click("跳转历法，农历")
        _ = searchField("2025")
        precondition(waitForInterface { displays("2026-02-14 星期六") })
        click("跳转历法，公历")
        sendSearchKey(searchField("1个工作日后"))
        precondition(waitForInterface { lookup("选用日期") == nil && applied == nil })
        click("移动")
        precondition(applied.map(e.key) == "2026-02-14")
        print("PASS: the note lookup keeps the workday query through lunar conversion and only applies the February makeup date after confirmation")
    }

    @MainActor static func checkLongDateQueries() {
        let suite = "org.calendar.long-queries." + UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        let clipboard = NSPasteboard.withUniqueName()
        defer { defaults.removePersistentDomain(forName:suite); clipboard.releaseGlobally() }
        let state = AppState(defaults:defaults,pasteboard:clipboard)
        let e = state.engine
        state.updateCurrentDay(e.date(2026,9,30))
        state.holidays.coveredYears = Set(2016...2026)
        let origin = e.date(2026,9,30,hour:0)
        state.select(origin)
        let panel = CalendarPanel(contentRect:NSRect(x:40,y:40,width:420,height:760),
                                  styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        defer { panel.orderOut(nil); panel.contentView = nil }
        panel.contentView = NSHostingView(rootView:WorkspaceView().environmentObject(state).environment(\.accessibilityEnabled,true))
        panel.makeKeyAndOrderFront(nil)
        precondition(waitForInterface { panel.isKeyWindow } && press(button("跳到指定日期")))
        let field = searchField("2026-09-30")
        let long = "2026-10-08 " + String(repeating:"日期不完整",count:6000) + "下个工作日"
        pasteSearch(long,into:field)
        precondition(waitForInterface {
            displays("内容过长") && (button("前往") as AnyObject).isAccessibilityEnabled?() == false
        })
        precondition(field.string == long,"Expected \(long.utf8.count) bytes before Return, got \(field.string.utf8.count)")
        let popup = field.window!
        sendSearchKey(field)
        precondition(waitForInterface { state.selected == origin && displays("内容过长") && popup.isVisible },
                     "Expected long text to stay editable, selected \(e.key(state.selected)), visible=\(popup.isVisible)")
        _ = searchField(long)
        capture("long-date-input",in:popup)
        clickSegment("农历")
        _ = searchField("")
        clickSegment("公历")
        let again = searchField(long)
        precondition(displays("内容过长") && state.selected == origin)
        print("PASS: large pasted text remains editable through a calendar switch, and Return cannot accept a valid-looking prefix")

        pasteSearch(String(repeating:" ",count:2000)+"明天",into:again)
        precondition(waitForInterface { displays("2026年10月1日 星期四") && !displays("内容过长") })
        pasteSearch("-3000工作日",into:again)
        precondition(waitForInterface { displays("2015 年调休未收录") && state.selected == origin })
        sendSearchKey(again)
        let expected = state.holidays.addingWorkDays(-2500,to:origin,engine:e)!
        pasteSearch("-2500工作日",into:again)
        precondition(waitForInterface { displays(e.key(expected)) && !displays("调休未收录") && state.selected == origin })
        capture("long-date-workday",in:popup)
        sendSearchKey(again)
        precondition(waitForInterface { state.selected == expected && state.calendarDetail == nil })
        print("PASS: padded shorthand recovers, a distant missing year blocks submission and a valid long workday result commits")
        func clickSegment(_ value: String) { precondition(press(button("跳转历法，" + value))) }
    }

    @MainActor static func checkCalendarShortcuts() {
        let delegate = AppDelegate()
        launchForChecks(delegate)
        let state = delegate.state, panel = delegate.panel!, e = state.engine
        defer {
            delegate.hidePanel()
            delegate.applicationWillTerminate(Notification(name:NSApplication.willTerminateNotification))
            NSStatusBar.system.removeStatusItem(delegate.statusItem)
        }
        func key(_ code: UInt16,_ value: String,_ modifiers: NSEvent.ModifierFlags = [],repeatKey: Bool = false,in target: NSWindow? = nil) {
            NSApp.sendEvent(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:modifiers,
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:(target ?? panel).windowNumber,
                context:nil,characters:value,charactersIgnoringModifiers:value,isARepeat:repeatKey,keyCode:code)!)
        }
        func datePicker(in view: NSView) -> NSDatePicker? {
            if let picker = view as? NSDatePicker { return picker }
            for child in view.subviews {
                if let match = datePicker(in:child) { return match }
            }
            return nil
        }
        let selected = e.date(2026,12,26)
        state.select(selected)
        delegate.showPopover()
        state.comparisonDate = e.date(2027,2,6)
        state.showComparison()
        precondition(waitForInterface {
            panel.isKeyWindow && !delegate.layoutPending && datePicker(in:panel.contentView!) != nil
        },"The open comparison needs a key window and an editable end date")
        let picker = datePicker(in:panel.contentView!)!
        precondition(panel.makeFirstResponder(picker))
        let month = state.month
        key(124,"\u{f703}")
        precondition(state.month == month,"Right arrow in the end date paged \(e.key(month)) to \(e.key(state.month)), responder=\(String(describing:panel.firstResponder))")
        key(123,"\u{f702}")
        precondition(state.month == month && state.selected == selected)
        let previousEnd = state.comparisonDate
        key(126,"\u{f700}")
        precondition(waitForInterface {
            !e.calendar.isDate(previousEnd,inSameDayAs:state.comparisonDate) && state.month == month
        },"The date picker must still edit the date using the Up key")
        key(38,"j",.command)
        precondition(state.calendarDetail == nil)
        print("PASS: arrows edit the comparison date without turning the underlying calendar page")

        panel.makeFirstResponder(nil)
        state.comparison = false
        precondition(waitForInterface { panel.isKeyWindow && datePicker(in:panel.contentView!) == nil && !delegate.layoutPending })
        func openJump(_ expected: String) -> NSTextView {
            key(38,"j",.command)
            var field: NSTextView?
            precondition(waitForInterface {
                field = NSApp.windows.filter { $0.isVisible && $0 !== panel }
                    .compactMap { $0.firstResponder as? NSTextView }.first { $0.isFieldEditor && $0.string == expected }
                return state.calendarDetail == .jump && field != nil
            },"Command-J must focus \(expected), detail=\(String(describing:state.calendarDetail)), key=\(panel.isKeyWindow), responder=\(String(describing:panel.firstResponder))")
            let editor = field!
            precondition(editor.selectedRange() == NSRange(location:0,length:expected.utf16.count),
                         "The whole date should be selected, actual selection \(editor.selectedRange())")
            return editor
        }
        func closeJump(_ input: NSTextView) {
            key(53,"\u{1b}",in:input.window)
            precondition(waitForInterface { state.calendarDetail == nil && panel.isKeyWindow && panel.isVisible })
        }
        key(38,"j",.command,repeatKey:true)
        key(38,"J",[.command,.shift])
        precondition(state.calendarDetail == nil)
        let first = openJump("2026-12-26")
        first.insertText("三九",replacementRange:first.selectedRange())
        key(38,"j",.command,repeatKey:true)
        precondition(first.string == "三九" && state.calendarDetail == .jump)
        closeJump(first)
        precondition(state.selected == selected && state.month == month)
        key(124,"\u{f703}")
        precondition(waitForInterface { e.key(state.month) == "2027-01-01" && !delegate.layoutPending },
                     "Closing the jump should restore normal arrow navigation")
        print("PASS: Command-J selects the date, repeat keys preserve the draft, and Escape restores month navigation")

        let browsed = openJump("2027-01-01")
        browsed.insertText("春节",replacementRange:browsed.selectedRange())
        key(36,"\r",in:browsed.window)
        precondition(waitForInterface {
            state.calendarDetail == nil && e.key(state.selected) == "2027-02-06" && panel.isKeyWindow
        },"An unqualified festival must use the browsed year")
        state.annual = true
        precondition(waitForInterface { state.annual && !delegate.layoutPending })
        let annual = openJump("2027-02-06")
        closeJump(annual)
        precondition(state.annual && e.key(state.selected) == "2027-02-06")
        print("PASS: keyboard search uses the browsed year and cancelling from annual view preserves the date and view")

        state.annual = false
        state.calendarDetail = .terms
        precondition(waitForInterface { state.calendarDetail == .terms && !delegate.layoutPending })
        key(38,"j",.command)
        precondition(state.calendarDetail == .terms)
        state.calendarDetail = nil
        delegate.showSettings()
        precondition(waitForInterface { state.settingsPresented && !delegate.layoutPending })
        key(38,"j",.command)
        precondition(state.calendarDetail == nil && state.settingsPresented)
        print("PASS: Command-J leaves settings, date fields and other popovers in control")
    }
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
