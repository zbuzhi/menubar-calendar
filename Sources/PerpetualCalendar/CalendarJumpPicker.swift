import SwiftUI
import CalendarCore

struct CalendarJumpPicker: View {
    let initialDate: Date
    @ObservedObject private var state: AppState
    private var today: Date { state.currentDay }
    private var engine: CalendarEngine { state.engine }
    enum Purpose: Equatable {
        case jump, comparison(Date), noteMove

        var action: String {
            switch self {
            case .jump: return "前往"
            case .comparison: return "设为终点"
            case .noteMove: return "选用日期"
            }
        }
    }

    let purpose: Purpose
    private var comparisonStart: Date? {
        if case let .comparison(start) = purpose { return start }
        return nil
    }
    private var title: String {
        switch purpose {
        case .jump: return isLunar ? "按农历查找日期" : "跳转日期 · 1901—2100"
        case .comparison: return "查找对比终点"
        case .noteMove: return "查找移动日期"
        }
    }
    let onJump: (Date) -> Void
    @Environment(\.dismiss) private var dismiss
    @LocalState private var text: String
    @LocalState private var showsError = false
    @LocalState private var isLunar = false
    @LocalState private var lunar: LunarJumpSelection?
    @FocusState private var inputFocused: Bool

    private struct DateSpan {
        let name: String
        let start: Date
        let end: Date
        var selectedDay: Int?
        var hint: String?
    }

    private struct CivilInput {
        let date: Date?
        var label: String?
        var alternatives: [Date]?
        var daysRemaining: Int?
        var span: DateSpan?
        enum Issue { case invalid(String), missingYear(Int,message: String? = nil) }
        var validation: Issue?
        var blocksSubmission: Bool { alternatives != nil || validation != nil || (span != nil && date == nil) }
    }

    init(initialDate: Date,state: AppState,purpose: Purpose = .jump,onJump: @escaping (Date) -> Void) {
        // A legacy note may have a valid date outside the lookup range. Keep its text intact.
        let limits = state.engine.supportedDates
        self.initialDate = min(max(initialDate,limits.lowerBound),limits.upperBound)
        self.state = state
        self.purpose = purpose
        self.onJump = onJump
        _text = LocalState(initialValue:state.engine.key(initialDate))
    }

    var body: some View {
        let input = isLunar ? nil : civilInput
        let preview = isLunar ? lunar?.date(engine:engine) : input?.date
        VStack(alignment:.leading,spacing:12) {
            Text(title).font(.headline)
                .animation(nil,value:isLunar)
            JellySegments("跳转历法",selection:Binding(get:{ isLunar },set:switchCalendar),
                          options:[("公历",false),("农历",true)])
            if isLunar, let choice = Binding($lunar) {
                LunarJumpFields(selection:choice,engine:engine,submit:submit).transition(.identity)
            } else if let input {
                civilFields(input).transition(.identity)
            }
            HStack(spacing:6) {
                if let preview {
                    Text(distance(to:preview)).font(.caption).monospacedDigit()
                        .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }
                Spacer(minLength:0)
                if purpose != .jump {
                    Button { dismiss() } label: {
                        Text("取消").foregroundStyle(.primary)
                            .frame(minWidth:48,minHeight:24).contentShape(Rectangle())
                    }.buttonStyle(.plain).keyboardShortcut(.cancelAction)
                }
                Button(purpose.action,action:submit).keyboardShortcut(.defaultAction)
                    .disabled(isLunar ? preview == nil : text.isEmpty || input?.blocksSubmission == true)
            }
        }
        .padding(20).frame(width:300)
    }

    private func distance(to date: Date) -> String {
        let days = engine.days(from:comparisonStart ?? today,to:date)
        if comparisonStart != nil {
            if days == 0 { return "与起点同一天" }
            return days < 0 ? "比起点早 \(-days) 天" : "比起点晚 \(days) 天"
        }
        if days == 0 { return "今天" }
        return days < 0 ? "\(-days) 天前" : "距今天还有 \(days) 天"
    }

