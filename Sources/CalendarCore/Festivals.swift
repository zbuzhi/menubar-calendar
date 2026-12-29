import Foundation

extension CalendarEngine {
    private typealias Festival = (month: Int,day: Int,name: String)
    private static let lunarFestivals: [Festival] = [
        (1,1,"春节"),(1,15,"元宵节"),(5,5,"端午节"),(7,7,"七夕"),
        (8,15,"中秋节"),(9,9,"重阳节"),(12,8,"腊八节")
    ]
    private static let civilFestivals: [Festival] = [
        (1,1,"元旦"),(2,14,"情人节"),(3,8,"妇女节"),(5,1,"劳动节"),
        (6,1,"儿童节"),(10,1,"国庆节"),(12,25,"圣诞节")
    ]

    public func festival(_ date: Date,lunarDate: LunarDate? = nil) -> String? {
        festivals(date,lunarDate:lunarDate).first
    }

    public func festivals(_ date: Date,lunarDate: LunarDate? = nil) -> [String] {
        let l = lunarDate ?? lunar(date)
        var names: [String] = []
        if !l.isLeapMonth {
            if let day = Self.lunarFestivals.first(where:{ $0.month == l.month && $0.day == l.day }) {
                names.append(day.name)
            } else if l.month == 12 && l.day >= 29 {
                let next = lunar(addingDays(1,to:date))
                if next.month == 1 && next.day == 1 { names.append("除夕") }
            }
        }
        let md = calendar.dateComponents([.month,.day],from:date)
        if let day = Self.civilFestivals.first(where:{ $0.month == md.month && $0.day == md.day }) {
            names.append(day.name)
        }
        return names
    }

    /// A recognized festival may occur zero or twice in a Gregorian year.
    public func festivalJump(from text: String,reference: Date) -> (year: Int,name: String,dates: [Date])? {
        guard let (explicitYear,name) = Self.calendarName(text) else { return nil }
        let year = explicitYear ?? calendar.component(.year,from:reference)
        return festivalJump(named:name,in:year)
    }

    func festivalJump(named name: String,in year: Int) -> (year: Int,name: String,dates: [Date])? {
        guard Self.supportedYears.contains(year) else { return nil }
        let fullName = name + "节"
        func matches(_ day: Festival) -> Bool { day.name == name || day.name == fullName }
        if let day = Self.civilFestivals.first(where:matches) {
            return (year,day.name,[calendar.startOfDay(for:date(year,day.month,day.day))])
        }
        if name == "除夕" {
            guard let newYear = lunarMonths(in:year).first?.date(day:1,engine:self) else { return nil }
            return (year,name,[calendar.startOfDay(for:addingDays(-1,to:newYear))])
        }
        guard let day = Self.lunarFestivals.first(where:matches) else { return nil }
        // The twelfth month can put Laba in January, December, both or neither.
        let years = day.month == 12 ? [year - 1,year] : [year]
        let dates = years.compactMap { lunarYear -> Date? in
            let month = lunarMonths(in:lunarYear).first { $0.month == day.month && !$0.isLeapMonth }
            guard let date = month?.date(day:day.day,engine:self),
                  calendar.component(.year,from:date) == year else { return nil }
            return date
        }
        return (year,day.name,dates)
    }
}
