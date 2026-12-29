import AppKit
import SwiftUI
import Carbon
import CalendarCore
import Combine

final class CalendarPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
final class TransparentHostingView<Content: View>: NSHostingView<Content> {
    override var isOpaque: Bool { false }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private struct StatusDisplay: Equatable {
        let template: String
        let isoWeek: Bool
        let bold: Bool
        let tick: Double
    }
    private var lastStatusDisplay: StatusDisplay?
    let state = AppState()
    var statusItem: NSStatusItem!
    var noteWindow: NoteWindowController?
    var panel: CalendarPanel!
    var stateSubscription: AnyCancellable?
    var globalClickMonitor: Any?
    var layoutPending = false
    private var panelAnchor: NSRect?
    private var openedOverFocusedNote = false
    private(set) var timer: Timer?
    var workspaceObserver: NSObjectProtocol?
    var dateObserver: NSObjectProtocol?
    private var systemTimeObservers: [NSObjectProtocol] = []
    var keyMonitor: Any?
    var hotKey: EventHotKeyRef?
    var eventHandler: EventHandlerRef?
    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG || CALENDAR_PREVIEWS
        if let index = ProcessInfo.processInfo.arguments.firstIndex(of:"--render-preview"), ProcessInfo.processInfo.arguments.count > index + 1 {
            NSApp.setActivationPolicy(.accessory)
            PreviewRenderer.render(to:URL(fileURLWithPath:ProcessInfo.processInfo.arguments[index + 1],isDirectory:true)) { NSApp.terminate(nil) }
            return
        }
        #endif
        NSApp.setActivationPolicy(.accessory)
        state.softwareUpdater.start()
        statusItem = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(statusClicked)
        statusItem.button?.sendAction(on:[.leftMouseUp,.rightMouseUp])
        statusItem.button?.cell?.lineBreakMode = .byTruncatingTail
        state.calendarVisible = false
        panel = CalendarPanel(contentRect:NSRect(x:0,y:0,width:420,height:700),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.title = AppBrand.name
        // An in-flight panel animation can release keyboard focus after a quick return to the note.
        panel.animationBehavior = .none
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.level = .statusBar
        panel.collectionBehavior = [.moveToActiveSpace,.fullScreenAuxiliary]
        panel.contentView = TransparentHostingView(rootView:WorkspaceView().environmentObject(state))
        state.onNotePresentationChange = { [weak self] in self?.syncNoteWindow() }
        state.onNoteClose = { [weak self] in self?.state.noteEditorDate = nil }
        state.onNotePinChange = { [weak self] in
            guard let self else { return }
            let wasEditingNote = self.noteWindow?.panel.isKeyWindow == true
            self.noteWindow?.updatePin()
            if self.state.notePinned && self.panel.isVisible { self.hidePanel() }
            if wasEditingNote { self.noteWindow?.panel.makeKeyAndOrderFront(nil) }
        }
        state.onNoteResetSize = { [weak self] in self?.noteWindow?.resetSize() }
        state.onSettings = { [weak self] in self?.toggleSettings() }
        state.onShowSettings = { [weak self] in self?.showSettings() }
        state.onShowCalendarFromNote = { [weak self] in self?.showPopover(fromNote:true) }
        state.onPreferencesChange = { [weak self] in
            self?.updateStatus()
            self?.scheduleStatusTimer()
            self?.noteWindow?.updateAppearance()
        }
        stateSubscription = state.objectWillChange.sink { [weak self] _ in self?.scheduleLayout() }
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleOutsideClick(at:NSEvent.mouseLocation)
            }
        }
        registerHotkey()
        updateStatus()
        scheduleStatusTimer()
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.didWakeNotification,object:nil,queue:.main) { [weak self] _ in MainActor.assumeIsolated { self?.refreshSystemTime() } }
        dateObserver = NotificationCenter.default.addObserver(forName:.NSCalendarDayChanged,object:nil,queue:.main) { [weak self] _ in MainActor.assumeIsolated { self?.updateStatus() } }
        for name in [Notification.Name.NSSystemClockDidChange,.NSSystemTimeZoneDidChange] {
            systemTimeObservers.append(NotificationCenter.default.addObserver(forName:name,object:nil,queue:.main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshSystemTime() }
            })
        }
        installEditMenu()
        installKeyboard()
        if ProcessInfo.processInfo.arguments.contains("--show") { DispatchQueue.main.asyncAfter(deadline:.now()+0.5) { self.showPopover() } }
        if ProcessInfo.processInfo.arguments.contains("--settings") { showSettings() }
    }
    func refreshSystemTime(at now: Date = Date()) {
        lastStatusDisplay = nil
        state.clockStart = now
        updateStatus(at:now)
        scheduleStatusTimer(reset:true)
    }
    private func scheduleStatusTimer(reset: Bool = false) {
        guard let panel else { return }
        // While open, also track movement of the menu bar anchor.
        let interval = panel.isVisible ? 1 : DateFormats.refreshInterval(for:state.preferences.menuTemplate)
        guard reset || timer?.timeInterval != interval else { return }
        timer?.invalidate()
        let nextTick = (floor(Date().timeIntervalSince1970 / interval) + 1) * interval
        let timer = Timer(fire:Date(timeIntervalSince1970:nextTick),interval:interval,repeats:true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateStatus() }
        }
        self.timer = timer
        RunLoop.main.add(timer,forMode:.common)
    }
    func updateStatus(at now: Date = Date()) {
        state.updateCurrentDay(now)
        defer {
            if panel?.isVisible == true && statusItemFrame != panelAnchor { scheduleLayout() }
        }
        guard let button = statusItem?.button else { return }
        let template = state.preferences.menuTemplate
        let interval = DateFormats.refreshInterval(for:template)
        let display = StatusDisplay(template:template,isoWeek:state.preferences.isoWeek,bold:state.usesBoldText,
                                    tick:floor(now.timeIntervalSince1970 / interval))
        guard display != lastStatusDisplay else { return }
        lastStatusDisplay = display

        let value = state.render(template,at:now)
        let title = value.trimmingCharacters(in:.whitespaces).isEmpty ? AppBrand.name : value
        let font = NSFont.monospacedDigitSystemFont(ofSize:12,weight:display.bold ? .semibold : .regular)
        if button.font != font { button.font = font }
        if button.title != title { button.title = title }
        button.setAccessibilityLabel("日历，"+title)
        button.toolTip = title + (hotKey == nil ? " · 点击打开" : " · ⌃⌥空格打开") + " · 右键打开小记或复制日期"

        let maxWidth: CGFloat = 240
        let titleWidth = (title as NSString).size(withAttributes:[.font:font]).width
        let length = titleWidth + 20 > maxWidth ? maxWidth : NSStatusItem.variableLength
        if statusItem.length != length {
            statusItem.length = length
            if panel?.isVisible == true { scheduleLayout() }
        }
    }
    var statusItemFrame: NSRect? {
        guard let button = statusItem?.button, let window = button.window, !button.bounds.isEmpty else { return nil }
        return window.convertToScreen(button.convert(button.bounds,to:nil))
    }
    func handleOutsideClick(at point: NSPoint) {
        guard !AppFileDialog.isPresenting else { return }
        // The status-item action handles this click on mouse-up. Closing here
        // on mouse-down would make that action reopen the panel.
        guard statusItemFrame?.contains(point) != true else { return }
        if panel.isVisible {
            if !state.pinned { hidePanel() }
        } else if !state.notePinned, noteWindow?.panel.isVisible == true {
            state.noteEditorDate = nil
        }
    }
    @objc func statusClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp { showContextMenu(); return }
        togglePopover()
    }
    func togglePopover() { if panel.isVisible { hidePanel(returnToSourceNote:true) } else { showPopover() } }
    func showPopover(fromNote: Bool = false) {
        if !panel.isVisible { openedOverFocusedNote = noteWindow?.panel.isKeyWindow == true }
        if fromNote || !panel.isVisible { noteWindow?.holdsPositionForCalendar = fromNote }
        if !state.calendarVisible { state.calendarVisible = true }
        updateStatus()
        state.refreshHolidays()
        layoutPanel()
        // Place the adjacent note and its child window before handing keyboard focus to the calendar.
        panel.orderFront(nil)
        noteWindow?.calendarFrameChanged(panel)
        panel.makeKeyAndOrderFront(nil)
        scheduleStatusTimer()
    }
    func syncNoteWindow() {
        if let date = state.noteEditorDate {
            if noteWindow == nil { noteWindow = NoteWindowController(state:state) }
            noteWindow?.show(date:date,near:panel)
        } else { noteWindow?.hide() }
    }
    func hidePanel(returnToSourceNote: Bool = false) {
        let fromNote = noteWindow?.holdsPositionForCalendar == true || (state.notePinned && openedOverFocusedNote)
        let returning = returnToSourceNote && fromNote && noteWindow?.panel.isVisible == true
        openedOverFocusedNote = false
        noteWindow?.holdsPositionForCalendar = false
        if state.notePinned { state.activeNoteDraft?.save() }
        // Transfer focus between nonactivating panels before ordering out the key window.
        // Otherwise AppKit can restore the previous app's focus after the note becomes key.
        if returning { noteWindow?.panel.makeKeyAndOrderFront(nil) }
        panel.orderOut(nil)
        scheduleStatusTimer()
        state.calendarVisible = false
        state.calendarSession = UUID()
        noteWindow?.updateAnchor(near:panel)
        state.settingsPresented = false
        if !returning && !state.notePinned { state.noteEditorDate = nil }
    }
    func toggleSettings() {
        state.settingsPresented.toggle()
        showPopover()
    }
    func showSettings() {
        state.settingsPresented = true
        showPopover()
    }
    func applicationDidChangeScreenParameters(_ notification: Notification) {
        scheduleLayout()
        noteWindow?.fitVisibleScreen()
    }
    func scheduleLayout() {
        guard !layoutPending else { return }
        layoutPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.layoutPending = false
            if self.panel?.isVisible == true { self.layoutPanel() }
        }
    }
    func layoutPanel() {
        let anchor = statusItemFrame
        let screens = NSScreen.screens
        let mouseScreen = screens.first { $0.frame.contains(NSEvent.mouseLocation) }
        let anchorScreen = anchor.flatMap { rect in
            screens.first { $0.frame.contains(NSPoint(x:rect.midX,y:rect.midY)) }
        }
        let note = noteWindow.flatMap { $0.holdsPositionForCalendar && $0.panel.isVisible ? $0.panel : nil }
        guard let screen = note?.screen ?? anchorScreen ?? mouseScreen ?? panel.screen ?? NSScreen.main else { return }
        // Match native menus/text fields to SwiftUI, rather than the system's opposite theme.
        let desiredAppearance = state.preferences.theme == "system" ? nil : NSAppearance(named:state.preferences.theme == "dark" ? .darkAqua : .aqua)
        if panel.appearance?.name != desiredAppearance?.name { panel.appearance = desiredAppearance }
        let visible = screen.visibleFrame
        panelAnchor = anchor
        if state.availableHeight != visible.height { state.availableHeight = visible.height }
        let placement = WorkspacePlacement(anchor:anchorScreen == screen ? anchor ?? .zero : .zero,
                                           visibleFrame:visible,calendarHeight:state.calendarPanelHeight,
                                           settings:state.settingsPresented,scale:screen.backingScaleFactor)
        if state.settingsOnLeft != placement.settingsOnLeft { state.settingsOnLeft = placement.settingsOnLeft }
        if state.settingsWidth != placement.settingsWidth { state.settingsWidth = placement.settingsWidth }
        if state.calendarWidth != placement.calendarWidth { state.calendarWidth = placement.calendarWidth }
        if state.settingsDock != placement.dock { state.settingsDock = placement.dock }
        if state.calendarViewportHeight != placement.calendarHeight { state.calendarViewportHeight = placement.calendarHeight }
        if state.settingsViewportHeight != placement.settingsHeight { state.settingsViewportHeight = placement.settingsHeight }
        var frame = placement.frame
        if let note, frame.intersects(note.frame) {
            let leftRoom = note.frame.minX - visible.minX
            let rightRoom = visible.maxX - note.frame.maxX
            frame.origin.x = leftRoom >= rightRoom
                ? max(visible.minX,note.frame.minX - frame.width - 10)
                : min(visible.maxX - frame.width,note.frame.maxX + 10)
        }
        if panel.frame != frame {
            panel.setFrame(frame,display:true)
            panel.invalidateShadow()
            noteWindow?.calendarFrameChanged(panel)
        }
    }
    func showContextMenu() {
        statusItem.menu = makeContextMenu()
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }
    func makeContextMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        add(menu,"打开日历",#selector(openCalendar))
        add(menu,"打开今天的小记",#selector(openTodayNote))
        menu.addItem(.separator())
        add(menu,"复制当前显示格式",#selector(copyCurrent))
        add(menu,"复制通用格式",#selector(copyStandard))
        menu.addItem(.separator())
        add(menu,"设置…",#selector(openSettings))
        let updateItem = NSMenuItem(title:"检查软件更新…",action:#selector(checkSoftwareUpdates),keyEquivalent:"")
        updateItem.target = self
        updateItem.isEnabled = state.softwareUpdater.canCheck
        menu.addItem(updateItem)
        add(menu,"退出" + AppBrand.name,#selector(quit))
        return menu
    }
    func add(_ menu:NSMenu,_ title:String,_ selector:Selector) { let item = NSMenuItem(title:title,action:selector,keyEquivalent:""); item.target = self; menu.addItem(item) }
    @objc func openCalendar() { showPopover() }
    @objc func openTodayNote() {
        if !panel.isVisible { layoutPanel() }
        state.noteEditorDate = Date()
    }
    @objc func openSettings() { showSettings() }
    @objc func checkSoftwareUpdates() { state.openSettings(tab:"updates"); state.softwareUpdater.check() }
    @objc func copyCurrent() { state.copy(state.preferences.menuTemplate) }
    @objc func copyStandard() { state.copy(state.preferences.copyTemplate) }
    @objc func quit() { NSApp.terminate(nil) }
    private var focusedNoteDraft: NoteDraft? {
        guard let draft = state.activeNoteDraft, let window = draft.editorWindow,
              window.isVisible, window === NSApp.keyWindow else { return nil }
        return draft
    }
    private var editingUndoManager: UndoManager? {
        if let text = NSApp.keyWindow?.firstResponder as? NSTextView { return text.undoManager }
        return focusedNoteDraft?.undo ?? NSApp.keyWindow?.firstResponder?.undoManager
    }
    @objc func editUndo(_ sender: Any?) { editingUndoManager?.undo() }
    @objc func editRedo(_ sender: Any?) { editingUndoManager?.redo() }
    @objc func addNote(_ sender: Any?) { if focusedNoteDraft != nil { state.onNoteAdd?() } }
    @objc func findNote(_ sender: Any?) { if focusedNoteDraft != nil { state.onNoteFind?() } }
    @objc func saveNote(_ sender: Any?) { focusedNoteDraft?.save() }
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(editUndo(_:)): return editingUndoManager?.canUndo == true
        case #selector(editRedo(_:)): return editingUndoManager?.canRedo == true
        case #selector(addNote(_:)), #selector(saveNote(_:)): return focusedNoteDraft != nil && !state.notesReadOnly
        case #selector(findNote(_:)): return focusedNoteDraft != nil
        default: return true
        }
    }

    func installEditMenu() {
        let menu = NSMenu()
        let applicationItem = NSMenuItem()
        let applicationMenu = NSMenu(title:AppBrand.name)
        let quitItem = NSMenuItem(title:"退出" + AppBrand.name,action:#selector(quit),keyEquivalent:"q")
        quitItem.target = self; applicationMenu.addItem(quitItem)
        applicationItem.submenu = applicationMenu; menu.addItem(applicationItem)
        let root = NSMenuItem(title:"编辑",action:nil,keyEquivalent:"")
        let edit = NSMenu(title:"编辑")
        for (title, action, key, shift) in [
            ("撤销", "editUndo:", "z", false), ("重做", "editRedo:", "z", true),
            ("剪切", "cut:", "x", false), ("复制", "copy:", "c", false),
            ("粘贴", "paste:", "v", false), ("全选", "selectAll:", "a", false)
        ] {
            let item = NSMenuItem(title:title,action:NSSelectorFromString(action),keyEquivalent:shift ? key.uppercased() : key)
            item.keyEquivalentModifierMask = shift ? [.command,.shift] : [.command]
            if action == "editUndo:" || action == "editRedo:" { item.target = self }
            edit.addItem(item)
        }
        let save = NSMenuItem(title:"保存小记",action:#selector(saveNote(_:)),keyEquivalent:"s")
        save.target = self; edit.addItem(save)
        let findNoteItem = NSMenuItem(title:"搜索小记",action:#selector(findNote(_:)),keyEquivalent:"f")
        findNoteItem.target = self; edit.addItem(findNoteItem)
        let addNoteItem = NSMenuItem(title:"追加小记",action:#selector(addNote(_:)),keyEquivalent:"n")
        addNoteItem.target = self; edit.addItem(addNoteItem)
        root.submenu = edit; menu.addItem(root); NSApp.mainMenu = menu
    }
    func installKeyboard() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak self] event in
            guard let self else { return event }
            if let text = event.window?.firstResponder as? GrowingNoteTextView, text.handleMarkdownKey(event) { return nil }
            guard self.panel.isVisible, event.window === self.panel else { return event }
            // Events directed to the popover have already passed through. Prevent arrow
            // keys from editing the date picker or paging in the window underneath.
            if self.state.calendarDetail != nil {
                if (123...126).contains(event.keyCode) { return nil }
                guard event.keyCode == 53 else { return event }
                self.state.calendarDetail = nil
                return nil
            }
            if let responder = self.panel.firstResponder, responder is NSTextView { return event }
            if event.keyCode == 53 {
                if self.state.settingsPresented { self.state.settingsPresented = false } else { self.hidePanel(returnToSourceNote:true) }
                return nil
            }
            // Date picker arrows move between segments, not between calendar pages.
            if self.state.settingsPresented || self.panel.firstResponder is NSDatePicker { return event }
            let modifiers = event.modifierFlags.intersection([.command,.control,.option,.shift])
            if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "j", self.panel.isKeyWindow {
                if !event.isARepeat { self.state.calendarDetail = .jump }
                return nil
            }
            if !modifiers.isEmpty { return event }
            switch event.keyCode {
            case 123: self.state.shift(-1,revealGrid:true); return nil
            case 124: self.state.shift(1,revealGrid:true); return nil
            default: if event.charactersIgnoringModifiers?.lowercased() == "t" { self.state.today(); return nil }
            }
            return event
        }
    }
    func registerHotkey() {
        var spec = EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            let delegate = Unmanaged<AppDelegate>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { delegate.togglePopover() }
            return noErr
        }, 1, &spec, context, &eventHandler)
        let identifier = EventHotKeyID(signature:0x5043414C,id:1)
        let status = RegisterEventHotKey(UInt32(kVK_Space),UInt32(controlKey | optionKey),identifier,GetApplicationEventTarget(),0,&hotKey)
        if status != noErr { state.message("快捷键已被占用，可点击菜单栏打开") }
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard state.activeNoteDraft?.save() == false else { return .terminateNow }
        state.activeNoteDraft?.editorWindow?.makeKeyAndOrderFront(nil)
        return .terminateCancel
    }
    func applicationWillTerminate(_ notification:Notification) {
        timer?.invalidate()
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let eventHandler { RemoveEventHandler(eventHandler) }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let globalClickMonitor { NSEvent.removeMonitor(globalClickMonitor) }
        if let workspaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver) }
        if let dateObserver { NotificationCenter.default.removeObserver(dateObserver) }
        for observer in systemTimeObservers { NotificationCenter.default.removeObserver(observer) }
        stateSubscription?.cancel()
    }
}

#if !CALENDAR_CHECKS
@main struct PerpetualCalendarApp {
    @MainActor static func main() {
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }
}

#endif
