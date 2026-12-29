import SwiftUI
import UniformTypeIdentifiers
import CalendarCore

struct ScheduleExportButton: View {
    let schedule: AnnualSchedule
    @EnvironmentObject private var state: AppState

    var body: some View {
        Button { state.saveCalendar(schedule) } label: {
            Image(systemName:"square.and.arrow.down")
                .frame(width:20,height:20).contentShape(Rectangle())
        }
        .accessibilityLabel("导出" + schedule.title + "日历文件")
        .help("保存" + schedule.title + "为日历文件（.ics）")
        .disabled(schedule.count == 0)
    }
}

extension AppState {
    func saveCalendar(_ schedule: AnnualSchedule) {
        guard !AppFileDialog.isPresenting, let bytes = schedule.iCalendar(engine:engine) else { return }
        let panel = NSSavePanel()
        if let type = UTType(filenameExtension:"ics") { panel.allowedContentTypes = [type] }
        panel.nameFieldStringValue = schedule.title + ".ics"
        panel.isExtensionHidden = false
        panel.canCreateDirectories = true
        panel.message = "保存 \(schedule.count) 个全天日程。可在「日历」中导入这个文件。"
        guard let destination = calendarExportDestination(panel) else { return }
        do {
            try bytes.write(to:destination,options:.atomic)
            calendarDetail = nil
            message("已导出 \(schedule.count) 个日程")
        } catch {
            message("日历文件未保存，\(error.localizedDescription)")
        }
    }
}
