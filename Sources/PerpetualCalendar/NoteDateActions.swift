import SwiftUI
import CalendarCore

enum NoteMoveDestination { case today, tomorrow, nextDay, nextWorkday, custom }
enum NoteNotice {
    case deleted(NoteDeletion)
    case moved(Date,Int)
    case checkingWorkdays
    case postponed(String)
}

struct NoteMoveDatePicker: View {
    let count: Int
    let cancel: () -> Void
    let apply: (Date) -> Void
    @EnvironmentObject private var state: AppState
    @State private var chosenDate: Date
    @State private var searching = false

    init(count: Int,initialDate: Date,cancel: @escaping () -> Void,apply: @escaping (Date) -> Void) {
        self.count = count
        self.cancel = cancel
        self.apply = apply
        _chosenDate = State(initialValue:initialDate)
    }

    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            Text(count == 1 ? "移动小记" : "移动 \(count) 条小记").font(.headline)
            HStack(spacing:10) {
                DatePicker("移到",selection:$chosenDate,displayedComponents:.date)
                    .disabled(searching)
                Button { searching = true } label: {
                    Label("查找日期",systemImage:"magnifyingglass").fixedSize()
                }.buttonStyle(.borderless)
                    .help("可输入相对日期、节日、节气或时令，也可按农历查找")
                    .accessibilityLabel("查找日期")
                    .popover(isPresented:$searching) {
                        CalendarJumpPicker(initialDate:chosenDate,state:state,purpose:.noteMove) { date in
                            chosenDate = date
                            searching = false
                        }.onExitCommand { searching = false }
                    }
            }
            Text("正文、标签、完成状态和预计完成时刻都会保留。")
                .font(.system(size:11)).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            HStack {
                Spacer()
                Button("取消",action:cancel).keyboardShortcut(.cancelAction)
                Button("移动") { apply(chosenDate) }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }.disabled(searching)
        }.padding(24).frame(width:310)
            .environment(\.calendar,state.engine.calendar)
            .environment(\.timeZone,state.engine.calendar.timeZone)
            .preferredColorScheme(state.colorScheme)
    }
}
