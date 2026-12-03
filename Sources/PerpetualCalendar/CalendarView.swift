import SwiftUI
import CalendarCore

struct CalendarView: View {
    var embedded = false
    var heightOverride: CGFloat? = nil
    @EnvironmentObject var state: AppState
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @LocalState<Bool> private var showJump = false
    @LocalState<Date> private var jump = Date()
    private var calendar: Calendar { state.engine.calendar }
    private var width: CGFloat { embedded ? state.calendarWidth : CalendarMetrics.panelWidth }
    var body: some View {
        VStack(spacing:0) {
            header.padding(.horizontal,18).padding(.top,16).padding(.bottom,10)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing:0) {
                        Color.clear.frame(height:1).id("calendar-scroll-start").accessibilityHidden(true)
                        VStack(spacing:12) {
                            if state.annual {
                                annual
                            } else {
                                monthGrid
                                CalendarDateDetails()
                            }
                            if state.comparison {
                                CalendarDateComparison().id("date-comparison")
                                    .task(id:state.comparisonRequest) {
                                        await Task.yield()
                                        guard !Task.isCancelled else { return }
                                        withAnimation(reduceMotion ? nil : .easeInOut(duration:0.2)) {
                                            proxy.scrollTo("date-comparison",anchor:.bottom)
                                        }
                                    }
                            }
                        }
                    }.padding(.horizontal,CalendarMetrics.gridInset).padding(.bottom,12)
                }
                .onChange(of:state.annual) { _ in
                    proxy.scrollTo("calendar-scroll-start",anchor:.top)
                }
                .onChange(of:state.calendarNavigationRequest) { request in
                    DispatchQueue.main.async {
                        guard state.calendarNavigationRequest == request else { return }
                        proxy.scrollTo("calendar-scroll-start",anchor:.top)
                    }
                }
            }
            Divider().padding(.horizontal,16)
            footer.padding(.horizontal,18).padding(.vertical,11)
        }
        .frame(width:width,height: heightOverride ?? state.calendarPanelHeight)
        .background { if !embedded { PanelBackground() } }
        .overlay(alignment:.bottom) {
            if let message = state.toast {
                Text(message).font(.caption).padding(9)
                    .background(.regularMaterial,in:Capsule()).padding(.bottom,55).transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
        .fontWeight(state.usesBoldText ? .bold : nil)
        .tint(state.accent).preferredColorScheme(state.colorScheme)
        .animation(reduceMotion ? nil : .easeInOut(duration:0.15),value:state.toast)
        .onChange(of:state.calendarSession) { _ in showJump = false }
        .environment(\.calendar,calendar)
        .environment(\.timeZone,calendar.timeZone)
    }
    private var monthGrid: some View {
        CalendarMonthPager(month:state.month,calendar:calendar,reduced:reduceMotion,navigate:{ [displayedMonth = state.month, session = state.calendarSession] step in
            guard state.calendarSession == session, !state.annual,
                  calendar.isDate(state.month,equalTo:displayedMonth,toGranularity:.month) else { return }
            state.shift(step)
        },content:{ date in
            CalendarMonthGrid(month:date,hoverEnabled:calendar.isDate(date,equalTo:state.month,toGranularity:.month))
        },width:max(1,width - CalendarMetrics.gridInset * 2))
        .id(state.calendarSession)
    }
    private var header: some View {
        HStack(spacing:8) {
            Button {
                jump = calendar.isDate(state.selected,equalTo:state.month,toGranularity:state.annual ? .year : .month)
                    ? calendar.startOfDay(for:state.selected) : state.month
                showJump.toggle()
            } label: {
                HStack(spacing:4) {
                    Text(state.engine.format(state.month,state.annual ? "yyyy年" : "yyyy年 M月"))
                        .font(.system(size:23,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.65)
                    Image(systemName:"chevron.down").font(.caption2).foregroundStyle(.secondary)
                }
            }.buttonStyle(.plain).help("跳到指定日期")
            .accessibilityLabel("跳到指定日期")
            .accessibilityValue(state.engine.format(state.month,state.annual ? "yyyy年" : "yyyy年M月"))
            .popover(isPresented:$showJump) {
                CalendarJumpPicker(initialDate:jump,engine:state.engine) { date in
                    state.jump(to:date)
                    showJump = false
                }
            }
            Spacer(minLength:0)
            pageButton(-1)
            Button("今天") { state.today() }.font(.caption)
            pageButton(1)
            Button { state.annual.toggle() } label: {
                Image(systemName:state.annual ? "calendar" : "square.grid.3x3")
            }.help(state.annual ? "返回月历" : "年度缩略图")
                .accessibilityLabel(state.annual ? "返回月历" : "查看年度缩略图")
        }.buttonStyle(.borderless)
    }
    private func pageButton(_ step: Int) -> some View {
        let title = state.annual ? (step < 0 ? "上一年" : "下一年") : (step < 0 ? "上个月" : "下个月")
        return Button { state.shift(step,revealGrid:true) } label: { Image(systemName:step < 0 ? "chevron.left" : "chevron.right") }
            .disabled(state.shiftedPage(step) == nil).help(title).accessibilityLabel(title)
    }
    private var footer: some View {
        HStack(spacing:6) {
            if state.preferences.clock && state.calendarVisible {
                ClockView().frame(maxWidth:.infinity,alignment:.leading)
            } else { Spacer(minLength:0) }
            Button {
                if state.comparison { state.comparison = false } else { state.showComparison() }
            } label: { Image(systemName:"arrow.left.arrow.right") }.help("日期对比")
                .accessibilityLabel("日期对比")
                .accessibilityValue(state.comparison ? "已展开" : "已收起")
            Button { state.pinned.toggle(); state.onPin?() } label: { Image(systemName:state.pinned ? "pin.fill" : "pin") }
                .help(state.pinned ? "取消固定面板" : "固定面板").accessibilityLabel(state.pinned ? "取消固定面板" : "固定面板")
            Button { state.onSettings?() } label: { Image(systemName:state.settingsPresented ? "gearshape.fill" : "gearshape") }
                .help(state.settingsPresented ? "收起设置" : "展开设置").accessibilityLabel(state.settingsPresented ? "收起设置" : "展开设置")
        }.buttonStyle(.borderless)
    }
    private var annual: some View {
        VStack(spacing:12) {
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:8),count:3),spacing:12) {
                ForEach(1...12,id:\.self) { m in miniMonth(m) }
            }
            Text("点击月份进入月历 · 小点表示当天有小记").font(.caption).foregroundStyle(.secondary)
        }
    }
    private func miniMonth(_ month: Int) -> some View {
        let date = state.engine.date(state.selectedYear,month,1)
        let days = state.engine.monthDays(date,mondayFirst:state.preferences.mondayFirst)
        return Button { state.month = date; state.annual = false } label: {
            VStack(alignment:.leading,spacing:6) {
                Text("\(month)月").font(.system(size:12,weight:.semibold))
                LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:0),count:7),spacing:3) {
                    ForEach(CalendarMetrics.weekdayTitles(mondayFirst:state.preferences.mondayFirst),id:\.self) { weekday in
                        Text(weekday).font(.system(size:7,weight:.medium)).foregroundStyle(.secondary)
                            .frame(maxWidth:.infinity).accessibilityHidden(true)
                    }
                    ForEach(days,id:\.self) { day in
                        let same = state.engine.calendar.component(.month,from:day) == month
                        let selected = same && calendar.isDate(day,inSameDayAs:state.selected)
                        let today = same && calendar.isDate(day,inSameDayAs:state.currentDay)
                        Text(same ? String(calendar.component(.day,from:day)) : " ")
                            .font(.system(size:7,weight:today || selected ? .semibold : .regular))
                            .foregroundStyle(selected ? .white : today ? state.accent : calendar.isDateInWeekend(day) ? .red : .primary)
                            .frame(maxWidth:.infinity)
                            .background { if selected { RoundedRectangle(cornerRadius:3).fill(state.selectionColor) } }
                            .overlay(alignment:.bottom) {
                                if same && state.hasNotes(on:state.engine.key(day)) {
                                    Circle().fill(selected ? .white : state.accent).frame(width:2,height:2).offset(y:3)
                                }
                            }
                    }
                }.frame(height:80,alignment:.top)
            }.padding(8).background(.primary.opacity(0.035),in:RoundedRectangle(cornerRadius:9))
        }.buttonStyle(.plain).accessibilityLabel("\(state.selectedYear)年\(month)月").accessibilityHint("打开月历")
    }
}

