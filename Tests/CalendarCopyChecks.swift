import AppKit
import SwiftUI
import CalendarCore

@MainActor func checkWorkdayCoverage() throws {
    typealias UI = InteractionChecks
    let suite = "org.calendar.coverage-checks." + UUID().uuidString
    let defaults = UserDefaults(suiteName:suite)!
    let pasteboard = NSPasteboard.withUniqueName()
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite,isDirectory:true)
    defer {
        defaults.removePersistentDomain(forName:suite)
        pasteboard.releaseGlobally()
        try? FileManager.default.removeItem(at:folder)
    }
    let state = AppState(defaults:defaults,pasteboard:pasteboard)
    // Reproduce a missing next year even after another annual plan ships.
    state.holidays = HolidayCalendar(years:[2026])
    let day = state.engine.date(2026,12,3)
    let panel = CalendarPanel(contentRect:NSRect(x:40,y:40,width:360,height:190),styleMask:[.borderless],backing:.buffered,defer:false)
    panel.isReleasedWhenClosed = false
    panel.hidesOnDeactivate = false
    panel.animationBehavior = .none
    defer { panel.orderOut(nil); panel.contentView = nil }
    func show(_ source: AppState) {
        let tools = NSHostingView(rootView:CalendarDateComparison().padding(12).background(.background)
            .environmentObject(source).environment(\.accessibilityEnabled,true))
        tools.sizingOptions = []
        panel.contentView = tools
        panel.makeKeyAndOrderFront(nil)
    }
    func click(_ title: String) { UI.precondition(UI.press(UI.button(title)),title) }
    func expect(_ text: String,line: UInt = #line) {
        UI.precondition(waitForInterface { UI.displays(text) },"Expected \(text)",line:line)
    }
    show(state)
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
    let january31 = state.engine.date(1942,1,31), february1 = state.engine.date(1942,2,1)
    let oneDay = "相差 1 天 · 0 周 1 天\n1942 年调休未收录，无法准确计算工作日"
    checkComparison(january31,february1,"起点：1942-01-31\n终点：1942-02-01\n" + oneDay)
    checkComparison(february1,january31,"起点：1942-02-01\n终点：1942-01-31\n" + oneDay)
    print("PASS: January 31 and February 1, 1942 copy as one civil day in either order with unknown workdays")
    checkComparison(state.engine.date(2099,1,1),state.engine.date(2099,1,2),
                    "起点：2099-01-01\n终点：2099-01-02\n相差 1 天 · 0 周 1 天\n2099 年调休未收录，无法准确计算工作日")
    print("PASS: copying a comparison preserves endpoint order, same-day zero, holiday overrides and unknown workdays")

    let yearStart = state.engine.date(2025,12,31,hour:23,minute:59)
    let yearEnd = state.engine.date(2026,12,31,hour:0)
    checkComparison(yearStart,yearEnd,
                    "起点：2025-12-31\n终点：2026-12-31\n相差 365 天 · 52 周 1 天\n其中 248 个工作日（不含较早日期）")
    checkComparison(state.engine.date(2027,1,1),yearStart,
                    "起点：2027-01-01\n终点：2025-12-31\n相差 366 天 · 52 周 2 天\n2027 年调休未收录，无法准确计算工作日")
    print("PASS: the annual comparison excludes the unrecorded start year and reports the missing last year in reverse")
    let published = state.holidays
    var synthetic = published
    for year in 2007..<2026 {
        synthetic.coveredYears.insert(year)
        for (key,holiday) in published.entries {
            synthetic.entries[String(year) + key.dropFirst(4)] = holiday
        }
    }
    state.holidays = synthetic
    let previous = state.engine.date(2006,12,31)
    let interval = "起点：2006-12-31\n终点：2026-12-31\n相差 7305 天 · 1043 周 4 天\n"
    checkComparison(previous,yearEnd,interval + "其中 4789 个工作日（不含较早日期）")
    state.holidays.coveredYears.remove(2019)
    checkComparison(previous,yearEnd,interval + "2019 年调休未收录，无法准确计算工作日")
    state.holidays = published
    print("PASS: changing coverage clears the previous workday result from the same twenty-year comparison")

    state.select(state.engine.date(2026,12,31))
    click("日期工具，日期推算")
    click("单位，工作日")
    expect("2027 年调休未收录")
    UI.precondition(UI.lookup("复制推算结果") == nil && UI.lookup("跳转到推算日期") == nil)
    // The matching text is accessible before the segment animation has settled.
    RunLoop.main.run(until:Date().addingTimeInterval(0.45))
    UI.capture("workday-calculator-missing",in:panel)
    click("方向，向前")
    expect("2026-12-22 星期二")
    click("复制推算结果")
    UI.precondition(pasteboard.string(forType:.string)?.contains("向前推算 7 个工作日") == true)
    click("方向，向后")
    expect("2027 年调休未收录")
    click("单位，自然日")
    expect("2027-01-07 星期四")
    print("PASS: unknown calculator results cannot be copied or visited, reverse and natural day results immediately recover")

    // Serve two annual files in memory. No request leaves the process or touches the user's cache.
    var files: [String:Data] = [:], years: [String:[String:String]] = [:]
    for year in [2022,2024,2025] {
        let names = ["元旦","春节","清明节","劳动节","端午节","中秋节","国庆节"]
        let days = names.enumerated().map { index,name in
            ["date":"\(year)-0\(index+1)-01","name":name,"isOffDay":true] as [String:Any]
        }
        let source = ["title":"测试公告","url":"https://www.gov.cn/notice","documentNumber":"示例","publishedAt":"2023-11-02"]
        let data = try JSONSerialization.data(withJSONObject:["schemaVersion":1,"year":year,"version":"\(year).1",
            "status":"published","timeZone":"Asia/Shanghai","updatedAt":"2025-01-01","sources":[source],"days":days])
        files["\(year).json"] = data
        years[String(year)] = ["version":"\(year).1","path":"years/\(year).json","sha256":HolidayRepository.sha256(data)]
    }
    files["index.json"] = try JSONSerialization.data(withJSONObject:["schemaVersion":1,"region":"CN",
        "timeZone":"Asia/Shanghai","updatedAt":"2025-01-01","years":years])
    @MainActor final class Log {
        var names: [String] = []
        func record(_ name: String) { names.append(name) }
    }
    let log = Log()
    let repository = HolidayRepository(directory:folder,transport:{ [files] request in
        let url = request.url!, name = url.lastPathComponent
        await log.record(name)
        guard let data = files[name] else { throw URLError(.notConnectedToInternet) }
        try await Task.sleep(nanoseconds:100_000_000)
        if name == "2022.json" { throw URLError(.notConnectedToInternet) }
        return (data,HTTPURLResponse(url:url,statusCode:200,httpVersion:nil,headerFields:nil)!)
    })
    let model = AppState(defaults:defaults,pasteboard:pasteboard,holidayRepository:repository)
    let e = model.engine
    model.updateCurrentDay(e.date(2026,9,1))
    model.select(e.date(2023,12,31))
    model.comparisonDate = e.date(2099,1,1)
    show(model)
    expect("2024 年调休未收录")
    RunLoop.main.run(until:Date().addingTimeInterval(0.1))
    UI.precondition(log.names.isEmpty,"A distant endpoint should not trigger annual downloads")
    model.comparisonDate = e.date(2026,1,1)
    expect("正在检查 2024 年")
    click("复制日期对比结果")
    UI.precondition(pasteboard.string(forType:.string)?.contains("2024 年调休未收录") == true)
    expect("正在检查 2025 年")
    expect("其中 ")
    UI.precondition(log.names == ["index.json","2024.json","2025.json"])
    let result = model.holidays.workDays(from:model.selected,to:model.comparisonDate,engine:e)!
    click("复制日期对比结果")
    UI.precondition(pasteboard.string(forType:.string)?.hasSuffix("其中 \(result) 个工作日（不含较早日期）") == true)
    UI.capture("workday-comparison-recovered",in:panel)
    print("PASS: a distant interval stays local, moving the endpoint loads two needed years in order and updates the clipboard")

    model.select(e.date(2023,12,30))
    UI.precondition(waitForInterface {
        FileManager.default.fileExists(atPath:folder.appendingPathComponent("2023.json").path) && UI.displays("2023 年调休未收录")
    })
    click("复制日期对比结果")
    UI.precondition(pasteboard.string(forType:.string)?.contains("2023 年调休未收录") == true)
    UI.capture("workday-comparison-missing",in:panel)
    model.comparisonDate = model.selected
    expect("其中 0 个工作日")
    UI.precondition(!UI.displays("调休未收录") && log.names.count == 3)
    print("PASS: an unavailable earlier year names the gap, and a same-day comparison clears it without another request")

    model.select(e.date(2022,12,20))
    UI.precondition(waitForInterface { UI.displays("正在检查 2022 年") && log.names.last == "2022.json" })
    model.select(e.date(2026,10,1))
    model.comparisonDate = e.date(2026,10,10)
    expect("其中 3 个工作日")
    UI.precondition(waitForInterface {
        FileManager.default.fileExists(atPath:folder.appendingPathComponent("2022.json").path)
    })
    click("复制日期对比结果")
    UI.precondition(!UI.displays("2022 年调休") && pasteboard.string(forType:.string)?.contains("其中 3 个工作日") == true)
    model.select(e.date(2022,12,20))
    expect("2022 年调休未收录")
    UI.precondition(log.names.count == 4)
    print("PASS: switching dates while a lookup fails leaves the new interval intact and reuses the failed lookup cooldown")
}

