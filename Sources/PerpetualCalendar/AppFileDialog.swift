import AppKit

@MainActor enum AppFileDialog {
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
        // AppKit may reset the level repeatedly while the modal panel acquires focus.
        // Keep the adjustment scoped to this one dialog and remove it on every exit.
        let level = panel.level
        let observation = panel.observe(\.level) { dialog,_ in
            MainActor.assumeIsolated {
                if dialog.level.rawValue < level.rawValue { dialog.level = level }
            }
        }
        defer { observation.invalidate() }
        NSApp.activate(ignoringOtherApps:true)
        panel.makeKeyAndOrderFront(nil)
        return panel.runModal()
    }
}
