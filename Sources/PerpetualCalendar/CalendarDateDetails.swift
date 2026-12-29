import SwiftUI
import CalendarCore

/// Compact date information shared by the calendar and native layout previews.
struct CalendarDateDetails: View {
    @EnvironmentObject var state: AppState
    @Environment(\.colorScheme) private var scheme

    private var accentInk: Color { state.calendarInk(scheme:scheme) }
    var body: some View {
        let date = state.selected, p = state.preferences
        let sameMonth = state.engine.calendar.isDate(date,equalTo:state.month,toGranularity:.month)
        VStack(alignment:.leading,spacing:9) {
            Divider()
            HStack(alignment:.center,spacing:6) {
                if sameMonth {
                    Text(state.engine.format(date,"M月d日")).font(.system(size:18,weight:.semibold)).fixedSize()
                } else {
                    Button { state.jump(to:date) } label: {
                        Label(state.engine.format(date,"yyyy年M月d日"),systemImage:"arrow.uturn.backward")
                            .font(.system(size:15,weight:.semibold)).foregroundStyle(accentInk).fixedSize()
                    }.buttonStyle(.plain).help("返回选中日期所在月份")
                        .accessibilityHint("返回选中日期所在月份")
                }
                Text(state.engine.format(date,"EEEE")).font(.system(size:13)).fixedSize()
                if p.showSanFu != false || p.showWinterNine != false { seasonButton(date) }
                Button { state.calendarDetail = .terms } label: { disclosureTitle("节气").fixedSize() }
                    .buttonStyle(.plain).help("查看二十四节气总览").accessibilityLabel("查看二十四节气总览")
                    .popover(isPresented:state.presenting(.terms)) {
                        CalendarTermOverview(reference:date) { target in
                            state.calendarDetail = nil
                            state.jump(to:target)
                        }
                        .onExitCommand { state.calendarDetail = nil }
                    }
                Spacer(minLength:0)
                if p.showMoon { moonButton(date).layoutPriority(-1) }
            }
            if let names = state.overlappingDayNames {
                Text(names).font(.system(size:11,weight:.medium)).foregroundStyle(accentInk)
            }
            if p.lunar || p.showYear || p.showGanZhi { metadata(date) }
            if p.showDayProgress {
                Divider()
                seasonalProgress(date)
            }
            if p.showCapsule { annualProgress(date) }
            else if p.showWeek { weekSummary(date) }
            if p.showHolidayCountdown { holidayCountdown(date) }
            if p.showNotes { noteButton(date) }
        }
        .onDisappear {
            switch state.calendarDetail {
            case .moon,.holidays,.seasons,.terms: state.calendarDetail = nil
            default: break
            }
        }
        .onChange(of:p.showWinterNine) { _ in state.dismiss(.seasons) }
        .onChange(of:p.showSanFu) { _ in state.dismiss(.seasons) }
        .onChange(of:p.showMoon) { shown in if !shown { state.dismiss(.moon) } }
        .onChange(of:p.showHolidayCountdown) { shown in if !shown { state.dismiss(.holidays) } }
    }

    private func disclosureTitle(_ title: String) -> some View {
        HStack(spacing:3) {
            Text(title).lineLimit(1).minimumScaleFactor(0.85)
            Image(systemName:"chevron.down").font(.system(size:8,weight:.semibold))
        }.font(.system(size:11,weight:.medium)).foregroundStyle(accentInk)
            .frame(minHeight:22).contentShape(Rectangle())
    }

    private func seasonButton(_ date: Date) -> some View {
        let season = state.seasonalDay(on:date)
        let winter = state.preferences.showWinterNine != false
        let summer = state.preferences.showSanFu != false
        let kind: SeasonKind = winter && summer ? .preferred(on:date,engine:state.engine) : (winter ? .winterNine : .sanFu)
        let title = season?.title ?? (winter && summer ? "三伏与数九总览" : kind.rawValue + "总览")
        let hint = season.map { $0.interval + "，点击查看" + kind.rawValue + "总览" } ?? "查看每一伏或每一九的起止日期"
        return Button { state.calendarDetail = .seasons } label: { disclosureTitle(title) }
            .buttonStyle(.plain).help(hint).accessibilityLabel(title).accessibilityHint(hint)
            .popover(isPresented:state.presenting(.seasons)) {
                CalendarSeasonOverview(kind:kind,reference:date) { target in
                    state.calendarDetail = nil
                    state.jump(to:target)
                }
                .onExitCommand { state.calendarDetail = nil }
            }
    }

    private func metadata(_ date: Date) -> some View {
        let p = state.preferences, lunar = state.engine.lunar(date)
        let parts = [p.lunar ? "农历"+lunar.monthName+lunar.dayName : nil,
                     p.showYear ? lunar.yearName+"年 · "+lunar.animal+"年" : nil].compactMap { $0 }
        return ViewThatFits(in:.horizontal) {
            HStack(spacing:8) {
                if !parts.isEmpty { Text(parts.joined(separator:" · ")).fixedSize() }
                Spacer(minLength:0)
                if p.showGanZhi { stems(date).fixedSize() }
            }
            VStack(alignment:.leading,spacing:4) {
                if !parts.isEmpty { Text(parts.joined(separator:" · ")) }
                if p.showGanZhi { stems(date) }
            }
        }.font(.system(size:10))
    }

