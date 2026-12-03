import AppKit
import CalendarCore
import SwiftUI

@MainActor func checkNoteCopies() throws {
    let suite = "org.calendar.note-copy." + UUID().uuidString
    let defaults = UserDefaults(suiteName:suite)!
    let board = NSPasteboard.withUniqueName()
    defer { defaults.removePersistentDomain(forName:suite); board.releaseGlobally() }
    let state = AppState(defaults:defaults,pasteboard:board)
    let date = state.engine.date(2028,2,29)
    let day = state.engine.key(date)
    let source = "# 原始标题\n\n" + String(repeating:"**重点** 👩🏽‍💻 继续写\n",count:15) + "末行  "
    var document = NoteDocument()
    let work = document.tags[0], life = document.tags[1]
    let entry = NoteEntry(date:day,text:source,tagIDs:[work.id,life.id],dueMinutes:600)
    document.entries = [entry]
    precondition(state.saveNotes(document))
    let panel = CalendarPanel(contentRect:NSRect(x:80,y:90,width:470,height:570),
                              styleMask:[.titled,.nonactivatingPanel],backing:.buffered,defer:false)
    panel.isReleasedWhenClosed = false
    panel.hidesOnDeactivate = false
    defer { panel.orderOut(nil); panel.contentView = nil }
    let host = NoteHostingView(rootView:NoteEditor(date:date,fitsWindow:true).environmentObject(state))
    host.sizingOptions = []
    panel.contentView = host
    NSApp.activate(ignoringOtherApps:true)
    panel.makeKeyAndOrderFront(nil)

    func settings(in view: NSView) -> NoteRowSettings.Area? {
        (view as? NoteRowSettings.Area) ?? view.subviews.lazy.compactMap(settings).first
    }
    func choose(_ title: String) {
        var menu: NSMenu?
        precondition(waitForInterface {
            menu = settings(in:host)?.makeMenu()
            return menu?.item(withTitle:title) != nil
        },"The note menu must include " + title)
        menu!.performActionForItem(at:menu!.indexOfItem(withTitle:title))
    }
    choose("折叠正文")
    precondition(waitForInterface { settings(in:host)?.configuration?.collapsed == true })
    choose("复制正文")
    precondition(board.string(forType:.string) == source,"Copying a folded note must keep all markup and whitespace")
    choose("编辑正文")
    precondition(waitForInterface { panel.firstResponder is GrowingNoteTextView && state.activeNoteDraft?.editorWindow === panel })
    let editor = panel.firstResponder as! GrowingNoteTextView
    editor.setMarkedText("已确认",selectedRange:NSRange(location:3,length:0),
                         replacementRange:NSRange(location:editor.string.utf16.count,length:0))
    precondition(editor.hasMarkedText())
    choose("复制正文")
    precondition(!editor.hasMarkedText() && board.string(forType:.string) == source + "已确认",
                 "Copying the edited row must include the current input-method composition")
    print("PASS: folded note copying preserves the entire raw Markdown; copying during composition includes committed Chinese text")

    let earlier = NoteEntry(date:day,text:"早班",tagIDs:[work.id],isCompleted:true,dueMinutes:360)
    document.entries += [earlier,NoteEntry(date:day,text:"其他标签",tagIDs:[life.id]),
                         NoteEntry(date:"2028-03-01",text:"第二天",tagIDs:[work.id])]
    var savedMarkdown: String?
    let options = NoteExportOptions(document:document,date:date,allDates:false,tagID:work.id,format:.markdown) { output,format,title in
        precondition(format == .markdown)
        savedMarkdown = NoteExport.markdown(output,title:title)
    }
    panel.contentView = NSHostingView(rootView:options.environmentObject(state).environment(\.accessibilityEnabled,true))
    precondition(InteractionChecks.press(InteractionChecks.button("复制 Markdown")))
    let result = board.string(forType:.string)
    var expected = document
    expected.entries = [earlier,entry]
    precondition(result == NoteExport.markdown(expected,title:day + " 至 " + day + " 小记"))
    precondition(InteractionChecks.press(InteractionChecks.button("选择保存位置")))
    precondition(waitForInterface { savedMarkdown != nil })
    precondition(savedMarkdown == result,"The copied Markdown must exactly match the selected file export")
    InteractionChecks.capture("note-export-copy-markdown",in:panel)
    precondition(InteractionChecks.press(InteractionChecks.button("清空")))
    precondition(waitForInterface {
        guard let button = InteractionChecks.lookup("复制 Markdown") else { return false }
        return (button as AnyObject).isAccessibilityEnabled?() == false
    },"Markdown copy must be disabled when filtering leaves zero notes")
    precondition(board.string(forType:.string) == result)
    print("PASS: Markdown clipboard and file export match across date/tag filters, ordering and metadata; zero results disable copying")
}
