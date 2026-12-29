import SwiftUI
import CalendarCore

struct CalendarSeasonOverview: View {
    static let width: CGFloat = 356
    @EnvironmentObject private var state: AppState
    @Environment(\.colorScheme) private var scheme
    @LocalState var kind: SeasonKind
    let reference: Date
    let jump: (Date) -> Void
    @LocalState private var browsedYear: Int?

    var body: some View {
        let referenceYear = kind.year(for:reference,engine:state.engine)
        let year = browsedYear ?? referenceYear
        let periods = kind.periods(year:year,engine:state.engine)
        let day = state.engine.calendar.startOfDay(for:reference)
        let active = periods.firstIndex { ($0.start...$0.end).contains(day) }
        let selected = active.map { periods[$0].start }
        let title = String(year) + (kind == .winterNine ? " 年冬至起" : " 年三伏")
        let total = periods.reduce(0) { $0 + $1.duration }
        VStack(alignment:.leading,spacing:10) {
            HStack {
                yearButton(year,-1)
                Text(title).font(.headline)
                yearButton(year,1)
                Spacer()
                if year != referenceYear {
                    Button("回到 " + String(referenceYear)) { browsedYear = nil }
                        .font(.caption).accessibilityLabel("回到所选" + kind.rawValue + "年度")
                }
                Button {
                    state.copyText(([title + " · 共\(total)天"] + periods.map(copyText)).joined(separator:"\n"))
                } label: { Image(systemName:"doc.on.doc") }
                    .help("复制全部" + kind.rawValue).accessibilityLabel("复制全部" + kind.rawValue)
                ScheduleExportButton(schedule:.season(year:year,kind:kind,periods:periods))
            }.buttonStyle(.borderless)
            HStack(spacing:6) {
                if state.preferences.showSanFu != false && state.preferences.showWinterNine != false {
                    JellySegments("时令",selection:Binding(get:{ kind },set:{ kind = $0; browsedYear = nil }),
                                  options:[("三伏",.sanFu),("数九",.winterNine)],compact:true)
                        .frame(width:132)
                } else {
                    Text(kind.rawValue + "总览").font(.system(size:12,weight:.medium))
                }
                Spacer(minLength:0)
                if let active {
                    progress(periods,active:active,day:day,total:total)
                } else if let first = periods.first, let last = periods.last {
                    HStack(spacing:6) {
                        Text("共 \(total) 天").foregroundStyle(.secondary)
                        if year == referenceYear && day < first.start {
                            countdown(from:day,to:first.start,next:first.name)
                        } else {
                            Text(state.engine.format(first.start,"M/d") + "–" + state.engine.format(last.end,"M/d"))
                                .monospacedDigit().foregroundStyle(.secondary)
                        }
                    }.font(.caption).fixedSize()
                }
            }
            let limit = max(100,state.availableHeight - 190)
            VStack(spacing:2) {
                ForEach(periods,id:\.start) { period in
                    row(period,selected:period.start == selected)
                }
            }.overviewRows(height:CGFloat(periods.count) * 32 - 2,limit:limit,selected:selected)
                .id(periods.first?.start)
        }.padding(16).frame(width:Self.width)
    }

    private func progress(_ periods: [SeasonPeriod],active: Int,day: Date,total: Int) -> some View {
        let engine = state.engine
        let current = periods[active]
        let ordinal = engine.days(from:periods[0].start,to:day) + 1
        let position = engine.days(from:current.start,to:day) + 1
        let next = active + 1 < periods.count ? periods[active + 1] : nil
        let description = "\(engine.dayTitle(day))，\(kind.rawValue)第\(ordinal)天，共\(total)天，\(current.name)第\(position)天"
        let title = engine.format(day,"M/d") + " · 第\(ordinal)/\(total)天"
        return VStack(spacing:3) {
            HStack(spacing:3) {
                Text(title).monospacedDigit().help(description).accessibilityLabel(description)
                Spacer(minLength:0)
                countdown(from:day,to:next?.start ?? current.end,next:next?.name)
            }.lineLimit(1).font(.caption)
            progressBar(periods,active:active,position:position,total:total)
        }.frame(width:180)
    }

