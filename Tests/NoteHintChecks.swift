import AppKit
import SwiftUI

@MainActor func checkNoteCommandHints() {
    let suite = "org.calendar.note-hints." + UUID().uuidString
    let defaults = UserDefaults(suiteName:suite)!
    defer { defaults.removePersistentDomain(forName:suite) }
    let state = AppState(defaults:defaults)
    let note = CalendarPanel(contentRect:NSRect(x:70,y:80,width:440,height:420),
                             styleMask:[.titled,.nonactivatingPanel],backing:.buffered,defer:false)
    let calendar = CalendarPanel(contentRect:NSRect(x:530,y:80,width:420,height:420),
                                 styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
    defer { calendar.orderOut(nil); note.orderOut(nil); note.contentView = nil }
    let host = NoteHostingView(rootView:NoteEditor(date:Date(),fitsWindow:true)
        .environmentObject(state).environment(\.accessibilityEnabled,true))
    host.sizingOptions = []
    note.hidesOnDeactivate = false
    note.contentView = host
    func focusNote() {
        NSApp.activate(ignoringOtherApps:true)
        note.makeKeyAndOrderFront(nil)
        InteractionChecks.precondition(waitForInterface {
            note.isKeyWindow && NSApp.keyWindow === note && state.activeNoteDraft?.editorWindow === note
        },"The note must own keyboard focus before testing Command")
    }

    func sendFlags(_ flags: NSEvent.ModifierFlags, to window: NSWindow, keyCode: UInt16 = 55) {
        let event = NSEvent.keyEvent(with:.flagsChanged,location:.zero,modifierFlags:flags,
            timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,
            characters:"",charactersIgnoringModifiers:"",isARepeat:false,keyCode:keyCode)!
        NSApp.sendEvent(event)
    }
    func hintVisible() -> Bool {
        InteractionChecks.elements().contains {
            let value = InteractionChecks.attribute("accessibilityValue",of:$0.element) as? String
            return $0.label.contains("⌘1–6") || value?.contains("⌘1–6") == true
        }
    }
    focusNote()
    sendFlags(.command,to:note)
    sendFlags([],to:note)
    InteractionChecks.precondition(!waitForInterface(timeout:0.5,hintVisible),"A short Command tap must not show help")

    focusNote()
    sendFlags(.command,to:note)
    var shiftDown = false
    InteractionChecks.precondition(waitForInterface {
        InteractionChecks.precondition(note.isKeyWindow && state.activeNoteDraft?.editorWindow === note,
            "Note lost focus during Shift changes, visible=\(note.isVisible), key=\(String(describing:NSApp.keyWindow))")
        shiftDown.toggle()
        sendFlags(shiftDown ? [.command,.shift] : .command,to:note,keyCode:56)
        return hintVisible()
    },"Changing Shift while holding Command must not restart the delay")
    InteractionChecks.capture("note-command-hints",in:note)
    sendFlags([],to:note)
    InteractionChecks.precondition(waitForInterface { !hintVisible() },"Releasing Command must hide help")

    focusNote()
    sendFlags(.command,to:note)
    InteractionChecks.precondition(waitForInterface { hintVisible() })
    calendar.makeKeyAndOrderFront(nil)
    InteractionChecks.precondition(waitForInterface { calendar.isKeyWindow && !hintVisible() },"Switching away must hide note shortcuts")
    sendFlags(.command,to:calendar)
    InteractionChecks.precondition(!waitForInterface(timeout:0.5,hintVisible),"Holding Command in the calendar must not show help in the background note")
    sendFlags([],to:calendar)
    print("PASS: Command hints ignore short taps and background windows, survive Shift changes, and dismiss on release or focus loss")
}
