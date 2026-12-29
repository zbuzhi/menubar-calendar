import AppKit
import SwiftUI
import UniformTypeIdentifiers
import CalendarCore

private enum RecoveryError: LocalizedError {
    case readOnly, unsaved, changed

    var errorDescription: String? {
        switch self {
        case .readOnly: return "小记数据已受保护，请先导出原始备份。"
        case .unsaved: return "小记保存失败，请检查后重试。"
        case .changed: return "预览后小记已发生变化，请重新选择备份并核对。"
        }
    }
}

extension AppState {
    func noteRecoveryBaseline() throws -> NoteDocument {
        guard !notesReadOnly else { throw RecoveryError.readOnly }
        guard let draft = activeNoteDraft else { return noteDocument }
        guard draft.save(), draft.document.cleaned() == noteDocument else { throw RecoveryError.unsaved }
        // Preserve an empty editor that has not yet become a stored entry.
        return draft.document
    }

    @discardableResult
    func applyNoteRecovery(_ plan: NoteRecovery, backupDirectory: URL? = nil) throws -> URL? {
        guard !notesReadOnly else { throw RecoveryError.readOnly }
        let draft = activeNoteDraft
        draft?.commitEditorText()
        guard (draft?.document ?? noteDocument) == plan.local,
              noteDocument == (draft == nil ? plan.local : plan.local.cleaned()) else { throw RecoveryError.changed }
        guard plan.hasChanges else { return nil }

        let manager = FileManager.default
        let directory = try backupDirectory ?? manager.url(for:.applicationSupportDirectory,in:.userDomainMask,
                                                            appropriateFor:nil,create:true)
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "com.perpetualcalendar.mac")
            .appendingPathComponent("NoteBackups",isDirectory:true)
        try manager.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let name = AppBrand.noteExportName + "-恢复前-" + engine.format(Date(),"yyyyMMdd-HHmmss") + "-" + UUID().uuidString
        let snapshot = directory.appendingPathComponent(name).appendingPathExtension("json")
        try noteDocument.encoded().write(to:snapshot,options:.atomic)

        let updated = draft == nil ? plan.merged : plan.merged.cleaned()
        guard saveNotes(updated) else { throw RecoveryError.unsaved }
        if let draft {
            // Old undo records replace the entire document and would remove the restored notes.
            draft.undo.removeAllActions()
            draft.begin(self)
            draft.document = plan.merged
        }
        return snapshot
    }
}

struct NoteRecoveryButton: View {
    @EnvironmentObject private var state: AppState
    @State private var selectedFile: URL?

    var body: some View {
        Button(selectedFile == nil ? "恢复备份…" : "正在检查…") {
            let panel = NSOpenPanel()
            panel.title = "选择小记 JSON 备份"
            panel.prompt = "预览"
            panel.allowedContentTypes = [.json]
            panel.allowsMultipleSelection = false
            if AppFileDialog.run(panel) == .OK { selectedFile = panel.url }
        }
        .disabled(selectedFile != nil || state.notesReadOnly)
        .help(state.notesReadOnly ? "小记数据已受保护，请先导出原始备份" : "从 JSON 备份补回缺失的小记和标签")
        .task(id:selectedFile) {
            guard let file = selectedFile else { return }
            defer { selectedFile = nil }
            await recover(from:file)
        }
    }

    @MainActor private func recover(from file: URL) async {
        do {
            let local = try state.noteRecoveryBaseline()
            let plan = try await Task.detached(priority:.userInitiated) {
                try NoteRecovery(backup:Data(contentsOf:file),local:local)
            }.value
            guard !Task.isCancelled else { return }
            let summary = "补回 \(plan.addedEntries) 条小记，新增 \(plan.addedTags) 个标签。已有 \(plan.existingEntries) 条，其中 \(plan.conflictingEntries) 条内容有差异，保留本机版本。"
                + (plan.ignoredDrafts == 0 ? "" : "已跳过 \(plan.ignoredDrafts) 条空白草稿。")
            guard plan.hasChanges else {
                alert("没有需要恢复的内容",summary)
                return
            }
            let detail = file.lastPathComponent + "\n\n" + summary + "\n\n恢复前会在本机保存一份完整备份。恢复后将清空当前小记的撤销记录。"
            guard alert("从备份恢复小记？",detail,primary:"恢复",secondary:"取消") == .alertFirstButtonReturn,
                  let snapshot = try state.applyNoteRecovery(plan) else { return }
            if alert("小记已恢复","恢复前的备份已保存到本机的 NoteBackups 文件夹。",primary:"完成",
                     secondary:"在访达中显示备份") == .alertSecondButtonReturn {
                NSWorkspace.shared.activateFileViewerSelecting([snapshot])
            }
        } catch {
            guard !Task.isCancelled else { return }
            let detail = error is DecodingError || (error as NSError).code == CocoaError.coderReadCorrupt.rawValue
                ? "请选择完整、版本受支持的小记 JSON 文件。" : error.localizedDescription
            alert("无法恢复小记",detail)
        }
    }

    @MainActor @discardableResult
    private func alert(_ title: String,_ detail: String,primary: String = "好",secondary: String? = nil) -> NSApplication.ModalResponse {
        let dialog = NSAlert()
        dialog.messageText = title
        dialog.informativeText = detail
        dialog.addButton(withTitle:primary)
        if let secondary {
            let button = dialog.addButton(withTitle:secondary)
            if secondary == "取消" { button.keyEquivalent = "\u{1b}" }
        }
        dialog.window.level = NSWindow.Level(rawValue:NSWindow.Level.statusBar.rawValue + 2)
        return dialog.runModal()
    }
}
