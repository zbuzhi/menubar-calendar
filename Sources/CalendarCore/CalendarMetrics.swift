import Foundation

public enum CalendarMetrics {
    public static let panelWidth = 420.0
    public static let gridInset = 16.0
    public static let weekdayHeight = 24.0
    public static let weekSpacing = 4.0
    public static func weekdayTitles(mondayFirst: Bool) -> [String] {
        mondayFirst ? ["一","二","三","四","五","六","日"] : ["日","一","二","三","四","五","六"]
    }
    public static let dateFontSize = 16.0
    public static let iconSizeRange = 4.0...dateFontSize
    public static func iconSize(_ value: Double) -> Double {
        guard value.isFinite else { return 6 }
        return min(iconSizeRange.upperBound,max(iconSizeRange.lowerBound,value))
    }

    public static func dayCellHeight(compact: Bool, icons: Bool, secondaryLabels: Bool) -> Double {
        if compact { return icons ? 58 : secondaryLabels ? 43 : 32 }
        return icons ? 70 : 54
    }
}