    private var civilInput: CivilInput {
        guard let text = CalendarEngine.boundedJumpQuery(text) else {
            return CivilInput(date:nil,validation:.invalid("内容过长，请只输入一个日期或名称。"))
        }
        if let offset = CalendarEngine.workdayOffset(from:text) {
            let origin = engine.calendar.startOfDay(for:today)
            switch state.holidays.calculateDate(from:origin,adding:offset,workDaysOnly:true,engine:engine) {
            case .date(let date):
                let direction = offset > 0 ? "之后" : "之前"
                return CivilInput(date:date,label:"今天\(direction)第 \(abs(offset)) 个工作日")
            case .missingHolidayYear(let year):
                return CivilInput(date:nil,validation:.missingYear(year))
            case .outOfRange:
                return CivilInput(date:nil,validation:.invalid("工作日超出 1901—2100 年范围。"))
            }
        }
        if text.contains("工作日") {
            return CivilInput(date:nil,validation:.invalid("请输入下个工作日、+3工作日或2个工作日前。"))
        }
        if text.contains("假期") || text.contains("补班") {
            return holidayInput(text)
        }
        if let season = engine.seasonSpan(from:text,reference:initialDate,now:today) {
            let canStart = engine.supportedDates.contains(season.start)
            let hint: String
            if !canStart || !engine.supportedDates.contains(season.end) {
                hint = "仅可前往 1901—2100 年内的日期。"
            } else if season.name == SeasonKind.winterNine.rawValue {
                hint = "按冬至年份查整轮，可输入「数九第22天」或「数九最后一天」。"
            } else {
                hint = "从初伏起连续计数，可输入「三伏第30天」或「三伏最后一天」。"
            }
            return CivilInput(date:canStart ? season.start : nil,
                              span:DateSpan(name:season.name,start:season.start,end:season.end,hint:hint))
        }
        if let next = engine.nextNamedDate(from:text,now:today) {
            return CivilInput(date:next.date,label:next.label,daysRemaining:engine.days(from:today,to:next.date))
        }
        if let day = engine.seasonDayJump(from:text,reference:initialDate) {
            switch day {
            case .match(let date,let label):
                return CivilInput(date:date,label:label)
            case .invalidDay(let period,let duration):
                return CivilInput(date:nil,validation:.invalid("\(period)共 \(duration) 天，请输入第 1 至 \(duration) 天。"))
            }
        }
        if let match = engine.seasonalJump(from:text,reference:initialDate) {
            return CivilInput(date:match.date,label:match.label)
        }
        if let match = engine.festivalJump(from:text,reference:initialDate) {
            if match.dates.count == 1 { return CivilInput(date:match.dates[0],label:match.name) }
            let label = match.dates.isEmpty ? "\(match.year) 年没有\(match.name)" : match.name
            return CivilInput(date:nil,label:label,alternatives:match.dates)
        }
        return CivilInput(date:engine.jumpDate(from:text,now:today))
    }

    private func holidayInput(_ query: String) -> CivilInput {
        switch state.holidays.holidayJump(from:query,reference:initialDate,now:today,engine:engine) {
        case .match(let period,let date):
            if period.status == .work {
                return CivilInput(date:date,label:"调休补班",daysRemaining:engine.days(from:today,to:date))
            }
            let name = period.names.joined(separator:"、") + "假期"
            let day = engine.days(from:period.start,to:date) + 1
            return CivilInput(date:date,span:DateSpan(name:name,start:period.start,end:period.end,selectedDay:day))
        case .missingHolidayYear(let year):
            return CivilInput(date:nil,validation:.missingYear(year,message:"\(year) 年调休未收录，暂时查不到假期和补班。"))
        case .noBreak(let year,let name):
            return CivilInput(date:nil,validation:.invalid("\(year) 年的安排中没有\(name)假期。"))
        case .invalidDay(let period,let duration):
            let title = period.names.joined(separator:"、")
            let hint = duration == 1 ? "只有 1 天。" : "共 \(duration) 天，请输入第 1 至 \(duration) 天。"
            return CivilInput(date:nil,validation:.invalid(title + "假期" + hint))
        case .outOfRange:
            return CivilInput(date:nil,validation:.invalid("放假安排超出 1901—2100 年范围。"))
        case nil:
            return CivilInput(date:nil,validation:.invalid("可输入春节假期、五一假期第2天、下个假期或下次补班。"))
        }
    }