@MainActor func checkCalendarCopies() {
    let suite = "org.calendar.copy-checks." + UUID().uuidString
    let defaults = UserDefaults(suiteName:suite)!
    let pasteboard = NSPasteboard.withUniqueName()
    defer { defaults.removePersistentDomain(forName:suite); pasteboard.releaseGlobally() }
    var legacy = Preferences()
    legacy.showSanFu = nil
    legacy.showWinterNine = nil
    legacy.accent = "purple"
    defaults.set(try! JSONEncoder().encode(legacy),forKey:"preferences.v1")
    let state = AppState(defaults:defaults,pasteboard:pasteboard)
    InteractionChecks.precondition(state.preferences.accent == "purple" && state.preferences.showSanFu == nil)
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
    let before = pasteboard.changeCount
    state.copy("   ",date:day)
    state.copy("[ · {term}]",date:day)
    precondition(pasteboard.changeCount == before && pasteboard.string(forType:.string) == "2026年12月3日 星期四")
    state.preferences.showNotes = false
    precondition(InteractionChecks.press(InteractionChecks.button("添加 / 编辑当天小记")))
    precondition(state.noteEditorDate == day && !AppState(defaults:defaults).preferences.showNotes)
    print("PASS: empty formats preserve the clipboard and a temporary note respects the hidden detail preference")
    print("PASS: the date cell action copies its Chinese date and weekday even when another month is selected")

    let tools = NSHostingView(rootView:CalendarDateComparison().padding(12).background(.background)
        .environmentObject(state).environment(\.accessibilityEnabled,true))
    tools.sizingOptions = []
    panel.contentView = tools
    panel.setContentSize(NSSize(width:390,height:190))
    let january31 = state.engine.date(1942,1,31)

    func click(_ title: String) {
        InteractionChecks.precondition(InteractionChecks.press(InteractionChecks.button(title)),title)
    }
    state.select(state.engine.date(2026,9,30))
    state.comparisonDate = state.engine.date(2026,12,31)
    let origin = state.selected, browsed = state.month
    func endpointField(_ value: String) -> NSTextView {
        var field: NSTextView?
        InteractionChecks.precondition(waitForInterface {
            field = NSApp.windows.filter { $0.isVisible && $0 !== panel }.compactMap { $0.firstResponder as? NSTextView }
                .first { $0.isFieldEditor && $0.string == value }
            return field != nil
        },"Expected the focused endpoint field to contain \(value)")
        return field!
    }
    @discardableResult func pasteEndpoint(_ query: String,replacing draft: String? = nil) -> NSTextView {
        if draft == nil { click("查找终点") }
        let field = endpointField(draft ?? state.engine.key(state.comparisonDate))
        field.selectAll(nil)
        pasteboard.clearContents()
        InteractionChecks.precondition(pasteboard.setString(query,forType:.string) &&
            field.readSelection(from:pasteboard,type:.string) && field.string == query,"Could not paste \(query)")
        return field
    }
    func submitEndpoint(_ field: NSTextView,escape: Bool = false) {
        let key = escape ? "\u{1b}" : "\r"
        NSApp.sendEvent(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,
            windowNumber:field.window!.windowNumber,context:nil,characters:key,charactersIgnoringModifiers:key,
            isARepeat:false,keyCode:escape ? 53 : 36)!)
    }
    func expectEndpoint(_ date: String) {
        InteractionChecks.precondition(waitForInterface {
            state.engine.key(state.comparisonDate) == date && state.selected == origin && state.month == browsed &&
                state.calendarDetail == nil && InteractionChecks.lookup("设为终点") == nil
        },"Expected only the comparison endpoint to change to \(date) and the search to close")
    }
    pasteEndpoint("2026-09-30")
    InteractionChecks.precondition(waitForInterface { hasDetail("与起点同一天") })
    let impossible = pasteEndpoint("2026-02-29",replacing:"2026-09-30")
    submitEndpoint(impossible)
    InteractionChecks.precondition(waitForInterface {
        !hasDetail("与起点同一天") && hasDetail("请输入 1901—2100 年内的有效日期，例如 2028-02-29。") &&
            state.engine.key(state.comparisonDate) == "2026-12-31"
    },"An invalid endpoint must clear the prior distance and preserve the committed end")
    let saturday = pasteEndpoint("2026-10-10",replacing:"2026-02-29")
    InteractionChecks.precondition(waitForInterface { hasDetail("比起点晚 10 天") })
    submitEndpoint(saturday)
    print("PASS: endpoint previews distinguish the same day, invalid input and a later day without changing the start")
    expectEndpoint("2026-10-10")
    click("复制日期对比结果")
    InteractionChecks.precondition(pasteboard.string(forType:.string) ==
        "起点：2026-09-30\n终点：2026-10-10\n相差 10 天 · 1 周 3 天\n其中 3 个工作日（不含较早日期）")
    InteractionChecks.capture("endpoint-comparison",in:panel)
    print("PASS: a pasted endpoint includes the Saturday makeup day in the copied three-workday comparison")

    pasteEndpoint("三九")
    click("跳转历法，农历")
    InteractionChecks.precondition(waitForInterface { hasDetail("2027-01-09 星期六") && hasDetail("比起点晚 101 天") })
    click("跳转历法，公历")
    let winterField = endpointField("三九")
    RunLoop.main.run(until:Date().addingTimeInterval(0.35))
    InteractionChecks.capture("endpoint-search",in:winterField.window!)
    click("设为终点")
    expectEndpoint("2027-01-09")
    let cancel = pasteEndpoint("春节")
    InteractionChecks.precondition(waitForInterface {
        InteractionChecks.elements().contains {
            $0.label.contains("2027-02-06") ||
                (InteractionChecks.attribute("accessibilityValue",of:$0.element) as? String)?.contains("2027-02-06") == true
        }
    },"Unqualified festivals must use the endpoint year")
    submitEndpoint(cancel,escape:true)
    expectEndpoint("2027-01-09")
    print("PASS: the winter endpoint survives lunar conversion and Escape discards a festival preview for its year")

    submitEndpoint(pasteEndpoint("2023年腊八节"))
    InteractionChecks.precondition(waitForInterface {
        hasDetail("2023 年没有腊八节") && state.engine.key(state.comparisonDate) == "2027-01-09"
    },"An absent festival must not replace the endpoint")
    let twoDates = pasteEndpoint("2022年腊八节",replacing:"2023年腊八节")
    for (key,distance) in [("2022-01-10",1724),("2022-12-30",1370)] {
        let option = InteractionChecks.button("设为终点，腊八节，" + key)
        InteractionChecks.precondition(InteractionChecks.attribute("accessibilityValue",of:option) as? String == "比起点早 \(distance) 天")
    }
    InteractionChecks.capture("endpoint-two-distances",in:twoDates.window!)
    click("设为终点，腊八节，2022-12-30")
    expectEndpoint("2022-12-30")
    print("PASS: reopening retains the endpoint and the second Laba date updates only the comparison")

    let firstDate = pasteEndpoint("1901-01-01")
    InteractionChecks.precondition(waitForInterface { hasDetail("比起点早 45928 天") })
    InteractionChecks.capture("endpoint-long-distance",in:firstDate.window!)
    click("取消")
    expectEndpoint("2022-12-30")
    pasteEndpoint("2028-02-29")
    state.calendarSession = UUID()
    expectEndpoint("2022-12-30")
    print("PASS: cancelling an endpoint or closing the calendar discards the unconfirmed value")

    let originalToday = state.currentDay
    state.updateCurrentDay(state.engine.date(2026,7,14))
    let nextSummer = pasteEndpoint("下次初伏")
    InteractionChecks.precondition(waitForInterface { hasDetail("距今天还有 1 天") && hasDetail("比起点早 77 天") })
    submitEndpoint(nextSummer,escape:true)
    expectEndpoint("2022-12-30")
    let nextTerm = pasteEndpoint("下个立秋")
    InteractionChecks.precondition(waitForInterface { hasDetail("距今天还有 24 天") && hasDetail("比起点早 54 天") })
    RunLoop.main.run(until:Date().addingTimeInterval(0.35))
    InteractionChecks.capture("endpoint-next-term",in:nextTerm.window!)
    submitEndpoint(nextTerm)
    expectEndpoint("2026-08-07")
    print("PASS: the next San Fu can be discarded and the next solar term sets only the endpoint relative to today")

    state.updateCurrentDay(state.engine.date(2026,12,28))
    let pastSunday = pasteEndpoint("上周日")
    InteractionChecks.precondition(waitForInterface {
        hasDetail("终点 2026年12月27日 星期日") && hasDetail("比起点晚 88 天")
    })
    submitEndpoint(pastSunday,escape:true)
    expectEndpoint("2026-08-07")
    let afterNext = pasteEndpoint("下下周一")
    InteractionChecks.precondition(waitForInterface {
        hasDetail("终点 2027年1月11日 星期一") && hasDetail("比起点晚 103 天")
    })
    submitEndpoint(afterNext)
    expectEndpoint("2027-01-11")
    click("复制日期对比结果")
    InteractionChecks.precondition(pasteboard.string(forType:.string)?.hasPrefix(
        "起点：2026-09-30\n终点：2027-01-11\n相差 103 天 · 14 周 5 天\n") == true)
    state.updateCurrentDay(originalToday)
    print("PASS: relative weekdays use today, keep the comparison start, allow cancellation and copy the new end across years")

    click("日期工具，日期推算")
    click("单位，工作日")
    InteractionChecks.precondition(waitForInterface {
        guard let button = InteractionChecks.lookup("复制推算结果"), InteractionChecks.press(button) else { return false }
        return pasteboard.string(forType:.string)?.contains("结果：2026-10-15") == true
    },"Seven workdays must skip the National Day holiday and count Saturday October 10")
    RunLoop.main.run(until:Date().addingTimeInterval(0.5))
    InteractionChecks.capture("calendar-calculator",in:panel)
    click("跳转到推算日期")
    InteractionChecks.precondition(state.engine.key(state.selected) == "2026-10-15")
    print("PASS: the calculator copies a holiday-adjusted result and jumps to the right day")

    func showCalendar(_ date: Date) {
        state.select(date)
        let calendar = NSHostingView(rootView:VStack(spacing:12) {
            CalendarMonthGrid(month:date,hoverEnabled:false)
            CalendarDateDetails()
        }.padding(16).frame(maxWidth:.infinity,maxHeight:.infinity).background(.background)
            .environmentObject(state).environment(\.accessibilityEnabled,true)
            .transaction { if state.availableHeight < 400 { $0.disablesAnimations = true } })
        calendar.sizingOptions = []
        panel.contentView = calendar
        panel.setContentSize(NSSize(width:390,height:450))
    }
    func dayLabel(_ prefix: String) -> String {
        InteractionChecks.elements().first { $0.label.hasPrefix(prefix) }?.label ?? ""
    }
    func hasDetail(_ text: String) -> Bool {
        InteractionChecks.elements().contains {
            $0.label == text || InteractionChecks.attribute("accessibilityValue",of:$0.element) as? String == text
        }
    }
    let originalProgress = state.preferences.showDayProgress
    state.preferences.showDayProgress = true
    showCalendar(january31)
    InteractionChecks.precondition(waitForInterface {
        InteractionChecks.elements().contains {
            $0.label.hasPrefix("距立春还有4天") ||
                (InteractionChecks.attribute("accessibilityValue",of:$0.element) as? String)?.hasPrefix("距立春还有4天") == true
        }
    },"January 31, 1942 should be four civil days before the start of spring")
    InteractionChecks.capture("civil-history",in:panel)
    state.preferences.showDayProgress = originalProgress
    print("PASS: historical date details count four days to the start of spring")

    let solstice = state.engine.date(2026,12,22)
    showCalendar(solstice)
    InteractionChecks.precondition(waitForInterface {
        let label = dayLabel("2026年12月22日")
        return label.contains("冬至") && label.contains("一九第1天") && dayLabel("2026年12月31日").contains("二九第1天")
    },"Winter markers must coexist with solar terms")
    InteractionChecks.capture("winter-calendar",in:panel)
    click("2026年12月31日")
    InteractionChecks.precondition(waitForInterface {
        state.engine.key(state.selected) == "2026-12-31" && hasDetail("二九第1天")
    },"Date details should follow the selected winter day")
    state.preferences.lunar = false
    state.preferences.festivals = false
    let week = (0..<7).map { state.engine.addingDays($0,to:state.engine.date(2026,12,28)) }[...]
    InteractionChecks.precondition(state.weekLayout(week).secondaryLabels)
    state.preferences.showWinterNine = false
    InteractionChecks.precondition(!state.weekLayout(week).secondaryLabels)
    InteractionChecks.precondition(waitForInterface {
        let label = dayLabel("2026年12月22日")
        return label.contains("冬至") && !label.contains("一九")
    })
    print("PASS: solstice and winter markers, daily detail, hidden lunar labels and opt-out in the native calendar")

    click("查看全年假期与补班")
    click("复制全年假期安排")
    let year = pasteboard.string(forType:.string) ?? ""
    InteractionChecks.precondition(year.contains("2026-10-01") && year.contains("2026-10-07") && year.contains("2026-10-10") && year.contains("调休补班"),year)
    let engine = state.engine
    let periods = state.holidays.periods(in:2026,engine:engine)
    InteractionChecks.precondition(periods.count == 13,"Expected seven holidays and six makeup days")
    let buttons = Set(InteractionChecks.elements().filter {
        InteractionChecks.attribute("accessibilityRole",of:$0.element) as? String == "AXButton"
    }.map(\.label))
    var expectedYear = ["2026 年假期与补班"]
    for period in periods {
        let title = period.names.joined(separator:"、")
        let days = engine.days(from:period.start,to:period.end) + 1
        let interval = days == 1 ? engine.format(period.start,"M/d EEE")
            : engine.format(period.start,"M/d") + "–" + engine.format(period.end,"M/d") + " · \(days) 天"
        for action in ["查看","复制"] {
            let label = action + title + "，" + interval
            InteractionChecks.precondition(buttons.contains(label),"Missing holiday button \(label)")
        }
        var dates = engine.format(period.start,"yyyy-MM-dd EEE")
        if days > 1 { dates += " 至 " + engine.format(period.end,"yyyy-MM-dd EEE") + "（\(days) 天）" }
        expectedYear.append(period.status.rawValue + " · " + title + " · " + dates)
    }
    InteractionChecks.precondition(year == expectedYear.joined(separator:"\n"),"Unexpected annual holiday copy: \(year)")
    print("PASS: all 13 holiday rows preserve their view and copy labels and the exact annual text")
    if let overview = NSApp.windows.first(where:{ $0.isVisible && $0 !== panel && $0.frame.width >= 320 && $0.frame.width < 385 }) {
        InteractionChecks.capture("calendar-holidays",in:overview)
    }
    let beforeBrowsing = state.selected
    click("上一年假期")
    InteractionChecks.precondition(waitForInterface {
        guard let copy = InteractionChecks.lookup("复制全年假期安排") else { return false }
        return (copy as AnyObject).isAccessibilityEnabled?() == false && hasDetail("该年份调休安排未收录")
    },"The unavailable 2025 schedule must disable annual copying")
    click("回到所选假期年度")
    InteractionChecks.precondition(waitForInterface {
        guard let copy = InteractionChecks.lookup("复制全年假期安排") else { return false }
        return (copy as AnyObject).isAccessibilityEnabled?() == true && state.selected == beforeBrowsing && hasDetail("2026 年假期与补班")
    },"Returning to 2026 should restore copying without changing the selected day")
    click("查看春节")
    InteractionChecks.precondition(waitForInterface {
        state.engine.key(state.selected) == "2026-02-15" && InteractionChecks.lookup("复制全年假期安排") == nil
    })
    print("PASS: annual holiday overview opens, copies both rest and work days, and jumps to the chosen period")

    // Keep lunar, festival and winter labels off to isolate the summer markers.
    state.preferences.material = "solid"
    showCalendar(state.engine.date(2026,7,15))
    InteractionChecks.precondition(waitForInterface {
        dayLabel("2026年7月15日").contains("初伏第1天") && dayLabel("2026年7月25日").contains("中伏第1天")
    })
    showCalendar(state.engine.date(2026,8,14))
    let summerWeek = (0..<7).map { state.engine.date(2026,8,10 + $0) }[...]
    InteractionChecks.precondition(state.weekLayout(summerWeek).secondaryLabels)
    InteractionChecks.precondition(waitForInterface {
        let after = dayLabel("2026年8月24日")
        return dayLabel("2026年8月14日").contains("末伏第1天") && !after.isEmpty && !after.contains("伏")
    })
    click("2026年8月13日")
    InteractionChecks.precondition(waitForInterface {
        dayLabel("2026年8月13日").contains("中伏第20天（7月25日至8月13日，共20天）") && hasDetail("中伏第20天")
    })
    state.preferences.lunar = true
    state.preferences.festivals = true
    RunLoop.main.run(until:Date().addingTimeInterval(0.2))
    InteractionChecks.capture("sanfu-calendar",in:panel)
    state.preferences.lunar = false
    state.preferences.festivals = false
    state.preferences.showWinterNine = true
    state.preferences.showSanFu = false
    InteractionChecks.precondition(!state.weekLayout(summerWeek).secondaryLabels)
    InteractionChecks.precondition(waitForInterface {
        let label = dayLabel("2026年8月13日")
        return !label.isEmpty && !label.contains("中伏") && !hasDetail("中伏第20天")
    })
    InteractionChecks.precondition(AppState(defaults:defaults).preferences.showSanFu == false)
    state.preferences.showSanFu = true
    showCalendar(state.engine.date(2035,8,7))
    InteractionChecks.precondition(waitForInterface {
        let label = dayLabel("2035年8月7日")
        return label.contains("立秋") && label.contains("末伏第1天")
    })
    InteractionChecks.capture("sanfu-autumn",in:panel)
    showCalendar(solstice)
    InteractionChecks.precondition(waitForInterface { dayLabel("2026年12月22日").contains("一九第1天") })
    print("PASS: San Fu starts, long middle period, end date and independent summer/winter toggles")

    func openSeason(_ title: String,kind: String,image: String) {
        click(title)
        var overview: NSWindow?
        InteractionChecks.precondition(waitForInterface {
            guard InteractionChecks.lookup("复制全部" + kind) != nil else { return false }
            overview = NSApp.windows.first { $0.isVisible && $0 !== panel && (340..<390).contains($0.frame.width) }
            return overview != nil
        },"Expected a separate \(kind) popover from \(title)")
        InteractionChecks.capture(image,in:overview!)
    }
    func checkCopy(_ button: String,lines: Int,_ expected: String...,line: UInt = #line) {
        let previous = pasteboard.changeCount
        click(button)
        let text = pasteboard.string(forType:.string) ?? ""
        InteractionChecks.precondition(pasteboard.changeCount != previous && text.split(separator:"\n").count == lines &&
            expected.allSatisfy { text.contains($0) },"\(button) expected \(expected), got \(text)",line:line)
    }
    func jumpToSeason(_ name: String,_ day: String) {
        click("查看" + name + "，" + day)
        InteractionChecks.precondition(waitForInterface {
            state.engine.key(state.selected) == day && InteractionChecks.lookup("上一年时令") == nil
        },"Viewing \(name) should select \(day) and dismiss the season popover")
    }

    showCalendar(state.engine.date(2027,1,10))
    openSeason("三九第2天",kind:"数九",image:"season-winter")
    checkCopy("复制全部数九",lines:10,"2026 年冬至起","一九 · 2026-12-22 至 2026-12-30（9 天）","九九 · 2027-03-04 至 2027-03-12（9 天）")
    click("上一年时令")
    checkCopy("复制全部数九",lines:10,"一九 · 2025-12-21 至 2025-12-29（9 天）")
    click("时令，三伏")
    checkCopy("复制全部三伏",lines:4,"初伏 · 2027-07-")
    click("时令，数九")
    jumpToSeason("一九","2026-12-22")
    print("PASS: January opens the previous solstice, year changes copy nine spans and switching seasons resets the year")

    showCalendar(state.engine.date(2026,5,12))
    openSeason("三伏与数九总览",kind:"三伏",image:"season-summer")
    checkCopy("复制全部三伏",lines:4,"2026 年三伏","中伏 · 2026-07-25 至 2026-08-13（20 天）")
    checkCopy("复制初伏，",lines:1,"初伏 · 2026-07-15 至 2026-07-24（10 天）")
    click("上一年时令")
    checkCopy("复制全部三伏",lines:4,"中伏 · 2025-07-30 至 2025-08-08（10 天）")
    click("下一年时令")
    jumpToSeason("中伏","2026-07-25")
    print("PASS: May opens San Fu, copies a single row and both middle-period lengths, and jumps to the first day")

    let termButton = "查看二十四节气总览"
    func openTerms() -> NSWindow {
        click(termButton)
        var overview: NSWindow?
        InteractionChecks.precondition(waitForInterface {
            guard InteractionChecks.lookup("复制全年节气") != nil else { return false }
            overview = NSApp.windows.first { $0.isVisible && $0 !== panel && (366..<401).contains($0.frame.width) }
            return overview != nil
        },"The solar-term overview should open in its own popover")
        return overview!
    }
    func currentTerm(_ label: String) -> Bool {
        guard let button = InteractionChecks.lookup("查看" + label) else { return false }
        return InteractionChecks.attribute("accessibilityValue",of:button) as? String == "所选日期所在节气"
    }
    func jumpToTerm(_ name: String,_ date: String) {
        click("查看" + name + "，" + date)
        InteractionChecks.precondition(waitForInterface {
            state.selected == state.engine.supportedDate(from:date) && InteractionChecks.lookup("复制全年节气") == nil
        },"Selecting \(name) should jump to \(date) and dismiss the overview")
    }

    let february = state.engine.date(2026,2,10)
    state.preferences.lunar = true
    state.preferences.festivals = true
    showCalendar(february)
    _ = InteractionChecks.button(termButton)
    InteractionChecks.capture("term-calendar",in:panel)
    state.preferences.showSanFu = false
    state.preferences.showWinterNine = false
    state.preferences.showDayProgress = false
    let overview = openTerms()
    InteractionChecks.precondition(waitForInterface { currentTerm("立春，2026-02-04") },
                                   "February 10 belongs to 立春 even with seasonal markers and daily progress off")
    InteractionChecks.capture("term-overview",in:overview)
    let terms = SolarTerms.events(year:2026,engine:state.engine)
    let rows = terms.map { $0.name + " · " + state.engine.key($0.date) + " 约" + $0.localTime(engine:state.engine) + "（北京时间）" }
    checkCopy("复制立春，2026-02-04",lines:1,rows[2])
    checkCopy("复制全年节气",lines:25,"2026 年二十四节气 · 北京时间（估算）\n" + rows.joined(separator:"\n"))
    click("下一年节气")
    checkCopy("复制全年节气",lines:25,"2027 年二十四节气","立春 · 2027-02-")
    InteractionChecks.precondition(state.selected == february,"Browsing and copying another year must preserve the selected day")
    click("上一年节气")
    jumpToTerm("立春","2026-02-04")
    print("PASS: solar terms stay accessible with seasonal labels off, highlight the active term, copy all 24 rows and jump")

    let january = state.engine.date(2027,1,2)
    showCalendar(january)
    _ = openTerms()
    click("所选日 · 2026 年冬至")
    InteractionChecks.precondition(waitForInterface { currentTerm("冬至，2026-12-22") && state.selected == january },
                                   "Early January should highlight the previous year's winter solstice")
    jumpToTerm("冬至","2026-12-22")
    state.availableHeight = 390
    showCalendar(solstice)
    let short = openTerms()
    func termScroll(_ view: NSView) -> NSScrollView? {
        (view as? NSScrollView) ?? view.subviews.lazy.compactMap(termScroll).first
    }
    InteractionChecks.precondition(waitForInterface {
        guard let scroll = short.contentView.flatMap(termScroll), let document = scroll.documentView else { return false }
        return short.frame.height <= state.availableHeight && scroll.documentVisibleRect.minY > 0 &&
            scroll.documentVisibleRect.maxY >= document.bounds.maxY - 2
    },"The short overview must fit the screen and reveal December's winter solstice")
    InteractionChecks.capture("term-short",in:short)
    checkCopy("复制全年节气",lines:25,rows.last!)
    state.calendarSession = UUID()
    InteractionChecks.precondition(waitForInterface { InteractionChecks.lookup("复制全年节气") == nil },
                                   "Leaving the calendar must dismiss the solar-term overview")
    print("PASS: January retains the prior winter solstice and a short popover can copy all 24 terms")
    state.availableHeight = 900
    for (year,direction) in [(1901,"上一年节气"),(2100,"下一年节气")] {
        let day = state.engine.date(year,1,1)
        showCalendar(day)
        _ = openTerms()
        let control = InteractionChecks.button(direction)
        InteractionChecks.precondition((control as AnyObject).isAccessibilityEnabled?() == false)
        state.calendarDetail = nil
        InteractionChecks.precondition(waitForInterface {
            InteractionChecks.lookup("复制全年节气") == nil && panel.isVisible && state.selected == day
        },"Closing the overview at the year limit must preserve the date")
    }
    print("PASS: term year limits disable further browsing without moving the selected date")
    state.preferences.showSanFu = true
    state.preferences.showWinterNine = true
    showCalendar(state.engine.date(2026,11,28))
    state.month = state.engine.date(2026,12,1)
    _ = InteractionChecks.button("三伏与数九总览")
    InteractionChecks.capture("term-cross-month",in:panel)

    func checkOverlap(_ date: Date,_ detail: String,season: String? = nil,image: String) {
        let title = state.engine.format(date,"yyyy年M月d日")
        let names = detail.components(separatedBy:" · ")
        showCalendar(state.engine.addingDays(1,to:date))
        let sixWeeks = state.engine.monthDays(date,mondayFirst:state.preferences.mondayFirst).count == 42
        panel.setContentSize(NSSize(width:390,height:sixWeeks ? 510 : 465))
        click(title)
        InteractionChecks.precondition(waitForInterface {
            let label = dayLabel(title)
            guard state.engine.calendar.isDate(state.selected,inSameDayAs:date),
                  names.allSatisfy({ label.contains($0) }), hasDetail(detail) else { return false }
            guard let season else { return true }
            return label.contains(season) && InteractionChecks.lookup(season) != nil
        },"\(title) should expose every name in the grid and show \(detail) in the selected date details")
        InteractionChecks.capture(image,in:panel)
    }
    state.preferences.festivals = true
    checkOverlap(state.engine.date(2020,10,1),"中秋节 · 国庆节",image:"calendar-double")
    click("2020年10月2日")
    InteractionChecks.precondition(waitForInterface {
        state.engine.key(state.selected) == "2020-10-02" && !hasDetail("中秋节 · 国庆节")
    },"Selecting an ordinary date should clear the previous double festival")
    checkOverlap(state.engine.date(2027,8,8),"七夕 · 立秋",image:"calendar-term-festival")
    checkOverlap(state.engine.date(2038,2,4),"春节 · 立春",season:"六九第1天",image:"calendar-triple")
    let tripleWeek = (1...7).map { state.engine.date(2038,2,$0) }[...]
    let expanded = state.weekLayout(tripleWeek)
    InteractionChecks.precondition(expanded.seasonLine)
    let start = state.engine.date(2038,2,4)
    for column in 0..<7 {
        let row = (0..<7).map { state.engine.addingDays($0 - column,to:start) }[...]
        InteractionChecks.precondition(state.weekLayout(row).seasonLine,
                                       "A seasonal start in column \(column) must keep its line")
    }
    let following = (1...7).map { state.engine.addingDays($0,to:start) }[...]
    InteractionChecks.precondition(!state.weekLayout(following).seasonLine)
    state.preferences.termIcons = true
    InteractionChecks.precondition(state.weekLayout(tripleWeek).icons && !state.weekLayout(following).icons)
    state.preferences.termIcons = false
    print("PASS: week layout retains a triple label in every start column and limits term icons to the right week")
    state.preferences.festivals = false
    let ordinary = state.weekLayout(tripleWeek)
    InteractionChecks.precondition(!ordinary.seasonLine && expanded.height == ordinary.height + 12)
    InteractionChecks.precondition(waitForInterface {
        let label = dayLabel("2038年2月4日")
        return !label.contains("春节") && label.contains("立春") && label.contains("六九第1天") &&
            !hasDetail("春节 · 立春") && InteractionChecks.lookup("六九第1天") != nil
    },"Hiding festivals should remove Spring Festival and retain 立春 and the winter progress button")
    print("PASS: coincident festivals, solar terms and winter markers remain accessible and clear on date or preference changes")

    // The in-process AppKit AX tree exposes only the scroller for a SwiftUI ScrollView.
    // Check the same buttons at full height and send real clicks to the short viewport below.
    func checkSelectedRow(_ title: String,_ expected: String) {
        let button = InteractionChecks.button(title)
        InteractionChecks.precondition(InteractionChecks.attribute("accessibilityValue",of:button) as? String == expected)
    }
    let march = state.engine.date(2027,3,10)
    showCalendar(march)
    click("九九第7天")
    checkSelectedRow("查看九九，2027-03-04","所选日期所在时段")
    jumpToSeason("九九","2027-03-04")
    let makeup = state.engine.date(2026,10,10)
    showCalendar(makeup)
    click("查看全年假期与补班")
    checkSelectedRow("查看调休补班，10/10","所选日期所在安排")
    checkCopy("复制调休补班，10/10",lines:1,"班 · 调休补班 · 2026-10-10")
    click("查看调休补班，10/10")
    InteractionChecks.precondition(waitForInterface { InteractionChecks.lookup("复制全年假期安排") == nil })
    print("PASS: the selected winter period and makeup workday expose their selected state and individual actions")

    state.availableHeight = 350
    @discardableResult func shortList(_ image: String? = nil,line: UInt = #line) -> NSScrollView {
        var scroll: NSScrollView?
        let visible = waitForInterface {
            guard let overview = NSApp.windows.first(where:{ $0.isVisible && $0 !== panel && (320..<390).contains($0.frame.width) }),
                  let view = overview.contentView.flatMap(termScroll), let document = view.documentView else { return false }
            scroll = view
            let viewport = view.documentVisibleRect
            return overview.frame.height <= state.availableHeight && viewport.minY > 0 && viewport.maxY >= document.bounds.maxY - 2
        }
        if let image, let window = scroll?.window { InteractionChecks.capture(image,in:window) }
        InteractionChecks.precondition(visible,"Expected the end of the list in the short popover",line:line)
        return scroll!
    }
    func clickShortRow(_ scroll: NSScrollView,fromBottom offset: CGFloat,expected: String,line: UInt = #line) {
        let window = scroll.window!
        let area = scroll.contentView.convert(scroll.contentView.bounds,to:nil)
        let point = NSPoint(x:area.midX,y:area.minY + offset)
        for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
            let event = NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:type == .leftMouseDown ? 1 : 0)!
            NSApp.postEvent(event,atStart:false)
        }
        InteractionChecks.precondition(waitForInterface {
            state.selected == state.engine.supportedDate(from:expected) && !window.isVisible
        },"Click at \(point) should jump to \(expected), got \(state.selected)",line:line)
    }
    showCalendar(march)
    click("九九第7天")
    shortList("season-short")
    click("上一年时令")
    checkCopy("复制全部数九",lines:10,"2025 年冬至起")
    click("回到所选数九年度")
    checkCopy("复制全部数九",lines:10,"2026 年冬至起","九九 · 2027-03-04 至 2027-03-12")
    InteractionChecks.precondition(state.selected == march,"Browsing solstice years must preserve March 10")
    clickShortRow(shortList(),fromBottom:15,expected:"2027-03-04")
    print("PASS: the short winter overview reveals 九九 on open and after returning to the preceding solstice year")

    showCalendar(makeup)
    click("查看全年假期与补班")
    shortList("holiday-short")
    click("上一年假期")
    click("回到所选假期年度")
    InteractionChecks.precondition(state.selected == makeup,"Browsing holiday years must preserve the selected makeup day")
    clickShortRow(shortList(),fromBottom:14,expected:"2026-10-10")
    showCalendar(state.engine.date(2026,10,4))
    click("查看全年假期与补班")
    clickShortRow(shortList("holiday-short-range"),fromBottom:48,expected:"2026-10-01")
    print("PASS: short holiday overviews restore the makeup day and jump from the middle of National Day to its start")
}

