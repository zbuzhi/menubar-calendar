import SwiftUI
import CalendarCore

struct MissingHolidayNotice: View {
    let year: Int
    @ObservedObject var state: AppState
    var throughYear: Int?
    var unavailableMessage: String?
    @LocalState private var checkingYear: Int?

    static func message(for year: Int) -> String {
        "\(year) 年调休未收录，无法准确计算工作日"
    }

    var body: some View {
        // A very distant endpoint should not trigger requests for each intervening year.
        let request = state.canLoadHolidayYear(year) && state.canLoadHolidayYear(throughYear ?? year) ? year : nil
        let message = request != nil && checkingYear == year ? "正在检查 \(year) 年调休…" : unavailableMessage ?? Self.message(for:year)
        Text(message).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            .task(id:request) {
                checkingYear = request
                guard let request else { return }
                await state.ensureHolidayYears([request])
                if !Task.isCancelled { checkingYear = nil }
            }
    }
}

struct CalendarDateComparison: View {
    @EnvironmentObject private var state: AppState
    @LocalState private var calculating = false

    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                JellySegments("日期工具",selection:$calculating,options:[("日期对比",false),("日期推算",true)],compact:true)
                    .frame(width:154)
                Spacer()
                Button { state.comparison = false } label: { Image(systemName:"xmark") }
                    .buttonStyle(.plain).help("关闭日期对比").accessibilityLabel("关闭日期对比")
            }
            if calculating { DateCalculator() } else { comparison }
        }.surface()
            .onChange(of:state.comparisonRequest) { _ in calculating = false }
    }

    private var comparison: some View {
        let start = state.selected
        let end = state.comparisonDate
        let days = abs(state.engine.days(from:start,to:end))
        let work = state.holidays.compareWorkdays(from:start,to:end,engine:state.engine)
        let startText = "起点：" + state.engine.key(start)
        let intervalText = "相差 \(days) 天 · \(days/7) 周 \(days%7) 天"
        let workText: String
        switch work {
        case .count(let count): workText = "其中 \(count) 个工作日（不含较早日期）"
        case .missingHolidayYear(let year): workText = MissingHolidayNotice.message(for:year)
        case .intervalTooLong: workText = "日期间隔过长，无法计算工作日"
        }
        return VStack(alignment:.leading,spacing:7) {
            HStack {
                Text(startText).font(.caption)
                Spacer()
                Button {
                    let endText = "终点：" + state.engine.key(end)
                    state.copyText([startText,endText,intervalText,workText].joined(separator:"\n"))
                } label: { Image(systemName:"doc.on.doc") }
                    .buttonStyle(.borderless).help("复制日期对比结果").accessibilityLabel("复制日期对比结果")
            }
            HStack(spacing:8) {
                DatePicker("终点",selection:$state.comparisonDate,in:state.engine.supportedDates,displayedComponents:.date)
                Button { state.calendarDetail = .comparisonEnd } label: {
                    Label("查找终点",systemImage:"magnifyingglass").font(.caption).fixedSize()
                }.buttonStyle(.borderless).help("输入日期、节日或节气名称，也可按农历查找")
                    .accessibilityLabel("查找终点")
                    .popover(isPresented:state.presenting(.comparisonEnd)) {
                        CalendarJumpPicker(initialDate:end,state:state,purpose:.comparison(start)) { target in
                            state.calendarDetail = nil
                            state.comparisonDate = target
                        }.onExitCommand { state.calendarDetail = nil }
                    }
            }
            Text(intervalText).font(.system(size:13,weight:.medium))
            if case .missingHolidayYear(let year) = work {
                MissingHolidayNotice(year:year,state:state,throughYear:state.engine.calendar.component(.year,from:max(start,end)))
            } else {
                Text(workText).font(.caption).foregroundStyle(.secondary)
            }
        }.onDisappear { state.dismiss(.comparisonEnd) }
    }
}

