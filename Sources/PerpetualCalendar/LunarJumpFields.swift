import SwiftUI
import CalendarCore

/// Keep the last valid month available while a four-digit year is being edited.
struct LunarJumpSelection {
    private(set) var yearText: String
    private(set) var months: [LunarMonth]
    private(set) var month: LunarMonth
    var day: Int

    init?(date: Date,engine: CalendarEngine) {
        let current = engine.lunar(date)
        let choices = engine.lunarMonths(in:current.year)
        guard let active = choices.first(where:{
            $0.month == current.month && $0.isLeapMonth == current.isLeapMonth
        }) else { return nil }
        yearText = String(current.year)
        months = choices
        month = active
        day = current.day
    }

    var valid: Bool { yearText == String(month.year) }

    mutating func editYear(_ value: String,engine: CalendarEngine) {
        yearText = value.trimmingCharacters(in:.whitespacesAndNewlines)
        guard yearText.count == 4, let year = Int(yearText), String(year) == yearText,
              CalendarEngine.supportedLunarYears.contains(year), year != month.year else { return }
        let choices = engine.lunarMonths(in:year)
        let match = choices.first { $0.month == month.month && $0.isLeapMonth == month.isLeapMonth }
            ?? choices.first { $0.month == month.month }
            ?? choices.first
        guard let match else { return }
        months = choices
        selectMonth(match)
    }

    mutating func selectMonth(_ value: LunarMonth) {
        month = value
        day = min(max(day,month.days.lowerBound),month.days.upperBound)
    }

    func date(engine: CalendarEngine) -> Date? {
        valid ? month.date(day:day,engine:engine) : nil
    }
}

struct LunarJumpFields: View {
    @Binding var selection: LunarJumpSelection
    let engine: CalendarEngine
    let submit: () -> Void
    @FocusState private var yearFocused: Bool

    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(spacing:6) {
                Text("农历年")
                Spacer()
                yearButton(-1)
                TextField("输入农历年",text:Binding(get:{ selection.yearText },set:{ selection.editYear($0,engine:engine) }),
                          prompt:Text("输入农历年"))
                    .textFieldStyle(.roundedBorder).multilineTextAlignment(.center).frame(width:112)
                    .accessibilityLabel("输入农历年").focused($yearFocused)
                    .onSubmit {
                        if selection.valid { submit() } else { yearFocused = true }
                    }
                yearButton(1)
            }
            HStack(spacing:8) {
                Text("月日")
                Spacer()
                Picker("农历月",selection:Binding(get:{ selection.month },set:{ selection.selectMonth($0) })) {
                    ForEach(selection.months,id:\.self) { month in
                        Text(month.name).tag(month)
                    }
                }
                Picker("农历日",selection:$selection.day) {
                    ForEach(Array(selection.month.days),id:\.self) { day in
                        Text(LunarDate.dayName(day)).tag(day)
                    }
                }
            }.labelsHidden().pickerStyle(.menu).disabled(!selection.valid)
            if let date = selection.date(engine:engine) {
                let lunar = engine.lunar(date)
                Text("\(lunar.yearName)年 · \(lunar.animal)年 · \(lunar.monthName)\(lunar.dayName)")
                    .font(.caption).foregroundStyle(.secondary)
                Text(engine.format(date,"yyyy-MM-dd EEEE")).font(.system(size:14,weight:.semibold))
                if selection.month.year == 1900 || selection.month.year == 2100 {
                    Text("仅列出公历 1901—2100 年内的日期").font(.caption).foregroundStyle(.secondary)
                }
            } else if selection.yearText.isEmpty {
                Text("请输入农历年份，或回到公历继续填写日期。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            } else {
                Text("请输入 1900—2100 年内的农历年份").font(.caption).foregroundStyle(.red)
                    .fixedSize(horizontal:false,vertical:true)
            }
        }.task {
            // Let AppKit finish removing the Gregorian field editor first.
            await Task.yield()
            if !Task.isCancelled { yearFocused = true }
        }
    }

    private func yearButton(_ step: Int) -> some View {
        let year = selection.month.year + step
        return Button { selection.editYear(String(year),engine:engine) } label: {
            Image(systemName:step < 0 ? "chevron.left" : "chevron.right").frame(width:18,height:20)
        }.buttonStyle(.borderless).disabled(!CalendarEngine.supportedLunarYears.contains(year))
            .accessibilityLabel(step < 0 ? "上一个农历年" : "下一个农历年")
    }
}