struct CalendarDateComparison: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        let start = state.selected
        let end = state.comparisonDate
        let days = abs(state.engine.days(from:start,to:end))
        let work = state.holidays.workDays(from:start,to:end,engine:state.engine)
        let startText = "起点：" + state.engine.key(start)
        let intervalText = "相差 \(days) 天 · \(days/7) 周 \(days%7) 天"
        let workText = work.map { "其中 \($0) 个工作日（不含较早日期）" } ?? "部分年份调休未收录，无法准确计算工作日"
        return VStack(alignment:.leading,spacing:9) {
            HStack {
                Text("日期对比").font(.headline)
                Spacer()
                Button {
                    let endText = "终点：" + state.engine.key(end)
                    state.copyText([startText,endText,intervalText,workText].joined(separator:"\n"))
                } label: { Image(systemName:"doc.on.doc") }
                    .buttonStyle(.borderless).help("复制日期对比结果").accessibilityLabel("复制日期对比结果")
                Button { state.comparison = false } label: { Image(systemName:"xmark") }
                    .buttonStyle(.plain).help("关闭日期对比").accessibilityLabel("关闭日期对比")
            }
            Text(startText).font(.caption)
            DatePicker("终点",selection:$state.comparisonDate,in:state.engine.supportedDates,displayedComponents:.date)
            Text(intervalText).font(.system(size:13,weight:.medium))
            Text(workText).font(.caption).foregroundStyle(.secondary)
        }.surface()
    }
}

