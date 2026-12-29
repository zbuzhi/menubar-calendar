import SwiftUI
import CalendarCore

struct CalendarMoonOverview: View {
    static let width: CGFloat = 308
    @EnvironmentObject private var state: AppState
    @Environment(\.colorScheme) private var scheme
    let reference: Date
    let moon: MoonDay
    let jump: (Date) -> Void

    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text("月相小窗").font(.headline)
                Spacer()
                Text(state.engine.dayTitle(reference)).font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing:14) {
                MoonDisc(fraction:moon.noon.fraction).frame(width:58,height:58).accessibilityHidden(true)
                VStack(alignment:.leading,spacing:4) {
                    Text(moon.name).font(.system(size:17,weight:.semibold))
                    Text("正午月龄 \(moon.noon.age,specifier:"%.1f") 天 · 亮面 \(moon.noon.illumination*100,specifier:"%.0f")%")
                        .font(.system(size:12)).monospacedDigit()
                        .help("按所选日期北京时间 12:00 估算，月龄从上一次新月算起。")
                }
            }
            Divider()
            HStack {
                Text("从所选日起")
                Spacer()
                Text("北京时间 · 估算")
            }.font(.caption).foregroundStyle(.secondary)
            VStack(spacing:2) {
                ForEach(moon.events) { event in eventRow(event) }
            }
        }.padding(16).frame(width:Self.width)
    }

    private func eventRow(_ event: MoonEvent) -> some View {
        let engine = state.engine
        let target = engine.calendar.startOfDay(for:event.date)
        let enabled = engine.supportedDates.contains(target)
        let selected = engine.calendar.isDate(target,inSameDayAs:reference)
        let day = HolidayDayLabel(target,engine:engine)
        let time = event.localTime(engine:engine)
        let label = "查看" + event.name + "，" + day.full + "，约 " + time
        let detail = selected ? "所选日" : "距所选日 \(engine.days(from:reference,to:target)) 天"
        let hint = enabled ? detail + "，点击跳转" : "超出日历支持范围"
        return Button { jump(target) } label: {
            HStack(spacing:6) {
                MoonDisc(fraction:event.fraction).frame(width:16,height:16)
                Text(event.name).fontWeight(selected ? .semibold : .regular).frame(width:39,alignment:.leading)
                OverviewDateLabel(key:engine.key(target),weekday:day.weekday,detail:.secondary)
                Spacer(minLength:0)
                Text(time).monospacedDigit()
                Image(systemName:selected ? "checkmark" : "chevron.right")
                    .font(.system(size:9,weight:.semibold)).frame(width:10)
                    .foregroundStyle(selected ? state.calendarInk(scheme:scheme) : Color.secondary)
            }.font(.system(size:12)).padding(.horizontal,7).frame(minHeight:29)
                .background(selected ? state.accent.opacity(0.13) : .clear,in:RoundedRectangle(cornerRadius:6))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!enabled)
            .accessibilityLabel(label).accessibilityValue(enabled ? detail : hint)
            .accessibilityHint(hint).help(label + "\n" + hint)
    }
}