    private func civilFields(_ input: CivilInput) -> some View {
        return VStack(alignment:.leading,spacing:12) {
            TextField("yyyy-MM-dd",text:Binding(get:{ text },set:{
                if text != $0 { text = $0; showsError = false }
            }))
                .textFieldStyle(.roundedBorder).focused($inputFocused)
                .accessibilityLabel("输入日期").accessibilityHint("可粘贴日期，输入下周一、下个工作日、三九第4天或中伏最后一天。也可查春节假期、下个假期或下次补班。")
                .onSubmit(submit)
            if let validation = input.validation {
                switch validation {
                case .invalid(let message):
                    Text(message).font(.caption).foregroundStyle(.red).fixedSize(horizontal:false,vertical:true)
                case .missingYear(let year,let message):
                    MissingHolidayNotice(year:year,state:state,unavailableMessage:message)
                }
            } else if let span = input.span {
                periodPreview(span,selected:input.date)
            } else if let dates = input.alternatives, let label = input.label {
                if dates.isEmpty {
                    Text(label).font(.callout)
                    Text("可更换公历年份再查。").font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("这一年有两次" + label + "，请选择日期").font(.callout)
                    ForEach(dates,id:\.self) { date in
                        Button { onJump(date) } label: {
                            HStack {
                                VStack(alignment:.leading,spacing:2) {
                                    Text(engine.dayTitle(date)).monospacedDigit()
                                    Text(distance(to:date)).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName:"arrow.right")
                            }.contentShape(Rectangle())
                        }.buttonStyle(.borderless)
                            .accessibilityLabel(purpose.action + (purpose == .jump ? "" : "，") + label + "，" + engine.key(date))
                            .accessibilityValue(distance(to:date))
                    }
                }
            } else if let label = input.label, let date = input.date {
                VStack(alignment:.leading,spacing:4) {
                    let day = engine.key(date) + " " + engine.format(date,"EEEE")
                    ViewThatFits(in:.horizontal) {
                        Text(label + "  ·  " + day).fixedSize()
                        Text(label + "\n" + day)
                    }.font(.system(size:12,weight:.medium)).monospacedDigit()
                    if input.daysRemaining == nil, label.hasSuffix("九") || label.hasSuffix("伏") {
                        let name = String(label.suffix(2))
                        Text("也可输入「\(name)第4天」或「\(name)最后一天」")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if let query = breakSuggestion(for:label,date:date) {
                        Button("查看\(label)假期") { text = query; showsError = false; inputFocused = true }
                            .buttonStyle(.borderless).font(.caption)
                    }
                    if comparisonStart != nil, let days = input.daysRemaining {
                        Text("距今天还有 \(days) 天").font(.caption).foregroundStyle(.secondary)
                    }
                }.fixedSize(horizontal:false,vertical:true)
            } else if let date = input.date, text != engine.key(initialDate) {
                Text((comparisonStart != nil ? "终点 " : purpose.action + " ") + engine.dayTitle(date)).font(.caption).foregroundStyle(.secondary)
            } else if purpose == .noteMove, !showsError, text.utf8.count == 10, text.dropFirst(4).first == "-",
                      let year = Int(text.prefix(4)), !CalendarEngine.supportedYears.contains(year) {
                Text("查找支持 1901—2100 年，其他年份可用「移到」选择。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            } else if text.isEmpty && lunar?.valid == false {
                Text("请输入公历日期，或回到农历继续填写年份。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            } else if isWeekQuery {
                if !showsError {
                    Text("每周从周一开始。可输入本周五、上周日或下下周一。下一个周五从明天起查找。")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }
            } else {
                Text("可输入 3/15、+7、下周一、下个工作日\n也可查春节假期、下次补班、立春、中伏、三九")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
            if showsError {
                Text(inputError)
                    .font(.caption).foregroundStyle(.red).fixedSize(horizontal:false,vertical:true)
            }
            if input.alternatives == nil {
                DatePicker(input.date == nil ? "另选日期" : "选择日期",selection:Binding(
                    get:{ input.date ?? initialDate },
                    set:{ text = engine.key($0); showsError = false }
                ),in:engine.supportedDates,displayedComponents:.date)
            }
        }.task {
            await Task.yield()
            if !Task.isCancelled { inputFocused = true }
        }
    }
    private func breakSuggestion(for label: String,date: Date) -> String? {
        guard (2...3).contains(label.count) else { return nil }
        let year = engine.calendar.component(.year,from:date)
        guard state.holidays.coveredYears.contains(year) else { return nil }
        let query = "\(year)年\(label)假期"
        guard case .match = state.holidays.holidayJump(from:query,reference:date,now:today,engine:engine) else { return nil }
        return query
    }

    private func periodPreview(_ span: DateSpan,selected: Date?) -> some View {
        let days = engine.days(from:span.start,to:span.end) + 1
        let year = engine.calendar.component(.year,from:span.start)
        let crossesYear = engine.calendar.component(.year,from:span.end) != year
        let title = String(year) + (crossesYear ? " 年冬至起 · " : " 年") + span.name
        return VStack(alignment:.leading,spacing:6) {
            HStack {
                Text(title).fontWeight(.medium)
                Spacer(minLength:4)
                Group {
                    if let day = span.selectedDay, days > 1 { Text("第 \(day) / \(days) 天") }
                    else { Text("共 \(days) 天") }
                }.foregroundStyle(.secondary).monospacedDigit().fixedSize()
            }
            if days == 1 {
                Text(engine.key(span.start) + " " + engine.format(span.start,"EEEE")).monospacedDigit()
            } else {
                HStack(spacing:8) {
                    periodEndpoint("首日",name:span.name,date:span.start,selected:selected)
                    periodEndpoint("末日",name:span.name,date:span.end,selected:selected,nextYear:crossesYear)
                }
            }
            if let hint = span.hint { Text(hint).font(.caption).foregroundStyle(.secondary) }
        }.font(.system(size:12)).fixedSize(horizontal:false,vertical:true)
    }

    private func periodEndpoint(_ title: String,name: String,date: Date,selected: Date?,nextYear: Bool = false) -> some View {
        let day = HolidayDayLabel(date,engine:engine)
        let enabled = engine.supportedDates.contains(date)
        let action = purpose.action + (purpose == .jump ? "" : "，") + name + title + "，" + day.full
        let description = enabled ? distance(to:date) : "超出日历支持范围"
        return Button { onJump(date) } label: {
            HStack(spacing:6) {
                Text(title).font(.caption)
                OverviewDateLabel(key:(nextYear ? "次年" : "") + day.short,weekday:day.weekday,detail:.secondary)
            }.frame(maxWidth:.infinity,minHeight:27)
                .background((date == selected ? state.accent : Color.primary).opacity(date == selected ? 0.14 : 0.05),
                            in:RoundedRectangle(cornerRadius:6))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!enabled).accessibilityLabel(action).accessibilityValue(description)
            .help(action + " · " + description)
    }

    private var isWeekQuery: Bool {
        (text.contains("周") || text.contains("星期")) && !text.contains("年") && !text.contains("-")
    }
    private var inputError: String {
        if isWeekQuery { return "请核对星期与日期范围，例如本周五、下周日或下一个周五。" }
        if text.contains("星期") { return "请输入 1901—2100 年内的有效日期，并核对星期。" }
        if text.contains(":") { return "请输入 1901—2100 年内的有效日期，并核对 24 小时时间。" }
        return "请输入 1901—2100 年内的有效日期，例如 2028-02-29。"
    }
    private func switchCalendar(_ useLunar: Bool) {
        guard useLunar != isLunar else { return }
        // Preserve the user's spelling and any unfinished input while the two drafts agree.
        let civilDate = civilInput.date
        let lunarDate = lunar?.date(engine:engine)
        if useLunar {
            if lunar == nil || civilDate != lunarDate {
                guard var choice = LunarJumpSelection(date:civilDate ?? initialDate,engine:engine) else { return }
                // Seed the month menus without proposing the old date as a valid conversion.
                if civilDate == nil { choice.editYear("",engine:engine) }
                lunar = choice
            }
        } else if civilDate != lunarDate {
            text = lunarDate.map(engine.key) ?? ""
            showsError = false
        }
        isLunar = useLunar
    }
    private func submit() {
        if isLunar {
            if let date = lunar?.date(engine:engine) { onJump(date) }
            return
        }
        guard !text.isEmpty else { inputFocused = true; return }
        let input = civilInput
        guard !input.blocksSubmission else { return }
        guard let date = input.date else {
            showsError = true
            inputFocused = true
            return
        }
        onJump(date)
    }
}