private struct CalendarJumpPicker: View {
    let initialDate: Date
    let engine: CalendarEngine
    let onJump: (Date) -> Void
    @LocalState private var text: String
    @LocalState private var showsError = false
    @FocusState private var inputFocused: Bool

    init(initialDate: Date, engine: CalendarEngine, onJump: @escaping (Date) -> Void) {
        self.initialDate = initialDate
        self.engine = engine
        self.onJump = onJump
        _text = LocalState(initialValue:engine.key(initialDate))
    }

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            Text("跳转日期 · 1901—2100").font(.headline)
            TextField("yyyy-MM-dd",text:Binding(get:{ text },set:{ text = $0; showsError = false }))
                .textFieldStyle(.roundedBorder).focused($inputFocused)
                .accessibilityLabel("输入日期").accessibilityHint("使用 yyyy-MM-dd 格式，例如 2028-02-29")
                .onSubmit(submit)
            if showsError {
                Text("请输入 1901—2100 年内的有效日期，例如 2028-02-29。")
                    .font(.caption).foregroundStyle(.red).fixedSize(horizontal:false,vertical:true)
            }
            DatePicker("选择日期",selection:Binding(
                get:{ engine.supportedDate(from:text) ?? initialDate },
                set:{ text = engine.key($0); showsError = false }
            ),in:engine.supportedDates,displayedComponents:.date)
            HStack {
                Spacer()
                Button("前往",action:submit).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width:300)
        .onAppear { inputFocused = true }
    }
    private func submit() {
        guard let date = engine.supportedDate(from:text) else {
            showsError = true
            inputFocused = true
            return
        }
        onJump(date)
    }
}