private struct DateCalculator: View {
    @EnvironmentObject private var state: AppState
    @LocalState private var input = "7"
    @LocalState private var direction = 1
    @LocalState private var workDaysOnly = false
    @LocalState private var includingStart = false

    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Text("起点：" + state.engine.key(state.selected))
                Spacer()
                Toggle("包含起点",isOn:$includingStart).toggleStyle(.checkbox)
                    .help("按工作日推算时，只有起点是工作日才会计入天数")
            }.font(.caption)
            HStack(spacing:6) {
                JellySegments("方向",selection:$direction,options:[("向后",1),("向前",-1)],compact:true)
                TextField("天数",text:$input).textFieldStyle(.roundedBorder).multilineTextAlignment(.center)
                    .frame(minWidth:48,maxWidth:72).accessibilityLabel("推算天数")
                JellySegments("单位",selection:$workDaysOnly,options:[("自然日",false),("工作日",true)],compact:true)
            }
            if let amount = Int(input.trimmingCharacters(in:.whitespacesAndNewlines)), amount >= 0 {
                result(for:amount)
            } else {
                Text("请输入大于或等于 0 的整数").font(.caption).foregroundStyle(.red)
            }
        }
    }

    @ViewBuilder private func result(for amount: Int) -> some View {
        let result = state.holidays.calculateDate(from:state.selected,adding:amount * direction,
                                                  workDaysOnly:workDaysOnly,includingStart:includingStart,engine:state.engine)
        switch result {
        case .date(let date):
            let title = state.engine.format(date,"yyyy-MM-dd EEEE")
            HStack {
                Text(title).font(.system(size:13,weight:.medium))
                Spacer()
                Button("查看") { state.jump(to:date) }.accessibilityLabel("跳转到推算日期")
                Button {
                    let unit = workDaysOnly ? "个工作日" : "天"
                    let rule = includingStart ? "包含起点" : "不含起点"
                    let offset = "\(direction > 0 ? "向后" : "向前")推算 \(amount) \(unit)（\(rule)）"
                    state.copyText("起点：" + state.engine.key(state.selected) + "\n" + offset + "\n结果：" + title)
                } label: { Image(systemName:"doc.on.doc") }
                    .help("复制推算结果").accessibilityLabel("复制推算结果")
            }.buttonStyle(.borderless)
        case .outOfRange:
            Text("推算日期超出 1901—2100 年范围").font(.caption).foregroundStyle(.red)
        case .missingHolidayYear(let year):
            MissingHolidayNotice(year:year,state:state)
        }
    }
}

extension View {
    @ViewBuilder
    func overviewRows<ID: Hashable>(height: CGFloat,limit: CGFloat,selected: ID?) -> some View {
        if height > limit {
            ScrollViewReader { proxy in
                ScrollView { self }
                    .frame(height:limit)
                    .onAppear {
                        if let selected { proxy.scrollTo(selected,anchor:.center) }
                    }
            }
        } else {
            self
        }
    }
}

struct OverviewDateLabel: View {
    let key: String
    let weekday: String
    let detail: Color
    @Environment(\.isEnabled) private var enabled
    @LocalState private var hovered = false

    var body: some View {
        HStack(spacing:3) {
            Text(key).monospacedDigit().lineLimit(1).minimumScaleFactor(0.9).underline(enabled && hovered)
            Text(weekday).font(.system(size:10)).foregroundStyle(detail).fixedSize()
        }.onHover { hovered = $0 }
    }
}

struct HolidayDayLabel {
    let short: String
    let weekday: String
    let full: String

    init(_ date: Date,engine: CalendarEngine) {
        let parts = engine.calendar.dateComponents([.month,.day,.weekday],from:date)
        short = "\(parts.month!)/\(parts.day!)"
        weekday = "周" + CalendarMetrics.weekdayTitles(mondayFirst:false)[parts.weekday! - 1]
        full = engine.key(date) + " " + weekday
    }
}

/// Display, help and both copy actions use the same dates and inclusive day count.
private struct HolidayOverviewEntry {
    let period: HolidayPeriod
    let title: String
    let first: HolidayDayLabel
    let last: HolidayDayLabel?
    let days: Int
    let interval: String
    let copyText: String

    init(_ period: HolidayPeriod,engine: CalendarEngine) {
        self.period = period
        title = period.names.joined(separator:"、")
        first = HolidayDayLabel(period.start,engine:engine)
        last = period.start == period.end ? nil : HolidayDayLabel(period.end,engine:engine)
        let prefix = period.status.rawValue + " · " + title + " · " + first.full
        if let last {
            days = engine.days(from:period.start,to:period.end) + 1
            interval = first.short + "–" + last.short + " · \(days) 天"
            copyText = prefix + " 至 " + last.full + "（\(days) 天）"
        } else {
            days = 1
            interval = first.short + " " + first.weekday
            copyText = prefix
        }
    }
}

struct CalendarHolidayOverview: View {
    static let width: CGFloat = 356
    @EnvironmentObject private var state: AppState
    @Environment(\.colorScheme) private var scheme
    @LocalState var year: Int
    let jump: (Date) -> Void
    @LocalState private var checkingYear: Int?