@MainActor func checkMakeupCountdown() {
    let suite = "org.calendar.makeup-checks." + UUID().uuidString
    let defaults = UserDefaults(suiteName:suite)!
    let state = AppState(defaults:defaults)
    let e = state.engine
    let panel = CalendarPanel(contentRect:NSRect(x:40,y:40,width:390,height:470),
                              styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
    panel.isReleasedWhenClosed = false
    panel.hidesOnDeactivate = false
    panel.animationBehavior = .none
    defer {
        panel.orderOut(nil)
        panel.contentView = nil
        defaults.removePersistentDomain(forName:suite)
    }
    func show(_ date: Date,dark: Bool = false) {
        state.select(date)
        let host = NSHostingView(rootView:VStack(spacing:12) {
            CalendarMonthGrid(month:date,hoverEnabled:false)
            CalendarDateDetails()
        }.padding(16).frame(maxWidth:.infinity,maxHeight:.infinity).background(.background)
            .environmentObject(state).environment(\.colorScheme,dark ? .dark : .light).environment(\.accessibilityEnabled,true))
        host.sizingOptions = []
        panel.contentView = host
        panel.makeKeyAndOrderFront(nil)
    }
    let overview = "查看全年假期与补班"
    let reminder = "查看补班日，"
    let lead = "跳到假期首日，"
    func separatedButtons(_ names: [String],line: UInt = #line) {
        let frames = names.map { (InteractionChecks.button($0) as AnyObject).accessibilityFrame!() }
        InteractionChecks.precondition(frames.allSatisfy { $0.width >= 44 && $0.height >= 16 } &&
            zip(frames,frames.dropFirst()).allSatisfy { $0.maxX <= $1.minX + 0.5 },"Expected separate targets: \(frames)",line:line)
    }
    func summary() -> String? {
        guard let button = InteractionChecks.lookup(overview) else { return nil }
        return InteractionChecks.attribute("accessibilityValue",of:button) as? String
    }
    func expect(_ title: String,_ label: String?,line: UInt = #line) {
        InteractionChecks.precondition(waitForInterface {
            guard summary() == title else { return false }
            if let label { return InteractionChecks.lookup(reminder + label) != nil }
            return InteractionChecks.lookup(reminder) == nil
        },"Expected \(title) and \(label ?? "no makeup button"), got \(summary() ?? "-")",line:line)
    }
    let before = e.date(2026,2,13)
    state.updateCurrentDay(before)
    state.preferences.showHolidayCountdown = true
    show(before)
    expect("距春节假期还有 2 天","2026年2月14日 星期六")
    separatedButtons([lead + "春节，2026年2月15日 星期日",overview,reminder])
    InteractionChecks.capture("makeup-before-spring",in:panel)
    InteractionChecks.precondition(InteractionChecks.press(InteractionChecks.button(reminder)))
    expect("当天补班，距春节假期还有 1 天",nil)
    InteractionChecks.precondition(e.key(state.selected) == "2026-02-14")
    state.updateCurrentDay(e.date(2026,2,14))
    expect("今天补班，距春节假期还有 1 天",nil)
    InteractionChecks.capture("makeup-today",in:panel)
    print("PASS: upcoming Saturday jumps to its day, the holiday countdown remains, and today refreshes without a duplicate button")

    InteractionChecks.precondition(InteractionChecks.press(InteractionChecks.button(lead + "春节")))
    expect("春节假期 · 第 1/9 天",nil)
    InteractionChecks.precondition(e.key(state.selected) == "2026-02-15" && InteractionChecks.lookup(lead) == nil)
    state.select(e.date(2026,2,17))
    expect("春节假期 · 第 3/9 天",nil)
    state.select(e.date(2026,2,23))
    expect("春节假期 · 第 9/9 天","2026年2月28日 星期六")
    print("PASS: the countdown opens the first day off on February 15, while Spring Festival itself is day three of nine")

    show(e.date(2026,10,2))
    expect("国庆节假期 · 第 2/7 天",nil)
    state.select(e.date(2026,10,3))
    expect("国庆节假期 · 第 3/7 天","2026年10月10日 星期六")
    InteractionChecks.capture("makeup-during-holiday",in:panel)
    state.preferences.showHolidayCountdown = false
    InteractionChecks.precondition(waitForInterface {
        InteractionChecks.lookup(overview) == nil && InteractionChecks.lookup(reminder) == nil
    })
    state.preferences.showHolidayCountdown = true
    state.select(e.date(2026,10,9))
    InteractionChecks.precondition(waitForInterface { InteractionChecks.lookup(reminder + "2026年10月10日") != nil })
    InteractionChecks.capture("makeup-last",in:panel)
    state.select(e.date(2026,10,10))
    expect("当天补班，距元旦假期还有 83 天",nil)
    state.select(e.date(2026,10,11))
    expect("距元旦假期还有 82 天",nil)
    print("PASS: reminders respect the seven-day boundary, the holiday switch and the new year countdown")

    show(e.date(2026,12,31))
    expect("距元旦假期还有 1 天",nil)
    InteractionChecks.capture("new-year-lead",in:panel)
    InteractionChecks.precondition(InteractionChecks.press(InteractionChecks.button(overview)))
    InteractionChecks.precondition(waitForInterface {
        InteractionChecks.displays("2026 年假期与补班") && InteractionChecks.lookup("查看元旦，1/1") != nil
    })
    state.calendarDetail = nil
    InteractionChecks.precondition(waitForInterface { InteractionChecks.lookup("上一年假期") == nil })
    InteractionChecks.precondition(InteractionChecks.press(InteractionChecks.button(lead + "元旦，2027年1月1日")))
    expect("元旦假期 · 第 1/3 天",nil)
    InteractionChecks.precondition(e.key(state.selected) == "2027-01-01" && e.key(state.month).hasPrefix("2027-01"))
    print("PASS: the yearly overview stays in December's year while the adjacent countdown goes to January of the next year")

    show(e.date(2027,1,30),dark:true)
    expect("距春节假期还有 6 天","2027年1月31日 星期日")
    separatedButtons([lead,overview,reminder])
    InteractionChecks.capture("next-spring-dark",in:panel)
    state.preferences.showHolidayCountdown = false
    InteractionChecks.precondition(waitForInterface {
        InteractionChecks.lookup(lead) == nil && InteractionChecks.lookup(overview) == nil && InteractionChecks.lookup(reminder) == nil
    })
    state.preferences.showHolidayCountdown = true
    show(e.date(2027,2,7))
    expect("春节假期 · 第 3/9 天","2027年2月14日 星期日")
    InteractionChecks.capture("holiday-2027-spring",in:panel)
    InteractionChecks.precondition(InteractionChecks.press(InteractionChecks.button(reminder + "2027年2月14日")))
    expect("当天补班，距清明节假期还有 48 天",nil)
    show(e.date(2027,6,9))
    expect("端午节假期 · 1 天",nil)
    show(e.date(2027,9,15))
    expect("中秋节假期 · 1 天",nil)
    show(e.date(2027,10,10))
    expect("暂无已收录的后续假期",nil)
    print("PASS: the offline 2027 schedule covers both Sunday makeup days, single-day breaks and the end of coverage")

    panel.setContentSize(NSSize(width:350,height:480))
    state.holidays.entries["2026-10-08"] = state.holidays.entries["2026-09-25"]
    show(e.date(2026,10,7))
    expect("国庆节、中秋节假期 · 第 7/8 天","2026年10月10日 星期六")
    separatedButtons([overview,reminder])
    InteractionChecks.capture("combined-holiday",in:panel)
    print("PASS: a narrow panel shows the combined holiday's duration without overlapping the makeup target")

    // A partial next-year record cannot be used to infer the next makeup day.
    state.holidays = HolidayCalendar(years:[2026])
    state.holidays.entries["2027-01-02"] = state.holidays.entries["2026-10-10"]
    show(e.date(2026,12,31))
    expect("暂无已收录的后续假期",nil)
    InteractionChecks.precondition(InteractionChecks.lookup(lead) == nil)
    state.holidays.coveredYears.insert(2027)
    InteractionChecks.precondition(InteractionChecks.press(InteractionChecks.button(reminder + "2027年1月2日 星期六")))
    expect("当天补班",nil)
    InteractionChecks.precondition(e.key(state.selected) == "2027-01-02" &&
        e.calendar.isDate(state.month,equalTo:state.selected,toGranularity:.month))
    print("PASS: a cross-year makeup jump needs complete data and opens the new month")

}

@MainActor func checkHolidaySettings() {
    let suite = "org.calendar.holiday-settings." + UUID().uuidString
    let defaults = UserDefaults(suiteName:suite)!
    let state = AppState(defaults:defaults)
    let panel = CalendarPanel(contentRect:NSRect(x:40,y:40,width:620,height:690),
                              styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
    panel.isReleasedWhenClosed = false
    panel.hidesOnDeactivate = false
    panel.animationBehavior = .none
    defer {
        panel.orderOut(nil)
        panel.contentView = nil
        defaults.removePersistentDomain(forName:suite)
    }
    panel.contentView = NSHostingView(rootView:SettingsView(initialTab:"general")
        .environmentObject(state).environment(\.accessibilityEnabled,true))
    panel.makeKeyAndOrderFront(nil)
    typealias UI = InteractionChecks
    // The scroll area's accessibility children are lazy. Hit-test the visible rows
    // in this isolated window so the test can also exercise the native disclosure.
    func visibleRows() -> [(String,NSObject)] {
        var seen: Set<ObjectIdentifier> = []
        var rows: [(String,NSObject)] = []
        for y in stride(from:540,through:4,by:-6) {
            for x in [33,65] {
                let point = panel.convertPoint(toScreen:NSPoint(x:x,y:y))
                guard let item = panel.contentView!.accessibilityHitTest(point) as? NSObject,
                      seen.insert(ObjectIdentifier(item)).inserted else { continue }
                let title = ["accessibilityLabel","accessibilityTitle","accessibilityValue"].compactMap {
                    UI.attribute($0,of:item) as? String
                }.joined()
                rows.append((title,item))
            }
        }
        return rows
    }
    var disclosure: NSObject?
    UI.precondition(waitForInterface {
        disclosure = visibleRows().first {
            UI.attribute("accessibilityRole",of:$0.1) as? String == "AXDisclosureTriangle" ||
                $0.0.contains("历法、假期与数据说明")
        }?.1
        return disclosure != nil
    },"The General settings disclosure should be visible")
    UI.capture("holiday-settings",in:panel)
    UI.precondition(disclosure.map(UI.press) == true,"The data description must expand")
    UI.precondition(waitForInterface {
        let all = visibleRows().map(\.0).joined()
        return all.contains("内置 2026、2027 年调休") && all.contains("2026 年放假安排通知") &&
            all.contains("2027 年放假安排通知") && all.contains("依据离线星历估算")
    },"Both notices and the current solar-term model should be visible in General")
    // The accessibility tree expands before the native disclosure animation finishes.
    RunLoop.main.run(until:Date().addingTimeInterval(0.45))
    UI.capture("holiday-sources",in:panel)
    print("PASS: Settings shows both official holiday sources and the offline solar term model")
}

@MainActor func checkNoteRecoveryStorage() throws {
    let suite = "org.calendar.recovery-checks." + UUID().uuidString
    let defaults = UserDefaults(suiteName:suite)!
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite,isDirectory:true)
    defer { defaults.removePersistentDomain(forName:suite); try? FileManager.default.removeItem(at:folder) }
    let state = AppState(defaults:defaults)
    let draft = NoteDraft()
    draft.begin(state)
    state.activeNoteDraft = draft
    let local = NoteEntry(date:"2026-12-22",text:"冬至备忘")
    let extra = NoteEntry(date:"2026-12-31",text:"复盘",dueMinutes:540)
    draft.change { $0.entries = [local,NoteEntry(date:"2026-12-23")] }
    var backup = NoteDocument(entries:[local,extra])
    backup.entries[0].text = "旧内容"
    let data = try backup.encoded()
    let plan = try NoteRecovery(backup:data,local:state.noteRecoveryBaseline())
    InteractionChecks.precondition(plan.conflictingEntries == 1 && plan.addedEntries == 1)
    let before = AppState(defaults:defaults).noteDocument
    let snapshot = try state.applyNoteRecovery(plan,backupDirectory:folder)!
    let original = try NoteDocument.decode(Data(contentsOf:snapshot))
    InteractionChecks.precondition(original == before && before.entries.map(\.id) == [local.id])
    InteractionChecks.precondition(!draft.undo.canUndo && draft.document.entries.count == 3)
    let stored = AppState(defaults:defaults).noteDocument
    InteractionChecks.precondition(stored.entries.map(\.text) == ["冬至备忘","复盘"] && stored.entries.last?.dueMinutes == 540)
    let repeatPlan = try NoteRecovery(backup:data,local:state.noteRecoveryBaseline())
    let repeated = try state.applyNoteRecovery(repeatPlan,backupDirectory:folder)
    let files = try FileManager.default.contentsOfDirectory(atPath:folder.path)
    InteractionChecks.precondition(repeated == nil && files.count == 1 && AppState(defaults:defaults).noteDocument == stored)
    print("PASS: JSON recovery snapshots the saved draft, preserves live edits and skips duplicate restores on reload")
    try checkNoteSaveFailure()
}

private final class NoteWriteTestDefaults: UserDefaults {
    var rejectWrites = false
    private(set) var noteWrites = 0
    override func set(_ value: Any?,forKey key: String) {
        if key == "notes.v3" {
            noteWrites += 1
            if rejectWrites { return }
        }
        super.set(value,forKey:key)
    }
}

@MainActor private func checkNoteSaveFailure() throws {
    let suite = "org.calendar.save-failure." + UUID().uuidString
    let defaults = NoteWriteTestDefaults(suiteName:suite)!
    defer { defaults.removePersistentDomain(forName:suite) }
    let state = AppState(defaults:defaults)
    let now = state.engine.date(2026,12,22)
    let entry = NoteEntry(date:"2026-12-22",text:"原稿",dueMinutes:540,now:now)
    let original = NoteDocument(entries:[entry])
    InteractionChecks.precondition(state.saveNotes(original))
    let panel = CalendarPanel(contentRect:NSRect(x:40,y:40,width:380,height:300),styleMask:[.borderless],backing:.buffered,defer:false)
    let host = NoteHostingView(rootView:NoteEditor(date:now,fitsWindow:true)
        .environmentObject(state).environment(\.accessibilityEnabled,true))
    host.sizingOptions = []
    panel.hidesOnDeactivate = false
    panel.contentView = host
    panel.makeKeyAndOrderFront(nil)
    InteractionChecks.precondition(waitForInterface { state.activeNoteDraft?.editorWindow === panel })
    let draft = state.activeNoteDraft!
    let writes = defaults.noteWrites
    defaults.rejectWrites = true
    draft.change { $0.entries[0].text = "原稿，未保存的修改" }
    let edited = draft.document
    InteractionChecks.precondition(waitForInterface {
        defaults.noteWrites > writes && draft.saveState == .failed
    },"Autosave must detect a dropped preferences write")
    InteractionChecks.precondition(!draft.flush() && state.noteDocument == original && AppState(defaults:defaults).noteDocument == original,
                                   "A rejected write must not advance either saved copy")
    let backup = try NoteDocument.decode(state.noteBackupData())
    InteractionChecks.precondition(backup == edited && draft.saveState == .failed && draft.undo.canUndo,
                                   "Backup must include unsaved edits without marking them saved or clearing undo")
    InteractionChecks.precondition((try? state.noteRecoveryBaseline()) == nil && draft.document == edited && draft.undo.canUndo,
                                   "Recovery must refuse an unsaved baseline without discarding edits")
    let retry = InteractionChecks.button("重试保存小记")
    InteractionChecks.capture("note-save-failure",in:panel)
    defaults.rejectWrites = false
    InteractionChecks.precondition(InteractionChecks.press(retry))
    InteractionChecks.precondition(waitForInterface {
        draft.saveState == .saved && InteractionChecks.lookup("重试保存小记") == nil
    } && AppState(defaults:defaults).noteDocument == edited,"Retry must write the same draft and clear the failure")
    panel.orderOut(nil)
    panel.contentView = nil
    InteractionChecks.precondition(waitForInterface { state.activeNoteDraft == nil })
    print("PASS: rejected autosave preserves the original, pending edits, undo and backup through recovery refusal and retry")

    let retryWrites = defaults.noteWrites
    draft.change { $0.entries.append(NoteEntry(date:"2026-12-23",text:"  \n")) }
    InteractionChecks.precondition(draft.save() && defaults.noteWrites == retryWrites,"An empty draft should close without writing")
    let notes = (0..<1000).map { NoteEntry(date:"2026-12-22",text:"第\($0)条小记",now:now) }
    draft.change { $0.entries = notes }
    InteractionChecks.precondition(draft.save())
    let before = defaults.noteWrites
    draft.change { $0.entries[500].text += "，修改" }
    let start = ProcessInfo.processInfo.systemUptime
    InteractionChecks.precondition(draft.save())
    let saved = ProcessInfo.processInfo.systemUptime
    for _ in 0..<20 { InteractionChecks.precondition(draft.save()) }
    let end = ProcessInfo.processInfo.systemUptime
    InteractionChecks.precondition(defaults.noteWrites == before + 1 && AppState(defaults:defaults).noteDocument == draft.document,
                                   "Unchanged saves should not rewrite the 1,000-note document")
    print(String(format:"PASS: 1,000 notes, one changed save %.3f ms, 20 unchanged saves averaged %.6f ms",(saved-start)*1000,(end-saved)*1000/20))

    var future = original
    future.schemaVersion = 99
    let protectedBytes = try future.encoded()
    defaults.set(protectedBytes,forKey:"notes.v3")
    let protected = AppState(defaults:defaults), readOnly = NoteDraft()
    readOnly.begin(protected)
    protected.activeNoteDraft = readOnly
    let exported = try protected.noteBackupData()
    InteractionChecks.precondition(protected.notesReadOnly && readOnly.save() && exported == protectedBytes &&
        defaults.data(forKey:"notes.v3") == protectedBytes,"Read-only notes must close and export their original bytes unchanged")
    print("PASS: blank and untouched read-only drafts can close, protected backups preserve every byte")
}

@MainActor func checkCachedHolidayYears() throws {
    let suite = "org.calendar.holiday-checks." + UUID().uuidString
    let defaults = UserDefaults(suiteName:suite)!
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite,isDirectory:true)
    defer { defaults.removePersistentDomain(forName:suite); try? FileManager.default.removeItem(at:folder) }
    try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
    let fixture: [String:Any] = [
        "year":2025, "complete":true, "provider":"fixture", "sourceID":HolidayRepository.sourceURL.absoluteString,
        "entries":["2025-12-31":["name":"示例假期","status":"休"]], "failures":0, "outcome":"本地缓存",
        "checkedAt":Date().timeIntervalSinceReferenceDate, "nextCheck":Date.distantFuture.timeIntervalSinceReferenceDate
    ]
    try JSONSerialization.data(withJSONObject:fixture).write(to:folder.appendingPathComponent("2025.json"))
    var partial = fixture
    partial["year"] = 2027
    partial["complete"] = false
    partial["entries"] = ["2027-02-14":["name":"过期的片段","status":"休"]]
    try JSONSerialization.data(withJSONObject:partial).write(to:folder.appendingPathComponent("2027.json"))
    let repository = HolidayRepository(directory:folder,transport:{ _ in throw URLError(.notConnectedToInternet) })
    let state = AppState(defaults:defaults,holidayRepository:repository)
    let start = state.engine.date(2025,12,30)
    InteractionChecks.precondition(state.holidays.addingWorkDays(1,to:start,engine:state.engine) == nil)
    var ready = false
    Task { await state.ensureHolidayYears([2025,2027]); ready = true }
    InteractionChecks.precondition(waitForInterface { ready })
    InteractionChecks.precondition(state.holidays.addingWorkDays(1,to:start,engine:state.engine) == state.engine.date(2026,1,4))
    InteractionChecks.precondition(state.holidays.nextBreak(after:start,engine:state.engine)?.name == "示例假期")
    print("PASS: offline cache joins the built-in year for next break and a cross-year makeup workday")
    InteractionChecks.precondition(state.holidays.entries["2027-02-14"]?.status == .work)
    partial["complete"] = true
    try JSONSerialization.data(withJSONObject:partial).write(to:folder.appendingPathComponent("2027.json"))
    let updated = AppState(defaults:defaults,holidayRepository:HolidayRepository(directory:folder,transport:{ _ in
        throw URLError(.notConnectedToInternet)
    }))
    ready = false
    Task { await updated.ensureHolidayYears([2027]); ready = true }
    InteractionChecks.precondition(waitForInterface { ready })
    InteractionChecks.precondition(updated.holidays.entries["2027-02-14"]?.status == .rest &&
                                  updated.holidays.entries["2027-01-31"] == nil &&
                                  updated.holidays.entries["2026-01-04"]?.status == .work)
    print("PASS: partial cache cannot override bundled 2027, while a complete fixture replaces only its own year")
}