struct ClockView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.accessibilityReduceMotion) private var reduced
    @LocalState<Bool> private var showCopy = false
    @LocalState<Date> private var openedAt = Date()
    var body: some View {
        let template = state.preferences.clockTemplate
        let interval = DateFormats.refreshInterval(for:template)
        let start = floor(state.clockStart.timeIntervalSince1970 / interval) * interval
        TimelineView(.periodic(from:Date(timeIntervalSince1970:start),by:interval)) { context in
            let display = state.render(template,at:context.date)
                .trimmingCharacters(in:.whitespaces)
            Button { openedAt = Date(); showCopy.toggle() } label: {
                VStack(spacing:2) {
                    ViewThatFits(in:.horizontal) {
                        if !reduced && !display.isEmpty && display.count <= 24 {
                            RollingClockText(text:display,bold:state.usesBoldText)
                                .fixedSize(horizontal:true,vertical:false)
                        }
                        Text(display.isEmpty ? "复制时间" : display)
                            .font(.system(size:14,weight:state.textWeight(.medium),design:.monospaced))
                            .lineLimit(1).minimumScaleFactor(0.75).frame(height:20)
                    }
                    if state.preferences.traditional != "hidden" {
                        Text(state.engine.traditionalTime(context.date,detailed:state.preferences.traditional == "ke"))
                            .font(.system(size:9,weight:state.textWeight())).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }.buttonStyle(.plain).help("点击复制当前时间")
            .accessibilityLabel("复制当前时间")
            .accessibilityValue(display)
            .popover(isPresented:$showCopy,arrowEdge:.bottom) {
                VStack(alignment:.leading,spacing:6) {
                    Text("复制日期时间").font(.headline).padding(.bottom,4)
                    Text("当前时间 · 点击时取最新秒数").font(.caption).foregroundStyle(.secondary)
                    ViewThatFits(in:.vertical) {
                        copyList.fixedSize(horizontal:false,vertical:true)
                        ScrollView { copyList }.frame(maxHeight:360)
                    }
                    Divider()
                    Button("管理复制格式…") { showCopy = false; state.openSettings(tab:"formats",target:"copy") }.buttonStyle(.plain).foregroundStyle(state.accent).padding(.vertical,7)
                }.padding(16).frame(width:310).frame(maxHeight:min(500,max(200,state.availableHeight - 36)))
                    .tint(state.accent).preferredColorScheme(state.colorScheme)
            }
        }
    }
    private var copyList: some View {
        VStack(alignment:.leading,spacing:6) {
            copyRow("复制底部时钟格式",state.preferences.clockTemplate)
            copyRow("复制菜单栏格式",state.preferences.menuTemplate)
            copyRow("复制默认格式",state.preferences.copyTemplate)
            Divider().padding(.vertical,4)
            ForEach(DateFormats.copyDefaults,id:\.self) { template in copyRow(state.render(template,at:openedAt),template) }
            if !state.preferences.favorites.isEmpty {
                Divider().padding(.vertical,4)
                ForEach(state.preferences.favorites) { f in copyRow(f.name+" · "+state.render(f.template,at:openedAt),f.template) }
            }
        }
    }
    private func copyRow(_ title:String,_ template:String) -> some View {
        Button { state.copy(template); showCopy = false } label: {
            HStack { Text(title).font(.system(size:11)).lineLimit(1).minimumScaleFactor(0.7); Spacer(); Image(systemName:"doc.on.doc").font(.caption).foregroundStyle(.secondary) }
                .padding(.horizontal,8).padding(.vertical,8).contentShape(Rectangle())
        }.buttonStyle(.plain).background(.primary.opacity(0.035),in:RoundedRectangle(cornerRadius:6)).help(title)
    }
}
/// Animate only changed glyphs; unchanged hours and separators stay still.
struct RollingClockText: View {
    let text: String
    let bold: Bool
    var body: some View {
        let rowHeight: CGFloat = 20
        HStack(spacing:0) {
            ForEach(Array(text.enumerated()),id:\.offset) { _, character in
                ZStack {
                    Text(String(character))
                        .id(character)
                        .transition(.asymmetric(
                            insertion:.offset(y:-rowHeight),
                            removal:.offset(y:rowHeight)))
                }
            }
        }
        .font(.system(size:14,weight:bold ? .bold : .medium,design:.monospaced))
        .frame(height:rowHeight).clipped()
        .animation(.easeInOut(duration:0.35),value:text)
        .accessibilityElement(children:.ignore).accessibilityLabel(text)
    }
}

struct CopyActions: View {
    @EnvironmentObject var state: AppState
    let date: Date
    var isCurrent = true
    private func copy(_ template: String) { state.copy(template,date:isCurrent ? Date() : date) }
    var body: some View {
        Button("复制当前显示格式") { copy(state.preferences.menuTemplate) }
        Button("复制默认格式") { copy(state.preferences.copyTemplate) }
        Divider()
        ForEach(DateFormats.copyDefaults,id:\.self) { template in Button(state.render(template,at:date)) { copy(template) } }
        if !state.preferences.favorites.isEmpty {
            Divider()
            ForEach(state.preferences.favorites) { f in Button(f.name+" · "+state.render(f.template,at:date)) { copy(f.template) } }
        }
        Divider()
        Button("管理复制格式…") { state.onSettings?() }
    }
}
