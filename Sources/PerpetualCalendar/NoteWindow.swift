import AppKit
import SwiftUI

@MainActor final class NoteHostingView<Content: View>: NSHostingView<Content> {
    override var preservesContentDuringLiveResize: Bool { false }
}

@MainActor final class NoteWindowController: NSObject, NSWindowDelegate {
    let panel: CalendarPanel
    private let state: AppState
    private var applyingSize = false
    private var automaticOrigin: NSPoint?
    var holdsPositionForCalendar = false
    private weak var calendarWindow: NSWindow?
    private(set) var anchorPanel: NSPanel?
    private var calendarObserver: NSObjectProtocol?
    init(state: AppState) {
        self.state = state
        panel = CalendarPanel(contentRect:NSRect(origin:.zero,size:state.noteEditorSize),
                              styleMask:[.titled,.resizable,.fullSizeContentView,.nonactivatingPanel],backing:.buffered,defer:false)
        super.init()
        panel.title = "小记"; panel.titleVisibility = .hidden; panel.titlebarAppearsTransparent = true
        panel.isReleasedWhenClosed = false; panel.hidesOnDeactivate = false; panel.level = .statusBar
        panel.contentMinSize = NSSize(width:380,height:300)
        panel.collectionBehavior = [.moveToActiveSpace,.fullScreenAuxiliary]
        for button: NSWindow.ButtonType in [.closeButton,.miniaturizeButton,.zoomButton] { panel.standardWindowButton(button)?.isHidden = true }
        panel.delegate = self
        updatePin()
    }
    func show(date: Date,near calendar: NSWindow) {
        calendarWindow = calendar
        if calendarObserver == nil {
            calendarObserver = NotificationCenter.default.addObserver(forName:NSWindow.didMoveNotification,object:calendar,queue:.main) { [weak self,weak calendar] _ in
                MainActor.assumeIsolated { if let calendar { self?.calendarFrameChanged(calendar) } }
            }
        }
        if panel.contentView == nil || !state.isShowingNote(on:date) {
            saveEditor()
            panel.makeFirstResponder(nil)
            state.updateDisplayedNoteDay(nil)
            let host = NoteHostingView(rootView:NoteEditor(date:date,fitsWindow:true).ignoresSafeArea().environmentObject(state))
            host.sizingOptions = []; panel.contentView = host
        }
        updateAppearance()
        guard !panel.isVisible else { panel.makeKeyAndOrderFront(nil); updateAnchor(near:calendar); return }
        let screen = state.notePinned ? (state.noteWindowOrigin.flatMap { point in NSScreen.screens.first { $0.visibleFrame.contains(point) } } ?? calendar.screen ?? NSScreen.main) : (calendar.screen ?? NSScreen.main)
        let bounds = screen?.visibleFrame ?? NSRect(x:0,y:0,width:1000,height:800)
        applyingSize = true
        panel.setContentSize(fittingSize(state.noteEditorSize,in:bounds))
        var frame: NSRect
        if calendar.isVisible {
            frame = adjacentFrame(near:calendar,in:bounds)
        } else {
            // With the calendar closed, its top-right corner is the menu bar anchor.
            frame = panel.frame
            frame.origin = NSPoint(x:calendar.frame.maxX - frame.width,y:calendar.frame.maxY - frame.height)
            frame = clamped(frame,in:bounds)
        }
        if state.notePinned, let origin = state.noteWindowOrigin {
            frame.origin = origin
            frame = clamped(frame,in:bounds)
        }
        panel.setFrame(frame,display:true)
        automaticOrigin = state.notePinned ? nil : panel.frame.origin
        applyingSize = false
        panel.makeKeyAndOrderFront(nil); updateAnchor(near:calendar)
    }
    private func adjacentFrame(near calendar: NSWindow,in bounds: NSRect) -> NSRect {
        var frame = panel.frame
        let right = calendar.frame.maxX + 10
        let left = calendar.frame.minX - frame.width - 10
        let rightRoom = bounds.maxX - 12 - right
        let leftRoom = calendar.frame.minX - 10 - (bounds.minX + 12)
        frame.origin.x = rightRoom >= frame.width || rightRoom > leftRoom ? right : left
        frame.origin.y = calendar.frame.maxY - frame.height
        return clamped(frame,in:bounds)
    }
    func calendarFrameChanged(_ calendar: NSWindow) {
        if panel.isVisible, calendar.isVisible, !holdsPositionForCalendar, !state.notePinned, automaticOrigin != nil,
           let screen = calendar.screen {
            let origin = adjacentFrame(near:calendar,in:screen.visibleFrame).origin
            if panel.frame.origin != origin {
                applyingSize = true
                panel.setFrameOrigin(origin)
                automaticOrigin = panel.frame.origin
                applyingSize = false
            }
        }
        updateAnchor(near:calendar)
    }
    func updateAppearance() {
        let appearance = state.preferences.theme == "system" ? nil : NSAppearance(named:state.preferences.theme == "dark" ? .darkAqua : .aqua)
        guard panel.appearance?.name != appearance?.name else { return }
        panel.appearance = appearance
        if let calendarWindow { updateAnchor(near:calendarWindow) }
    }
    func updatePin() {
        panel.collectionBehavior = state.notePinned ? [.canJoinAllSpaces,.fullScreenAuxiliary] : [.moveToActiveSpace,.fullScreenAuxiliary]
        if state.notePinned, panel.isVisible {
            automaticOrigin = nil
            state.setNoteWindowOrigin(panel.frame.origin)
        }
    }
    private func saveEditor() {
        guard let draft = state.activeNoteDraft, draft.editorWindow === panel else { return }
        draft.save()
    }
    func windowDidResignKey(_ notification: Notification) { saveEditor() }
    func windowDidMove(_ notification: Notification) {
        if let calendarWindow { updateAnchor(near:calendarWindow) }
        guard !applyingSize, panel.isVisible else { return }
        if panel.frame.origin != automaticOrigin { automaticOrigin = nil }
        if state.notePinned { state.setNoteWindowOrigin(panel.frame.origin) }
    }
    func hide() {
        holdsPositionForCalendar = false
        saveEditor()
        panel.makeFirstResponder(nil)
        anchorPanel?.orderOut(nil)
        panel.orderOut(nil); panel.contentView = nil
        state.updateDisplayedNoteDay(nil)
        automaticOrigin = nil
    }
    func updateAnchor(near calendar: NSWindow) {
        guard panel.isVisible, calendar.isVisible else { anchorPanel?.orderOut(nil); return }
        let notes = panel.frame, calendarFrame = calendar.frame
        let rightGap = notes.minX - calendarFrame.maxX
        let leftGap = calendarFrame.minX - notes.maxX
        let sharedBottom = max(notes.minY,calendarFrame.minY)
        let sharedTop = min(notes.maxY,calendarFrame.maxY)
        let width: CGFloat = 11, height: CGFloat = 22
        guard (0...24).contains(rightGap) || (0...24).contains(leftGap),
              sharedTop - sharedBottom >= height else {
            anchorPanel?.orderOut(nil)
            return
        }
        let pointsLeft = rightGap >= 0
        let centerY = min(sharedTop - height / 2,max(sharedBottom + height / 2,calendarFrame.midY))
        let arrow = anchorPanel ?? NSPanel(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        if anchorPanel == nil {
            arrow.isOpaque = false; arrow.backgroundColor = .clear; arrow.hasShadow = false
            arrow.ignoresMouseEvents = true; arrow.isReleasedWhenClosed = false
            arrow.level = panel.level; panel.addChildWindow(arrow,ordered:.above); anchorPanel = arrow
        }
        arrow.appearance = panel.appearance
        let view = (arrow.contentView as? NoteAnchorShape) ?? NoteAnchorShape(frame:NSRect(x:0,y:0,width:width,height:height))
        view.pointsLeft = pointsLeft
        if arrow.contentView !== view { arrow.contentView = view }; view.needsDisplay = true
        arrow.setFrame(NSRect(x:pointsLeft ? panel.frame.minX - width + 1 : panel.frame.maxX - 1,y:centerY - height / 2,width:width,height:height),display:true)
        arrow.orderFrontRegardless()
    }
    deinit { if let calendarObserver { NotificationCenter.default.removeObserver(calendarObserver) } }
    func resetSize() {
        applyingSize = true; state.setNoteEditorSize(AppState.defaultNoteEditorSize)
        var frame = panel.frame
        let oldTop = frame.maxY
        let bounds = panel.screen?.visibleFrame
        let size = bounds.map { fittingSize(AppState.defaultNoteEditorSize,in:$0) } ?? AppState.defaultNoteEditorSize
        let content = NSRect(origin:.zero,size:size)
        frame.size = panel.frameRect(forContentRect:content).size; frame.origin.y = oldTop - frame.height
        if let bounds { frame = clamped(frame,in:bounds) }
        panel.setFrame(frame,display:true); applyingSize = false
        if let calendarWindow { updateAnchor(near:calendarWindow) }
        if state.notePinned { state.setNoteWindowOrigin(panel.frame.origin) }
    }
    func fitVisibleScreen() {
        guard panel.isVisible, let screen = panel.screen ?? NSScreen.main else { return }
        let bounds = screen.visibleFrame
        guard !bounds.contains(panel.frame) else { return }
        let size = fittingSize(panel.contentRect(forFrameRect:panel.frame).size,in:bounds)
        var frame = panel.frame
        frame.size = panel.frameRect(forContentRect:NSRect(origin:.zero,size:size)).size
        applyingSize = true
        panel.setFrame(clamped(frame,in:bounds),display:true)
        applyingSize = false
        if state.notePinned { state.setNoteWindowOrigin(panel.frame.origin) }
        if let calendarWindow { updateAnchor(near:calendarWindow) }
    }
    private func fittingSize(_ size: NSSize,in bounds: NSRect) -> NSSize {
        let available = panel.contentRect(forFrameRect:bounds.insetBy(dx:12,dy:12)).size
        return NSSize(width:max(panel.contentMinSize.width,min(size.width,available.width)),
                      height:max(panel.contentMinSize.height,min(size.height,available.height)))
    }
    private func clamped(_ frame: NSRect,in bounds: NSRect) -> NSRect {
        let inset = bounds.insetBy(dx:12,dy:12)
        let x = max(inset.minX,min(frame.minX,inset.maxX - frame.width))
        let y = max(inset.minY,min(frame.minY,inset.maxY - frame.height))
        return NSRect(origin:NSPoint(x:x,y:y),size:frame.size)
    }
    func windowDidResize(_ notification: Notification) {
        guard let host = panel.contentView else { return }
        host.needsLayout = true; host.layoutSubtreeIfNeeded(); host.displayIfNeeded()
        if let calendarWindow { updateAnchor(near:calendarWindow) }
        guard !applyingSize, !panel.inLiveResize else { return }
        state.setNoteEditorSize(host.bounds.size)
    }
    func windowDidEndLiveResize(_ notification: Notification) { if let size = panel.contentView?.bounds.size { state.setNoteEditorSize(size) } }
    func windowWillClose(_ notification: Notification) { state.noteEditorDate = nil }
}

@MainActor enum NoteSaveDialog {
    private(set) static var isPresenting = false
    /// Calendar panels use status-bar level. A normal-level modal save dialog would be hidden behind them.
    static func prepare(_ panel: NSSavePanel,near owner: NSWindow?) {
        panel.level = NSWindow.Level(rawValue:NSWindow.Level.statusBar.rawValue + 2)
        let visible = (owner?.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x:0,y:0,width:1000,height:800)
        panel.setContentSize(NSSize(width:min(640,visible.width - 24),height:min(430,visible.height - 24)))
        panel.setFrameOrigin(NSPoint(x:visible.midX - panel.frame.width / 2,y:visible.midY - panel.frame.height / 2))
    }
    static func run(_ panel: NSSavePanel,near requestedOwner: NSWindow? = nil) -> NSApplication.ModalResponse {
        isPresenting = true
        defer { isPresenting = false }
        let owner = requestedOwner ?? NSApp.keyWindow
        owner?.makeFirstResponder(nil)
        prepare(panel,near:owner)
        NSApp.activate(ignoringOtherApps:true)
        panel.makeKeyAndOrderFront(nil)
        return panel.runModal()
    }
}

private final class NoteAnchorShape: NSView {
    var pointsLeft = true
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua
        let p = NSBezierPath()
        p.move(to:NSPoint(x:pointsLeft ? bounds.maxX : bounds.minX,y:0))
        p.line(to:NSPoint(x:pointsLeft ? bounds.minX : bounds.maxX,y:bounds.midY))
        p.line(to:NSPoint(x:pointsLeft ? bounds.maxX : bounds.minX,y:bounds.maxY))
        p.close(); NSColor(white:dark ? 0.075 : 0.98,alpha:1).setFill(); p.fill()
    }
}
