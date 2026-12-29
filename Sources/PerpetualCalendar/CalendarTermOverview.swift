import SwiftUI
import CalendarCore

struct CalendarTermOverview: View {
    @EnvironmentObject private var state: AppState
    @LocalState private var browsedYear: Int?
    let reference: Date
    let jump: (Date) -> Void

    private struct Entry {
        let term: SolarTerm
        let day: String
        let time: String
        var label: String { "\(term.name)，\(day)，北京时间约\(time)" }
        var copyText: String { "\(term.name) · \(day) 约\(time)（北京时间）" }

        init(_ term: SolarTerm, engine: CalendarEngine) {
            self.term = term
            day = engine.key(term.date)
            time = term.localTime(engine:engine)
        }
    }

    var body: some View {
        let engine = state.engine
        let year = browsedYear ?? engine.calendar.component(.year,from:reference)
        let current = SolarTerms.surrounding(reference,engine:engine).current
        let currentYear = engine.calendar.component(.year,from:current.date)
        let events = SolarTerms.events(year:year,engine:engine)
        let entries = events.map { Entry($0,engine:engine) }
        let title = String(year) + " 年二十四节气"
        VStack(spacing:10) {
            HStack {
                yearButton(year,-1)
                Text(title).font(.headline)
                yearButton(year,1)
                Spacer()
                Button {
                    state.copyText(([title + " · 北京时间（估算）"] + entries.map(\.copyText)).joined(separator:"\n"))
                } label: { Image(systemName:"doc.on.doc") }
                    .accessibilityLabel("复制全年节气").help("复制全年节气")
                ScheduleExportButton(schedule:.terms(year:year,events:events))
            }.buttonStyle(.borderless)
            HStack {
                Text("北京时间 · 交节时刻为估算").foregroundStyle(.secondary)
                Spacer()
                let label = "所选日 · \(currentYear == year ? "" : String(currentYear) + " 年")\(current.name)"
                if currentYear != year && CalendarEngine.supportedYears.contains(currentYear) {
                    Button(label) { browsedYear = currentYear }.buttonStyle(.borderless)
                        .help("定位到所选日期所在节气")
                } else {
                    Text(label).foregroundStyle(.secondary)
                }
            }.font(.caption)

            let limit = max(94,state.availableHeight - 178)
            VStack(spacing:2) {
                ForEach(0..<12,id:\.self) { month in
                    HStack(spacing:6) {
                        cell(entries[month * 2],current:current)
                        Divider().frame(height:16)
                        cell(entries[month * 2 + 1],current:current)
                    }.id(month)
                }
            }.overviewRows(height:358,limit:limit,selected:currentYear == year ? current.index / 2 : nil)
                .id(year)
        }.padding(16).frame(width:368)
    }

    private func yearButton(_ year: Int,_ delta: Int) -> some View {
        Button { browsedYear = year + delta } label: {
            Image(systemName:delta < 0 ? "chevron.left" : "chevron.right")
        }.disabled(!CalendarEngine.supportedYears.contains(year + delta))
            .accessibilityLabel(delta < 0 ? "上一年节气" : "下一年节气")
    }

    private func cell(_ entry: Entry,current: SolarTerm) -> some View {
        let selected = entry.term == current
        return HStack(spacing:3) {
            // Navigate to the same day as a grid click, independent of the time of the term.
            Button { jump(state.engine.calendar.startOfDay(for:entry.term.date)) } label: {
                HStack(spacing:5) {
                    Text(entry.term.name).fontWeight(.semibold)
                    Spacer(minLength:0)
                    Text(entry.day.suffix(5)).monospacedDigit()
                    Text(entry.time).monospacedDigit().foregroundStyle(selected ? Color.white : Color.secondary)
                }.frame(height:28).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("查看" + entry.label)
                .accessibilityValue(selected ? "所选日期所在节气" : "")
                .accessibilityAddTraits(selected ? .isSelected : [])
                .help("跳转到" + entry.day)
            Button { state.copyText(entry.copyText) } label: {
                Image(systemName:"doc.on.doc").foregroundStyle(selected ? Color.white : Color.secondary)
                    .frame(width:22,height:28).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("复制" + entry.label).help("复制" + entry.term.name + "及交节时刻")
        }.font(.system(size:12)).lineLimit(1).foregroundStyle(selected ? Color.white : Color.primary)
            .padding(.horizontal,6)
            .background(selected ? state.selectionColor : .clear,in:RoundedRectangle(cornerRadius:7))
    }
}
