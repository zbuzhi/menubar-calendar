import SwiftUI
import CalendarCore

struct CalendarMonthGrid: View {
    let month: Date
    var hoverEnabled = true
    @EnvironmentObject var state: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme
    private var accentInk: Color { state.calendarInk(scheme:scheme) }
    private var restInk: Color { state.calendarInk("rose",scheme:scheme) }
    private var workInk: Color { state.calendarInk("orange",scheme:scheme) }
    private var needsTextBacking: Bool { state.preferences.material != "solid" && !reduceTransparency && contrast != .increased }

    var body: some View {
        let dates = state.engine.monthDays(month,mondayFirst:state.preferences.mondayFirst)
        let weekdays = CalendarMetrics.weekdayTitles(mondayFirst:state.preferences.mondayFirst)
        let tracksHover = hoverEnabled && !reduceTransparency && contrast != .increased && state.preferences.motion != "off"
        return VStack(spacing:CalendarMetrics.weekSpacing) {
            HStack(spacing:2) {
                ForEach(weekdays,id:\.self) { day in
                    Text(day).font(.system(size:11,weight:.medium))
                        .foregroundStyle(day == "六" || day == "日" ? restInk : .secondary)
                        .frame(maxWidth:.infinity)
                }
            }.frame(height:CalendarMetrics.weekdayHeight)
                .accessibilityHidden(true)
            ForEach(0..<(dates.count / 7),id:\.self) { row in
                let week = dates[(row*7)..<(row*7+7)]
                let layout = state.weekLayout(week)
                HStack(spacing:2) {
                    ForEach(week,id:\.self) { date in
                        dayCell(date,icons:layout.icons,secondaryLabels:layout.secondaryLabels,
                                seasonLine:layout.seasonLine,height:layout.height,tracksHover:tracksHover)
                    }
                }
            }
        }
        .coordinateSpace(name:"month-grid")
        .backgroundPreferenceValue(DayCellFrames.self) { frames in
            if tracksHover {
                JellyHoverLayer(frames:Array(frames.values),color:NSColor(accentInk),mode:reduceMotion ? "off" : state.preferences.motion)
                    .accessibilityHidden(true)
            }
        }
    }
    private func dayCell(_ date: Date, icons: Bool, secondaryLabels: Bool, seasonLine: Bool,
                         height: CGFloat, tracksHover: Bool) -> some View {
        let e = state.engine, p = state.preferences
        let key = e.key(date), selected = e.calendar.isDate(date,inSameDayAs:state.selected)
        let currentMonth = e.calendar.isDate(date,equalTo:month,toGranularity:.month)
        let term = SolarTerms.on(date,engine:e)
        let lunar = e.lunar(date), zodiac = e.zodiac(date)
        let names = state.dayNames(date,lunar:lunar,term:term)
        let holiday = p.holidays ? state.holidays.entries[key] : nil
        let today = e.calendar.isDate(date,inSameDayAs:state.currentDay)
        let supported = CalendarEngine.supportedYears.contains(e.calendar.component(.year,from:date))
        let rest = holiday.map { $0.status == .rest } ?? e.calendar.isDateInWeekend(date)
        let note = state.hasNotes(on:key)
        let season = state.seasonalDay(on:date)
        let start = season?.day == 1 ? season?.name : nil
        let special = (names + [seasonLine ? nil : start].compactMap { $0 }).joined(separator:"·")
        let isLabelled = !special.isEmpty || start != nil
        let adjacent = !selected && !today && !currentMonth
        let emphasis = adjacent && contrast != .increased ? 0.64 : 1.0
        let subtitle = special.isEmpty ? (p.lunar ? lunar.short : nil) : special
        let details = [e.dayTitle(date), "农历\(lunar.monthName)\(lunar.dayName)", zodiac.name,
                       names.isEmpty ? nil : names.joined(separator:"，"), season.map { $0.title + "（" + $0.interval + "）" },
                       holiday?.name, today ? "今天" : nil, note ? "有小记" : nil].compactMap { $0 }
        return Button { state.select(date) } label: {
            VStack(spacing:3) {
                Text(String(e.calendar.component(.day,from:date)))
                    .font(.system(size:CalendarMetrics.dateFontSize,weight:state.textWeight(selected || today ? .semibold : .medium)))
                    .foregroundStyle(selected ? .white : rest ? restInk : .primary)
                    .opacity(emphasis)
                if secondaryLabels {
                    VStack(spacing:1) {
                        Text(subtitle ?? " ")
                        if seasonLine { Text(start ?? " ") }
                    }.font(.system(size:9)).lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundStyle(selected ? .white : isLabelled ? accentInk : SettingsPalette(scheme).secondary)
                        .opacity(isLabelled ? 1 : emphasis)
                        .padding(.horizontal,2)
                        .background {
                            if needsTextBacking && !selected && isLabelled {
                                RoundedRectangle(cornerRadius:3).fill(SettingsPalette(scheme).backing)
                            }
                        }
                }
                if icons {
                    HStack(spacing:7) {
                        if p.zodiacLeft { zodiacItem(zodiac,selected:selected); termItem(term,selected:selected) }
                        else { termItem(term,selected:selected); zodiacItem(zodiac,selected:selected) }
                    }.frame(height:max(9,state.effectiveIconSize)).opacity(emphasis)
                }
            }
            .frame(maxWidth:.infinity).frame(height:height)
            .background { if selected { RoundedRectangle(cornerRadius:10).fill(state.selectionColor) } }
            .overlay { if today && !selected { RoundedRectangle(cornerRadius:10).strokeBorder(accentInk.opacity(0.6),lineWidth:1) } }
            .overlay(alignment:.topTrailing) {
                if let holiday {
                    Text(holiday.status.rawValue).font(.system(size:7,weight:.semibold))
                        .foregroundStyle(selected ? .white : holiday.status == .rest ? restInk : workInk)
                        .padding(2)
                        .background {
                            if needsTextBacking && !selected {
                                RoundedRectangle(cornerRadius:3).fill(SettingsPalette(scheme).backing)
                            }
                        }
                        .padding(.top,2)
                        .padding(.trailing,3)
                }
            }
            .overlay(alignment:.bottomTrailing) {
                if note { Circle().fill(selected ? .white : accentInk).frame(width:4,height:4).padding(4) }
            }
            .contentShape(RoundedRectangle(cornerRadius:10))
        }.buttonStyle(.plain).disabled(!supported)
        .background {
            if tracksHover && supported {
                GeometryReader { geometry in
                    Color.clear.preference(key:DayCellFrames.self,value:[key:geometry.frame(in:.named("month-grid"))])
                }
            }
        }
        .help(details.joined(separator:" · "))
        .accessibilityLabel(details.joined(separator:"，"))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .contextMenu {
            if supported { CalendarDayActions(date:date) }
        }
    }
    @ViewBuilder private func zodiacItem(_ zodiac: Zodiac, selected: Bool) -> some View {
        if state.preferences.zodiac == "icon" {
            ZodiacIcon(index:zodiac.index).frame(width:state.effectiveIconSize,height:state.effectiveIconSize)
                .animation(reduceMotion ? nil : .interactiveSpring(response:0.18,dampingFraction:0.88),value:state.effectiveIconSize)
                .foregroundStyle(selected ? .white.opacity(0.85) : .secondary)
        } else if state.preferences.zodiac == "text" {
            Text(zodiac.name).font(.system(size:7)).foregroundStyle(selected ? .white.opacity(0.85) : .secondary)
        }
    }
    @ViewBuilder private func termItem(_ term: SolarTerm?, selected: Bool) -> some View {
        if state.preferences.termIcons, let term {
            Image(systemName:termSymbol(term.index)).font(.system(size:state.effectiveIconSize - 1)).foregroundStyle(selected ? .white : accentInk.opacity(0.8))
                .animation(reduceMotion ? nil : .interactiveSpring(response:0.18,dampingFraction:0.88),value:state.effectiveIconSize)
        }
    }
    private func termSymbol(_ i: Int) -> String { ["snowflake","snowflake","leaf","cloud.rain","bolt","leaf","leaf","cloud.rain","sun.max","leaf","leaf","sun.max","sun.max","sun.max","leaf","sun.haze","drop","leaf","drop","leaf","snowflake","cloud.snow","cloud.snow","moon.stars"][i] }
}

struct CalendarDayActions: View {
    let date: Date
    @EnvironmentObject private var state: AppState

    var body: some View {
        Button("复制该日期 · \(state.engine.key(date))") { state.copy("{yyyy}-{MM}-{dd}",date:date) }
        Button("复制该日期 · 中文日期与星期") { state.copy("{yyyy}年{M}月{d}日 {weekday}",date:date) }
        Button("复制该日期 · 农历") { state.copy("{ganzhi}年{lunar}",date:date) }
        Button("与另一日期比较") { state.showComparison(from:date) }
        Button("添加 / 编辑当天小记") {
            state.select(date)
            state.noteEditorDate = date
        }
    }
}