    private func stems(_ date: Date) -> some View {
        Text(state.engine.stemMonth(date)+" · "+state.engine.stemDay(date))
            .foregroundStyle(.secondary)
            .help("干支月以节气交节时刻换月，日干支按北京时间零点换日")
    }

    private func seasonalProgress(_ date: Date) -> some View {
        let e = state.engine, terms = SolarTerms.surrounding(date,engine:e), zodiac = e.zodiac(date)
        return VStack(alignment:.leading,spacing:5) {
            HStack {
                Text(terms.current.name+" 第\(e.days(from:terms.current.date,to:date)+1)天")
                Spacer(minLength:0)
                Text(zodiac.name+" 第\(zodiac.day)天")
            }.font(.system(size:11))
            Text("距\(terms.next.name)还有\(e.days(from:date,to:terms.next.date))天 · 约\(e.format(terms.next.date,"M月d日")) \(terms.next.localTime(engine:e))交节")
                .font(.system(size:10)).foregroundStyle(.secondary)
                .help("按北京时间估算。远期节气若接近午夜，日期可能相差一天。")
        }
    }

    private func weekText(_ date: Date) -> String {
        let week = state.engine.week(date,iso:state.preferences.isoWeek)
        return "\(String(week.year))年 · 第\(week.week)周"
    }

    private func weekSummary(_ date: Date) -> some View {
        Text(weekText(date)+" · 公历年第\(state.engine.progress(date,lunar:false).day)天")
            .font(.system(size:10)).foregroundStyle(.secondary)
    }

    private var calendarToggle: some View {
        JellySegments("年度历法",selection:$state.preferences.lunarProgress,
                      options:[("公",false),("农",true)],compact:true).frame(width:54)
    }

    private func annualProgress(_ date: Date) -> some View {
        let p = state.preferences
        let progress = state.engine.progressForDay(date,lunar:p.lunarProgress)
        let title = "\(p.lunarProgress ? "农历" : "公历")年已过 \(String(format:"%.1f",progress.fraction*100))%"
        let days = "第\(progress.day)天 / \(progress.total)天"
        let statistics = (p.showWeek && !p.lunarProgress ? weekText(date)+" · " : "") + days
        return VStack(alignment:.leading,spacing:5) {
            if p.showWeek && p.lunarProgress { weekSummary(date) }
            ViewThatFits(in:.horizontal) {
                HStack(spacing:7) {
                    Text(title).font(.system(size:10)).fixedSize()
                    Spacer(minLength:0)
                    Text(statistics).font(.system(size:9)).foregroundStyle(.secondary).fixedSize()
                    calendarToggle
                }
                VStack(spacing:5) {
                    HStack {
                        Text(title).font(.system(size:10))
                        Spacer(minLength:0)
                        calendarToggle
                    }
                    Text(statistics).font(.system(size:10)).foregroundStyle(.secondary)
                        .frame(maxWidth:.infinity,alignment:.leading)
                }
            }
            GeometryReader { geometry in
                ZStack(alignment:.leading) {
                    Capsule().fill(.primary.opacity(0.07))
                    Capsule().fill(LinearGradient(colors:[accentInk,accentInk.opacity(0.5),.orange.opacity(0.65)],
                                                  startPoint:.leading,endPoint:.trailing))
                        .frame(width:geometry.size.width*progress.fraction)
                }
            }.frame(height:3)
                .accessibilityHidden(true)
        }.padding(.vertical,3)
    }

    private func breakButton(_ upcoming: (name: String,start: Date,days: Int),year: Int,summary: String) -> some View {
        let (name,start,days) = upcoming
        let engine = state.engine
        let day = HolidayDayLabel(start,engine:engine)
        let prefix = engine.calendar.component(.year,from:start) == year ? "" : "次年 "
        let title = "\(name)假期 \(prefix)\(day.short) 起 · \(days) 天后"
        return Button { state.jump(to:start) } label: {
            HStack(spacing:3) {
                Text(title).monospacedDigit().fixedSize(horizontal:false,vertical:true)
                Image(systemName:"arrow.up.right").font(.system(size:8)).foregroundStyle(accentInk)
            }.frame(minHeight:20).contentShape(Rectangle())
        }.buttonStyle(.plain).help("从所选日算起，" + summary + "\n前往放假首日 " + day.full)
            .accessibilityLabel("跳到假期首日，" + name + "，" + engine.dayTitle(start))
            .accessibilityValue(summary)
    }