extension InteractionChecks {
    @MainActor static func checkTermBoundaries() throws {
        let suite = "org.calendar.term-checks." + UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!, board = NSPasteboard.withUniqueName()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".ics")
        let state = AppState(defaults:defaults,pasteboard:board), e = state.engine
        state.preferences.showDayProgress = true
        state.select(e.date(2026,6,20))
        state.calendarExportDestination = { _ in file }
        let panel = CalendarPanel(contentRect:NSRect(x:100,y:260,width:400,height:200),
                                  styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.contentView = NSHostingView(rootView:CalendarDateDetails().padding().frame(width:390)
            .background(.background).environmentObject(state).environment(\.accessibilityEnabled,true))
        panel.makeKeyAndOrderFront(nil)
        defer {
            panel.orderOut(nil)
            panel.contentView = nil
            defaults.removePersistentDomain(forName:suite)
            board.releaseGlobally()
            try? FileManager.default.removeItem(at:file)
        }
        func click(_ label: String) { precondition(press(button(label)),"Press \(label)") }
        // An AX node can disappear before AppKit has detached its popover.
        // Verify that control has actually returned to this panel before the next press.
        func returnedToPanel() -> Bool {
            state.calendarDetail == nil && panel.isKeyWindow &&
                panel.childWindows?.contains(where:\.isVisible) != true
        }
        precondition(waitForInterface { displays("距夏至还有1天") && displays("6月21日 16:25") })
        capture("solar-next",in:panel)
        click("查看二十四节气总览")
        _ = button("查看夏至，2026-06-21，北京时间约16:25")
        click("复制夏至")
        precondition(board.string(forType:.string) == "夏至 · 2026-06-21 约16:25（北京时间）")
        click("导出2026年二十四节气日历文件")
        let text = try String(contentsOf:file,encoding:.utf8)
        precondition(text.contains("DTSTART;VALUE=DATE:20260621\r\nDTEND;VALUE=DATE:20260622\r\nSUMMARY:夏至\r\nDESCRIPTION:交节时刻约为北京时间 16:25"))
        precondition(waitForInterface { returnedToPanel() && lookup("复制全年节气") == nil })
        click("查看二十四节气总览")
        click("查看夏至，2026-06-21")
        precondition(waitForInterface {
            returnedToPanel() && state.selected == e.date(2026,6,21,hour:0) && lookup("复制全年节气") == nil
        })
        print("PASS: rounded summer solstice time agrees across detail, overview, clipboard and iCalendar without moving the jump date")

        state.select(e.date(1951,12,22))
        precondition(waitForInterface { displays("距冬至还有1天") && displays("12月23日 00:00") })
        click("查看二十四节气总览")
        click("查看冬至，1951-12-23，北京时间约00:00")
        precondition(waitForInterface {
            returnedToPanel() && lookup("一九第1天") != nil && lookup("复制全年节气") == nil
        },"The winter solstice jump must return to the day panel")
        click("一九第1天")
        precondition(waitForInterface {
            state.calendarDetail == .seasons && lookup("复制全部数九") != nil
        },"Expected the winter schedule, detail=\(String(describing:state.calendarDetail)), key=\(panel.isKeyWindow)")
        click("复制全部数九")
        let winter = board.string(forType:.string) ?? ""
        precondition(winter.contains("一九 · 1951-12-23 至 1951-12-31") &&
                     winter.contains("三九 · 1952-01-10 至 1952-01-18"))
        click("查看三九，1952-01-10")
        precondition(waitForInterface {
            returnedToPanel() && state.selected == e.date(1952,1,10,hour:0) && lookup("三九第1天") != nil
        })
        print("PASS: the near-midnight 1951 winter solstice opens the corrected nine periods and jumps into January 1952")
    }

