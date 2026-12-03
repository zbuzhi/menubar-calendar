import Foundation
import CoreGraphics

public enum SettingsDock: String { case left, right, below }

public struct WorkspacePlacement {
    public let frame: CGRect
    public let dock: SettingsDock
    public var settingsOnLeft: Bool { dock == .left }
    public let calendarWidth: CGFloat
    public let settingsWidth: CGFloat
    public let calendarHeight: CGFloat
    public let settingsHeight: CGFloat

    public init(anchor: CGRect, visibleFrame: CGRect, calendarHeight requested: CGFloat, settings: Bool, scale: CGFloat = 1) {
        let scale = scale.isFinite && scale > 0 ? scale : 1
        func align(_ value: CGFloat) -> CGFloat { (value * scale).rounded() / scale }
        let width = min(CalendarMetrics.panelWidth,visibleFrame.width)
        calendarWidth = width
        let availableTop = visibleFrame.maxY - min(4,visibleFrame.height)
        let anchorTop = anchor.isEmpty || anchor.minY <= visibleFrame.minY + 6 ? availableTop : anchor.minY - 6
        let top = min(align(anchorTop),availableTop)
        let heightLimit = max(0, top - visibleFrame.minY - 4)
        let leading = anchor.isEmpty ? visibleFrame.maxX - width : anchor.maxX - width
        let calendarX = min(max(align(leading),visibleFrame.minX),visibleFrame.maxX - width)
        let leftRoom = calendarX - visibleFrame.minX
        let rightRoom = visibleFrame.maxX - calendarX - width
        // Keep the calendar anchored when a side is spacious enough. On narrower
        // screens, use two scrollable regions below one another instead of clipping.
        let sideRoom = max(leftRoom,rightRoom)
        dock = settings && sideRoom < 400 && visibleFrame.width < 940 ? .below : leftRoom > rightRoom ? .left : .right
        let totalHeight: CGFloat
        let totalWidth: CGFloat
        if settings && dock == .below {
            settingsWidth = min(620,max(width,visibleFrame.width - 8))
            totalWidth = max(width,settingsWidth)
            totalHeight = min(heightLimit,max(680,requested + 300))
            let contentHeight = max(0,totalHeight - 1)
            calendarHeight = min(requested,contentHeight * 0.53)
            settingsHeight = contentHeight - calendarHeight
        } else {
            settingsWidth = min(620,max(320,sideRoom - 1),max(0,visibleFrame.width - width - 1))
            totalWidth = width + (settings ? settingsWidth + 1 : 0)
            totalHeight = min(heightLimit,settings ? max(480,requested) : requested)
            calendarHeight = totalHeight
            settingsHeight = totalHeight
        }
        let proposedX = calendarX - (settings && dock == .left ? settingsWidth + 1 : 0)
        let x = min(max(proposedX,visibleFrame.minX),visibleFrame.maxX - totalWidth)
        frame = CGRect(x:x,y:top - totalHeight,width:totalWidth,height:totalHeight)
    }
}