    private func holidayCountdown(_ date: Date) -> some View {
        let text: String
        let engine = state.engine
        let year = engine.calendar.component(.year,from:date)
        let today = engine.calendar.isDate(date,inSameDayAs:state.currentDay)
        let makeup = state.holidays.nextMakeupDay(from:date,engine:engine)
        let isMakeup = makeup.map { engine.calendar.isDate($0,inSameDayAs:date) } ?? false
        let workText = isMakeup ? (today ? "今天补班" : "当天补班") : ""
        let workInk = state.calendarInk("orange",scheme:scheme)
        var upcoming: (name: String,start: Date,days: Int)?
        var missingYear: Int?
        switch state.holidays.breakCountdown(from:date,engine:engine) {
        case let .upcoming(name,start,days):
            upcoming = (name,start,days)
            text = "距\(name)假期还有 \(days) 天"
        case let .current(name,day,duration):
            text = name + "假期 · " + (duration == 1 ? "1 天" : "第 \(day)/\(duration) 天")
        case nil:
            if !state.holidays.coveredYears.contains(year) {
                text = "该年份调休安排未收录"
                missingYear = year
            } else {
                text = makeup == nil ? "暂无已收录的后续假期" : ""
                if !state.holidays.coveredYears.contains(year + 1) { missingYear = year + 1 }
            }
        }
        let summary = [workText,text].filter { !$0.isEmpty }.joined(separator:"，")
        return HStack(spacing:6) {
            Image(systemName:"calendar.badge.clock").foregroundStyle(.secondary).accessibilityHidden(true)
            if isMakeup { Text(workText).fontWeight(.semibold).foregroundStyle(workInk).fixedSize() }
            if let upcoming {
                breakButton(upcoming,year:year,summary:text)
            }
            Button { state.calendarDetail = .holidays } label: {
                HStack(spacing:4) {
                    if upcoming == nil && !text.isEmpty {
                        Text(text).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    }
                    Text("假期总览").foregroundStyle(accentInk).fixedSize()
                    Image(systemName:"chevron.right").font(.system(size:8)).foregroundStyle(accentInk)
                }.frame(minHeight:20).contentShape(Rectangle())
            }.buttonStyle(.plain).help("查看" + String(year) + "年假期与补班")
            .accessibilityLabel("查看全年假期与补班").accessibilityValue(summary)
            .popover(isPresented:state.presenting(.holidays)) {
                CalendarHolidayOverview(year:year) { target in
                    state.calendarDetail = nil
                    state.jump(to:target)
                }
                .onExitCommand { state.calendarDetail = nil }
            }
            if let makeup, !isMakeup {
                let label = HolidayDayLabel(makeup,engine:engine)
                Spacer(minLength:0)
                Button { state.jump(to:makeup) } label: {
                    HStack(spacing:3) {
                        Text(label.short + " " + label.weekday + "补班").fontWeight(.medium)
                        Image(systemName:"arrow.up.right").font(.system(size:8))
                    }.foregroundStyle(workInk).padding(.horizontal,6).padding(.vertical,3)
                        .background(workInk.opacity(0.09),in:Capsule()).contentShape(Capsule())
                }.buttonStyle(.plain).fixedSize().help("查看补班日 " + label.full)
                    .accessibilityLabel("查看补班日，" + engine.dayTitle(makeup))
            }
        }.font(.system(size:10))
            .task(id:missingYear) {
                if let missingYear { await state.ensureHolidayYears([missingYear]) }
            }
    }

    private func noteButton(_ date: Date) -> some View {
        let summary = state.note
        let open = state.isShowingNote(on:date)
        return VStack(spacing:4) {
            Divider()
            Button { state.toggleNoteEditor(date) } label: {
                HStack(spacing:8) {
                    Image(systemName:"square.and.pencil").foregroundStyle(accentInk)
                    Text("小记").fontWeight(.medium).fixedSize()
                    Text(summary.isEmpty ? "添加当天记录" : summary)
                        .lineLimit(1).foregroundStyle(summary.isEmpty ? .secondary : .primary)
                    Spacer(minLength:0)
                    Image(systemName:open ? "chevron.down" : "chevron.right").font(.system(size:9)).foregroundStyle(.secondary)
                }.font(.system(size:12)).padding(.vertical,7).contentShape(Rectangle())
            }.buttonStyle(.plain).help(open ? "关闭当天小记" : "打开当天小记")
                .accessibilityLabel(summary.isEmpty ? "小记，添加当天记录" : "小记，" + summary)
                .accessibilityValue(open ? "已打开" : "未打开")
        }
    }

    private func moonButton(_ date: Date) -> some View {
        let moon = MoonDay(date:date,engine:state.engine)
        return Button { state.calendarDetail = .moon } label: {
            ViewThatFits(in:.horizontal) {
                HStack(spacing:5) {
                    MoonDisc(fraction:moon.noon.fraction).frame(width:22,height:22)
                    Text(moon.name).font(.system(size:10)).foregroundStyle(.secondary)
                }.fixedSize()
                MoonDisc(fraction:moon.noon.fraction).frame(width:22,height:22)
            }
        }.buttonStyle(.plain).help("查看月龄、亮面与近期月相").accessibilityLabel("月相，\(moon.name)")
            .accessibilityHint("查看月龄、亮面以及近期新月、上弦月、满月和下弦月的日期")
            .popover(isPresented:state.presenting(.moon)) {
                CalendarMoonOverview(reference:date,moon:moon) { target in
                    state.calendarDetail = nil
                    state.jump(to:target)
                }
                .onExitCommand { state.calendarDetail = nil }
            }
    }
}