    @MainActor static func checkHolidayEndpoints() {
        let suite = "org.calendar.holiday-endpoints." + UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        let clipboard = NSPasteboard.withUniqueName()
        defer { defaults.removePersistentDomain(forName:suite); clipboard.releaseGlobally() }
        let state = AppState(defaults:defaults,pasteboard:clipboard)
        let e = state.engine
        let panel = CalendarPanel(contentRect:NSRect(x:40,y:40,width:CalendarHolidayOverview.width,height:510),
                                  styleMask:[.borderless],backing:.buffered,defer:false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        defer { panel.orderOut(nil); panel.contentView = nil }
        var selected: Date?
        func click(_ label: String) { precondition(press(button(label)),"Press \(label)") }
        func show(dark: Bool = false) {
            selected = nil
            let host = NSHostingView(rootView:CalendarHolidayOverview(year:2026) { selected = $0 }
                .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top).background(.background)
                .environmentObject(state).environment(\.accessibilityEnabled,true)
                .environment(\.colorScheme,dark ? .dark : .light)
                .transaction { $0.disablesAnimations = true })
            host.sizingOptions = []
            panel.contentView = host
            panel.makeKeyAndOrderFront(nil)
        }
        let original = state.holidays
        state.select(e.date(2026,10,4))
        show()
        let periods = original.periods(in:2026,engine:e)
        let startButton = button("查看国庆节，10/1")
        precondition(attribute("accessibilityValue",of:startButton) as? String == "所选日期所在安排")
        var expected = ["2026 年假期与补班"]
        for item in periods {
            let title = item.names.joined(separator:"、")
            let start = e.format(item.start,"M/d")
            let name = title + "，" + start
            let first = button("查看" + name)
            selected = nil
            precondition(press(first) && selected == item.start)
            var text = item.status.rawValue + " · " + title + " · " + e.format(item.start,"yyyy-MM-dd EEE")
            if item.start < item.end {
                let date = e.format(item.end,"yyyy-MM-dd EEE")
                let last = button("查看" + title + "末日，" + date)
                let a = (first as AnyObject).accessibilityFrame!(), b = (last as AnyObject).accessibilityFrame!()
                let copy = (button("复制" + name) as AnyObject).accessibilityFrame!()
                precondition(b.minX > a.maxX && b.maxX < copy.minX && b.height >= 26 && b.width >= 60)
                precondition(press(last) && selected == item.end)
                text += " 至 \(date)（\(e.days(from:item.start,to:item.end)+1) 天）"
            } else {
                precondition(lookup("查看" + title + "末日，" + e.key(item.end)) == nil)
            }
            selected = nil
            click("复制" + name)
            precondition(clipboard.string(forType:.string) == text && selected == nil)
            expected.append(text)
        }
        click("复制全年假期安排")
        precondition(expected.count == 14 && clipboard.string(forType:.string) == expected.joined(separator:"\n"))
        capture("holidays-endpoints",in:panel)
        print("PASS: all seven breaks have two separate targets, six makeup days have one, and all thirteen copies match the annual list")

        click("下一年假期")
        click("查看春节末日，2027-02-13")
        precondition(selected == e.supportedDate(from:"2027-02-13"))
        precondition(displays("7 段假期共 29 天") && displays("补班 5 天"))
        for (name,key,short) in [("端午节","2027-06-09","6/9"),("中秋节","2027-09-15","9/15"),("调休补班","2027-01-31","1/31")] {
            click("查看" + name + "，" + short)
            precondition(selected == e.supportedDate(from:key) && lookup("查看" + name + "末日，" + key) == nil)
        }
        selected = nil
        click("复制全年假期安排")
        let annual = clipboard.string(forType:.string) ?? ""
        precondition(annual.split(separator:"\n").count == 13 && annual.contains("2027-02-05 周五 至 2027-02-13 周六（9 天）") &&
                     annual.contains("班 · 调休补班 · 2027-02-14 周日") && annual.contains("休 · 端午节 · 2027-06-09 周三"))
        capture("holiday-2027-overview",in:panel)
        click("回到所选假期年度")
        _ = button("查看春节末日，2026-02-23")
        precondition(displays("7 段假期共 33 天") && displays("补班 6 天"))
        print("PASS: 2027 year switch, nine-day Spring Festival, one-day holidays, Sunday shift and twelve copied rows agree")

        click("上一年假期")
        precondition(waitForInterface {
            displays("该年份调休安排未收录") && lookup("查看国庆节末日") == nil &&
                (button("复制全年假期安排") as AnyObject).isAccessibilityEnabled?() == false
        })
        click("回到所选假期年度")
        precondition(waitForInterface { lookup("查看国庆节末日") != nil && selected == nil })
        var merged = original
        merged.entries["2026-10-04"] = original.entries["2026-09-25"]
        merged.entries["2026-11-01"] = original.entries["2026-05-01"]
        state.holidays = merged
        state.select(e.date(2026,10,10))
        panel.setContentSize(NSSize(width:CalendarHolidayOverview.width,height:554))
        show(dark:true)
        click("查看国庆节、中秋节末日，2026-10-07")
        precondition(selected == e.supportedDate(from:"2026-10-07"))
        click("查看劳动节，11/1")
        precondition(selected == e.supportedDate(from:"2026-11-01") && lookup("查看劳动节末日，2026-11-01") == nil)
        precondition(attribute("accessibilityValue",of:button("查看调休补班，10/10")) as? String == "所选日期所在安排")
        capture("holidays-dark",in:panel)
        print("PASS: switching years clears stale actions, returning restores them, and a combined title and a one-day break stay distinct")

        state.holidays = original
        state.availableHeight = 350
        state.select(e.date(2026,10,4))
        let host = NSHostingView(rootView:CalendarDateDetails().padding(16).environmentObject(state)
            .environment(\.accessibilityEnabled,true).transaction { $0.disablesAnimations = true })
        host.sizingOptions = []
        panel.contentView = host
        panel.setContentSize(NSSize(width:390,height:280))
        func scrollView(in view: NSView) -> NSScrollView? {
            (view as? NSScrollView) ?? view.subviews.lazy.compactMap { scrollView(in:$0) }.first
        }
        for (offset,key) in [(CGFloat(-35),"2026-10-01"),(CGFloat(58),"2026-10-07")] {
            state.select(e.date(2026,10,4))
            click("查看全年假期与补班")
            var list: NSScrollView?
            precondition(waitForInterface {
                list = NSApp.windows.filter { $0.isVisible && $0 !== panel }.compactMap { $0.contentView.flatMap(scrollView) }.first
                guard let list, let document = list.documentView else { return false }
                return list.documentVisibleRect.maxY >= document.bounds.maxY - 2 && list.window!.frame.height <= state.availableHeight
            },"The October holiday must be visible near the end of a short overview")
            let window = list!.window!, area = list!.contentView.convert(list!.contentView.bounds,to:nil)
            let point = NSPoint(x:area.midX + offset,y:area.minY + 48)
            for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
                NSApp.postEvent(NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                    windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:type == .leftMouseDown ? 1 : 0)!,atStart:false)
            }
            precondition(waitForInterface { e.key(state.selected) == key && !window.isVisible },
                         "Expected holiday \(key) from \(point), got \(e.key(state.selected))")
        }
        print("PASS: in the short holiday popover real mouse clicks on each endpoint jump and dismiss")
    }

    @MainActor static func checkSeasonEndpoints() {
        let suite = "org.calendar.endpoints." + UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        let clipboard = NSPasteboard.withUniqueName()
        defer { defaults.removePersistentDomain(forName:suite); clipboard.releaseGlobally() }
        let state = AppState(defaults:defaults,pasteboard:clipboard)
        let e = state.engine
        let panel = CalendarPanel(contentRect:NSRect(x:40,y:40,width:CalendarSeasonOverview.width,height:396),styleMask:[.borderless],backing:.buffered,defer:false)
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        defer { panel.orderOut(nil); panel.contentView = nil }
        var selected: Date?
        func show(_ kind: SeasonKind,_ reference: Date,dark: Bool = false) {
            selected = nil
            let host = NSHostingView(rootView:CalendarSeasonOverview(kind:kind,reference:reference) { selected = $0 }
                .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top).background(.background)
                .environmentObject(state).environment(\.accessibilityEnabled,true)
                .environment(\.colorScheme,dark ? .dark : .light))
            host.sizingOptions = []
            panel.contentView = host
            panel.setContentSize(NSSize(width:CalendarSeasonOverview.width,height:kind == .winterNine ? 396 : 204))
            panel.makeKeyAndOrderFront(nil)
            _ = button("复制全部" + kind.rawValue)
        }
        func click(_ name: String) { precondition(press(button(name)),"Press \(name)") }
        func check(_ kind: SeasonKind,_ year: Int) {
            let dates = kind.periods(year:year,engine:e)
            for period in dates {
                let a = e.key(period.start), b = e.key(period.end)
                let start = button("查看" + period.name + "，" + a)
                let end = button("查看" + period.name + "末日，" + b)
                let startFrame = (start as AnyObject).accessibilityFrame!()
                let endFrame = (end as AnyObject).accessibilityFrame!()
                precondition(startFrame.maxX <= endFrame.minX + 0.5 && endFrame.width >= 80 && endFrame.height >= 25,
                             "Separate date targets for \(period.name), \(startFrame), \(endFrame)")
                let first = max(period.start,e.supportedDates.lowerBound)
                if first <= period.end && e.supportedDates.contains(first) {
                    selected = nil
                    precondition(press(start) && selected == first,"Start \(a)")
                } else { precondition((start as AnyObject).isAccessibilityEnabled?() == false) }
                if e.supportedDates.contains(period.end) {
                    selected = nil
                    precondition(press(end) && selected == period.end,"End \(b)")
                    precondition(state.seasonalDay(on:period.end)?.title == "\(period.name)第\(period.duration)天")
                } else { precondition((end as AnyObject).isAccessibilityEnabled?() == false) }
            }
        }

        show(.winterNine,e.date(2027,1,12))
        precondition(attribute("accessibilityValue",of:button("查看三九，")) as? String == "所选日期所在时段")
        let nextWinter = button("跳到四九首日，2027-01-18")
        precondition(displays("数九第22天，共81天，三九第4天") &&
                     attribute("accessibilityValue",of:nextWinter) as? String == "距所选日 6 天")
        precondition(press(nextWinter) && selected == e.supportedDate(from:"2027-01-18"))
        check(.winterNine,2026)
        capture("endpoints-winter",in:panel)
        click("复制二九，")
        precondition(clipboard.string(forType:.string) == "二九 · 2026-12-31 至 2027-01-08（9 天）")
        click("复制全部数九")
        precondition(clipboard.string(forType:.string)?.split(separator:"\n").count == 10)
        print("PASS: nine winter starts and ends are separate, the cross-year segment, selection and copy text agree")

        show(.sanFu,e.date(2026,8,13),dark:true)
        precondition(waitForInterface { displays("三伏第30天，共40天，中伏第20天") })
        click("跳到末伏首日，2026-08-14")
        precondition(selected == e.supportedDate(from:"2026-08-14"))
        check(.sanFu,2026)
        capture("endpoints-summer",in:panel)
        click("上一年时令")
        check(.sanFu,2025)
        precondition(lookup("跳到末伏首日") == nil && !displays("三伏第30天"))
        click("时令，数九")
        click("查看三九末日，2027-01-17")
        precondition(selected == e.supportedDate(from:"2027-01-17"))
        print("PASS: both San Fu lengths, day progress, year navigation and changing season all target the right last day")

        show(.sanFu,e.date(2025,8,17))
        precondition(waitForInterface { displays("三伏第29天，共30天，末伏第9天") })
        click("跳到三伏最后一天，2025-08-18")
        precondition(selected == e.supportedDate(from:"2025-08-18"))
        show(.winterNine,e.date(2027,3,12))
        precondition(waitForInterface { displays("数九第81天，共81天") && displays("最后一天") })
        precondition(lookup("跳到数九最后一天") == nil)
        capture("progress-last",in:panel)
        print("PASS: whole-season progress jumps to the next segment or the last day, and the last day has no redundant action")

        show(.winterNine,e.date(1901,1,1))
        check(.winterNine,1900)
        precondition(displays("数九第11天，共81天，二九第2天"))
        show(.winterNine,e.date(2100,12,26))
        check(.winterNine,2100)
        capture("endpoints-boundary",in:panel)
        show(.winterNine,e.date(2100,12,31))
        precondition((button("跳到三九首日，2101-01-") as AnyObject).isAccessibilityEnabled?() == false)
        print("PASS: a partial early winter starts at the first supported date and late out-of-range ends are disabled")

        state.availableHeight = 350
        let host = NSHostingView(rootView:CalendarDateDetails().padding(16).environmentObject(state)
            .environment(\.accessibilityEnabled,true).transaction { $0.disablesAnimations = true })
        host.sizingOptions = []
        panel.contentView = host
        panel.setContentSize(NSSize(width:390,height:280))
        func scrollView(in view: NSView) -> NSScrollView? {
            (view as? NSScrollView) ?? view.subviews.lazy.compactMap { scrollView(in:$0) }.first
        }
        for (offset,key) in [(CGFloat(0),"2027-03-04"),(CGFloat(52),"2027-03-12")] {
            state.select(e.date(2027,3,10))
            click("九九第7天")
            _ = button("跳到数九最后一天，2027-03-12")
            var list: NSScrollView?
            precondition(waitForInterface {
                list = NSApp.windows.filter { $0.isVisible && $0 !== panel }
                    .compactMap { $0.contentView.flatMap(scrollView) }.first
                guard let list, let document = list.documentView else { return false }
                return list.documentVisibleRect.maxY >= document.bounds.maxY - 2
            },"The last winter period must be visible in the short overview")
            let window = list!.window!, area = list!.contentView.convert(list!.contentView.bounds,to:nil)
            let point = NSPoint(x:area.midX + offset,y:area.minY + 15)
            for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
                NSApp.postEvent(NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                    windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:type == .leftMouseDown ? 1 : 0)!,atStart:false)
            }
            precondition(waitForInterface { e.key(state.selected) == key && !window.isVisible },
                         "Expected \(key) from \(point), got \(e.key(state.selected))")
        }
        print("PASS: real short-window clicks on the 九九 row and its end date close the overview and jump to March 4 and 12")
    }
}