    @ViewBuilder
    private func countdown(from day: Date,to target: Date,next: String?) -> some View {
        let engine = state.engine
        let remaining = engine.days(from:day,to:target)
        if remaining > 0 {
            let destination = next.map { $0 + "首日" } ?? (kind.rawValue + "最后一天")
            let enabled = engine.supportedDates.contains(target)
            let help = destination + " · " + engine.dayTitle(target) + (enabled ? "，点击跳转" : "，超出支持范围")
            let title = "距" + (next ?? "结束") + " \(remaining) 天"
            Button { jump(target) } label: {
                HStack(spacing:2) {
                    Text(title)
                    if enabled { Image(systemName:"chevron.right").font(.system(size:9,weight:.semibold)) }
                }.foregroundStyle(enabled ? state.calendarInk(scheme:scheme) : Color.secondary).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(!enabled).help(help)
                .accessibilityLabel("跳到" + destination + "，" + engine.key(target))
                .accessibilityValue("距所选日 \(remaining) 天")
        } else {
            Text("最后一天").foregroundStyle(.secondary)
        }
    }

    // One segment per period. A long 中伏 occupies twice the width of 初伏.
    private func progressBar(_ periods: [SeasonPeriod],active: Int,position: Int,total: Int) -> some View {
        GeometryReader { proxy in
            let unit = max(0,proxy.size.width - 2 * CGFloat(periods.count - 1)) / CGFloat(total)
            HStack(spacing:2) {
                ForEach(periods.indices,id:\.self) { index in
                    let duration = periods[index].duration
                    let filled = index == active ? position : (index < active ? duration : 0)
                    Capsule().fill(Color.secondary.opacity(0.19)).frame(width:unit * CGFloat(duration))
                        .overlay(alignment:.leading) {
                            Capsule().fill(state.calendarInk(scheme:scheme)).frame(width:unit * CGFloat(filled))
                        }
                }
            }
        }.frame(height:3).accessibilityHidden(true)
    }

    private func yearButton(_ year: Int,_ delta: Int) -> some View {
        return Button { browsedYear = year + delta } label: {
            Image(systemName:delta < 0 ? "chevron.left" : "chevron.right")
        }.disabled(!kind.supportedYears.contains(year + delta)).accessibilityLabel(delta < 0 ? "上一年时令" : "下一年时令")
    }

    private func row(_ period: SeasonPeriod,selected: Bool) -> some View {
        let engine = state.engine
        let bounds = engine.supportedDates
        let target = max(period.start,bounds.lowerBound)
        let canStart = target <= period.end && target <= bounds.upperBound
        let canEnd = bounds.contains(period.end)
        let first = engine.key(period.start), last = engine.key(period.end)
        let label = period.name + "，" + first + " 至 " + last + "，共\(period.duration)天"
        let startHint = canStart ? "跳转到" + engine.dayTitle(target) : "超出日历支持范围"
        let endHint = canEnd ? "跳转到" + engine.dayTitle(period.end) : "超出日历支持范围"
        let detail = selected ? Color.white : Color.secondary
        return HStack(spacing:0) {
            Button { jump(target) } label: {
                HStack(spacing:0) {
                    Text(period.name).fontWeight(.semibold).frame(width:32,alignment:.leading)
                    endpoint(first,date:period.start,detail:detail)
                    Spacer(minLength:0)
                    Text("至").foregroundStyle(detail).frame(width:24)
                }.frame(width:Self.width / 2 - 20,height:30).contentShape(Rectangle())
            }.disabled(!canStart).help(startHint)
                .accessibilityLabel("查看" + label).accessibilityHint(startHint)
                .accessibilityValue(selected ? "所选日期所在时段" : "")
                .accessibilityAddTraits(selected ? .isSelected : [])
            Button { jump(period.end) } label: {
                endpoint(last,date:period.end,detail:detail)
                    .frame(maxWidth:.infinity,minHeight:30,alignment:.leading).contentShape(Rectangle())
            }.disabled(!canEnd).help(endHint)
                .accessibilityLabel("查看" + period.name + "末日，" + last).accessibilityHint(endHint)
            Text("\(period.duration) 天").font(.caption).foregroundStyle(detail).fixedSize()
                .padding(.leading,6).accessibilityHidden(true)
            Button { state.copyText(copyText(period)) } label: {
                Image(systemName:"doc.on.doc").foregroundStyle(detail)
                    .frame(width:22,height:28).contentShape(Rectangle())
            }.padding(.leading,5).accessibilityLabel("复制" + label).help("复制" + period.name + "日期")
        }.buttonStyle(.plain).font(.system(size:12)).foregroundStyle(selected ? Color.white : Color.primary)
            .padding(.horizontal,7)
            .background(selected ? state.selectionColor : .clear,in:RoundedRectangle(cornerRadius:7))
    }

    private func endpoint(_ key: String,date: Date,detail: Color) -> some View {
        let weekday = state.engine.calendar.component(.weekday,from:date)
        return OverviewDateLabel(key:key,weekday:"周" + CalendarMetrics.weekdayTitles(mondayFirst:false)[weekday - 1],detail:detail)
    }

    private func copyText(_ period: SeasonPeriod) -> String {
        period.name + " · " + state.engine.key(period.start) + " 至 " + state.engine.key(period.end)
            + "（\(period.duration) 天）"
    }
}
