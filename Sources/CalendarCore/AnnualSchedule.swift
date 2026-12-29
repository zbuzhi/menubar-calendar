import Foundation

/// A snapshot of the rows in one overview. Exporting never queries or modifies a calendar account.
public enum AnnualSchedule {
    case holidays(year: Int, periods: [HolidayPeriod])
    case season(year: Int, kind: SeasonKind, periods: [SeasonPeriod])
    case terms(year: Int, events: [SolarTerm])

    public var title: String {
        switch self {
        case .holidays(let year,_): return "\(year)年假期与补班"
        case .season(let year,let kind,_):
            return kind == .winterNine ? "\(year)年冬至起数九" : "\(year)年三伏"
        case .terms(let year,_): return "\(year)年二十四节气"
        }
    }

    public var count: Int {
        switch self {
        case .holidays(_,let periods): return periods.count
        case .season(_,_,let periods): return periods.count
        case .terms(_,let events): return events.count
        }
    }

    /// RFC 5545 DATE endpoints are civil dates. DTEND is exclusive, even across a time change.
    public func iCalendar(engine: CalendarEngine,generatedAt: Date = Date()) -> Data? {
        guard count > 0 else { return nil }
        let utc = ISO8601DateFormatter()
        utc.formatOptions = [.withYear,.withMonth,.withDay,.withTime,.withTimeZone]
        utc.timeZone = TimeZone(secondsFromGMT:0)
        let stamp = utc.string(from:generatedAt)
        var output = Data()
        func line(_ content: String) {
            let bytes = content.utf8
            if bytes.count <= 75 {
                output.append(contentsOf:bytes)
            } else {
                // Never break a UTF-8 scalar. A continuation's leading space counts as one octet.
                var width = 0
                for scalar in content.unicodeScalars {
                    if width + scalar.utf8.count > 75 {
                        output.append(contentsOf:[13,10,32])
                        width = 1
                    }
                    output.append(contentsOf:scalar.utf8)
                    width += scalar.utf8.count
                }
            }
            output.append(contentsOf:[13,10])
        }
        func day(_ date: Date) -> String { engine.key(date).replacingOccurrences(of:"-",with:"") }
        func event(id: String,name: String,start: Date,through end: Date,detail: String) {
            line("BEGIN:VEVENT")
            line("UID:\(id)@com.perpetualcalendar.mac")
            line("DTSTAMP:" + stamp)
            line("DTSTART;VALUE=DATE:" + day(start))
            line("DTEND;VALUE=DATE:" + day(engine.addingDays(1,to:end)))
            line("SUMMARY:" + Self.escaped(name))
            line("DESCRIPTION:" + Self.escaped(detail))
            line("TRANSP:TRANSPARENT")
            line("END:VEVENT")
        }

        line("BEGIN:VCALENDAR")
        line("VERSION:2.0")
        line("PRODID:-//PerpetualCalendar//Annual Schedule//ZH")
        line("CALSCALE:GREGORIAN")
        line("X-WR-CALNAME:" + Self.escaped(title))
        switch self {
        case .holidays(_,let periods):
            for period in periods {
                let name = period.status.rawValue + " · " + period.names.joined(separator:"、")
                let days = engine.days(from:period.start,to:period.end) + 1
                event(id:"holiday-" + day(period.start),name:name,start:period.start,through:period.end,
                      detail:period.status == .work ? "调休补班" : "放假 \(days) 天")
            }
        case .season(let year,let kind,let periods):
            let tag = kind == .winterNine ? "winter-nine" : "sanfu"
            for (index,period) in periods.enumerated() {
                event(id:"\(tag)-\(year)-\(index+1)",name:period.name,start:period.start,through:period.end,
                      detail:"\(title) · \(period.name)共 \(period.duration) 天")
            }
        case .terms(let year,let events):
            for term in events {
                event(id:"solar-term-\(year)-\(term.index)",name:term.name,start:term.date,through:term.date,
                      detail:"交节时刻约为北京时间 " + term.localTime(engine:engine))
            }
        }
        line("END:VCALENDAR")
        return output
    }

    private static func escaped(_ text: String) -> String {
        var value = ""
        for scalar in text.replacingOccurrences(of:"\r\n",with:"\n").unicodeScalars {
            switch scalar {
            case "\r","\n": value += "\\n"
            case "\\",",",";": value += "\\"; value.unicodeScalars.append(scalar)
            default:
                if !CharacterSet.controlCharacters.contains(scalar) { value.unicodeScalars.append(scalar) }
            }
        }
        return value
    }
}