    var body: some View {
        let periods = state.holidays.periods(in:year,engine:state.engine)
        let entries = periods.map { HolidayOverviewEntry($0,engine:state.engine) }
        let title = String(year) + " 年假期与补班"
        let reference = state.engine.calendar.startOfDay(for:state.selected)
        let referenceYear = state.engine.calendar.component(.year,from:reference)
        let selected = periods.first { ($0.start...$0.end).contains(reference) }?.start
        VStack(alignment:.leading,spacing:6) {
            HStack {
                yearButton(-1)
                Text(title).font(.headline)
                yearButton(1)
                Spacer()
                if year != referenceYear {
                    Button("回到 " + String(referenceYear)) { year = referenceYear }
                        .font(.caption).accessibilityLabel("回到所选假期年度")
                }
                Button {
                    state.copyText(([title] + entries.map(\.copyText)).joined(separator:"\n"))
                } label: { Image(systemName:"doc.on.doc") }
                    .help("复制全年假期安排").accessibilityLabel("复制全年假期安排").disabled(periods.isEmpty)
                ScheduleExportButton(schedule:.holidays(year:year,periods:periods))
            }.buttonStyle(.borderless)
            if periods.isEmpty {
                Text(checkingYear == year ? "正在检查调休数据…" : "该年份调休安排未收录")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                let breaks = entries.filter { $0.period.status == .rest }
                let days = breaks.reduce(0) { $0 + $1.days }
                HStack {
                    Text("\(breaks.count) 段假期共 \(days) 天（含周末）")
                    Spacer()
                    Text("补班 \(entries.count - breaks.count) 天")
                }.font(.caption).foregroundStyle(.secondary).padding(.horizontal,7)
                let limit = min(500,max(110,state.availableHeight - 160))
                VStack(alignment:.leading,spacing:6) {
                    ForEach(entries,id:\.period.start) { entry in
                        row(entry,selected:entry.period.start == selected)
                    }
                }.overviewRows(height:CGFloat(periods.count) * 34 - 6,limit:limit,selected:selected)
                    .id(year)
            }
        }.padding(16).frame(width:Self.width)
            .task(id:year) {
                let requestedYear = year
                checkingYear = requestedYear
                await state.ensureHolidayYears([requestedYear])
                if !Task.isCancelled { checkingYear = nil }
            }
    }

    private func yearButton(_ delta: Int) -> some View {
        Button { year += delta } label: { Image(systemName:delta < 0 ? "chevron.left" : "chevron.right") }
            .disabled(!CalendarEngine.supportedYears.contains(year + delta))
            .accessibilityLabel(delta < 0 ? "上一年假期" : "下一年假期")
    }

    private func row(_ entry: HolidayOverviewEntry,selected: Bool) -> some View {
        let period = entry.period
        let label = entry.title + "，" + entry.interval
        let detail = selected ? Color.white : Color.secondary
        let startHint = "跳转到" + entry.first.full
        return HStack(spacing:0) {
            Button { jump(period.start) } label: {
                HStack(spacing:5) {
                    Text(period.status.rawValue).fontWeight(.semibold)
                        .foregroundStyle(selected ? Color.white : state.calendarInk(period.status == .rest ? "rose" : "orange",scheme:scheme))
                    Text(entry.title).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength:0)
                    OverviewDateLabel(key:entry.first.short,weekday:entry.first.weekday,detail:detail)
                        .frame(width:64,alignment:.trailing)
                }.frame(minHeight:28).contentShape(Rectangle())
            }.accessibilityLabel("查看" + label).help(entry.copyText + "\n" + startHint)
                .accessibilityHint(startHint)
                .accessibilityValue(selected ? "所选日期所在安排" : "")
                .accessibilityAddTraits(selected ? .isSelected : [])
            if let last = entry.last {
                Text("至").foregroundStyle(detail).frame(width:22).accessibilityHidden(true)
                Button { jump(period.end) } label: {
                    OverviewDateLabel(key:last.short,weekday:last.weekday,detail:detail)
                        .frame(width:66,height:28,alignment:.leading).contentShape(Rectangle())
                }.accessibilityLabel("查看" + entry.title + "末日，" + last.full)
                    .accessibilityHint("跳转到" + last.full).help("跳转到" + entry.title + "最后一天 · " + last.full)
            }
            if period.status == .rest {
                Text("\(entry.days) 天").font(.caption).foregroundStyle(detail).fixedSize()
                    .frame(width:32,alignment:.trailing).accessibilityHidden(true)
            }
            Button { state.copyText(entry.copyText) } label: {
                Image(systemName:"doc.on.doc").foregroundStyle(detail)
                    .frame(width:22,height:28).contentShape(Rectangle())
            }.padding(.leading,6).accessibilityLabel("复制" + label).help("复制这条安排")
        }.buttonStyle(.plain).font(.system(size:12)).foregroundStyle(selected ? Color.white : Color.primary)
            .padding(.horizontal,7)
            .background(selected ? state.selectionColor : .clear,in:RoundedRectangle(cornerRadius:7))
    }
}
