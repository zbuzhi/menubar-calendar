import Foundation

public enum DateFormats {
    public static let fields: [(String, String)] = [
        ("公历年","yyyy"),("短年","yy"),("汉字年","cnYear"),("汉字短年","cnShortYear"),
        ("月","MM"),("不补零月","M"),("汉字月","cnMonth"),("日","dd"),("不补零日","d"),("汉字日","cnDay"),
        ("星期","weekday"),("短星期","weekShort"),("干支年","ganzhi"),("生肖","animal"),
        ("农历月","lunarMonth"),("农历日","lunarDay"),("农历","lunar"),
        ("时","HH"),("12小时","hh"),("不补零时","H"),("分","mm"),("秒","ss"),("上午下午","ampm"),
        ("时辰","branch"),("时辰与刻","ke"),("节气","term"),("数九","winterNine"),("三伏","sanFu"),("星座","zodiac"),("年内天数","dayOfYear"),("周数","week")
    ]
    public static let defaultMenuTemplate = "{M}月{d}日 {weekShort} {HH}:{mm}"
    public static let seasonMenuTemplate = defaultMenuTemplate + "[ · {winterNine}][ · {sanFu}]"

    public static let presets: [(String, String)] = [
        ("日期与星期", "{M}月{d}日 {weekShort}"),
        ("完整日期时间", "{yyyy}-{MM}-{dd} {HH}:{mm}:{ss}"),
        ("中文日期时间", "{yyyy}年{M}月{d}日 {HH}:{mm}:{ss}"),
        ("带空格中文", "{yyyy} 年 {M} 月 {d} 日 {HH}:{mm}:{ss}"),
        ("点号日期", "{yyyy}.{MM}.{dd}"), ("斜线日期", "{yyyy}/{MM}/{dd} {HH}:{mm}:{ss}"),
        ("汉字短日期", "{cnShortYear}.{cnMonth}.{cnDay}"),
        ("农历干支", "{ganzhi}年{lunar}"), ("传统时间", "{lunar} · {ke}"),
        ("仅时间", "{HH}:{mm}:{ss}"), ("十二小时制", "{ampm} {hh}:{mm}:{ss}"),
        ("仅日期", "{yyyy}-{MM}-{dd}"), ("公农历", "{MM}-{dd}｜{lunar}")
    ]
    public static let copyDefaults = ["{yyyy}年{M}月{d}日 {HH}:{mm}:{ss}", "{yyyy} 年 {M} 月 {d} 日 {HH}:{mm}:{ss}", "{yyyy}-{MM}-{dd} {HH}:{mm}:{ss}", "{yyyy}/{MM}/{dd} {HH}:{mm}:{ss}", "{yyyy}-{MM}-{dd}", "{HH}:{mm}:{ss}"]
    private static let tokens = Set(fields.map(\.1))
    private static let fieldPattern = try! NSRegularExpression(pattern:"\\{([^{}]*)\\}")
    private static let optionalPattern = try! NSRegularExpression(pattern:"\\[([^\\[\\]]*)\\]")

    public static func refreshInterval(for template: String) -> TimeInterval {
        template.contains("{ss}") ? 1 : 60
    }

    public static func templateParts(_ template: String) -> [String] {
        let matches = fieldPattern.matches(in:template,range:NSRange(template.startIndex...,in:template))
        var parts: [String] = []
        var cursor = template.startIndex
        for match in matches {
            guard let range = Range(match.range,in:template) else { continue }
            parts.append(contentsOf:template[cursor..<range.lowerBound].map(String.init))
            parts.append(String(template[range]))
            cursor = range.upperBound
        }
        parts.append(contentsOf:template[cursor...].map(String.init))
        return parts
    }
    public static func chineseDigits(_ n: Int) -> String {
        let chars = Array("〇一二三四五六七八九")
        return String(n).compactMap { $0.wholeNumberValue.map { chars[$0] } }.map(String.init).joined()
    }
    public static func chineseNumber(_ n: Int) -> String {
        let a = ["零","一","二","三","四","五","六","七","八","九"]
        if n < 10 { return a[max(0,n)] }
        if n < 20 { return "十" + (n == 10 ? "" : a[n % 10]) }
        return a[n / 10] + "十" + (n % 10 == 0 ? "" : a[n % 10])
    }
    public static func render(_ template: String, date: Date, engine: CalendarEngine, iso: Bool = true) -> String {
        var values: [String:String] = [:]
        // Most templates need several fields from the same instant.
        lazy var civil = engine.calendar.dateComponents([.year,.month,.day,.weekday,.hour,.minute,.second],from:date)
        func pair(_ n: Int) -> String { (n < 10 ? "0" : "") + String(n) }
        func numericField(_ token: String) -> String {
            guard engine.calendar.identifier == .gregorian else { return engine.format(date,token) }
            switch token {
            case "yyyy" where civil.year! >= 1000: return String(civil.year!)
            case "yy": return pair(civil.year! % 100)
            case "MM": return pair(civil.month!)
            case "M": return String(civil.month!)
            case "dd": return pair(civil.day!)
            case "d": return String(civil.day!)
            case "HH": return pair(civil.hour!)
            case "H": return String(civil.hour!)
            case "hh": return pair((civil.hour! + 11) % 12 + 1)
            case "mm": return pair(civil.minute!)
            case "ss": return pair(civil.second!)
            default: return engine.format(date,token)
            }
        }
        var lunarDate: LunarDate?
        func lunar() -> LunarDate {
            if let lunarDate { return lunarDate }
            let value = engine.lunar(date)
            lunarDate = value
            return value
        }
        func value(for token: String) -> String {
            if let cached = values[token] { return cached }
            let value: String
            switch token {
            case "cnYear": value = chineseDigits(civil.year!)
            case "cnShortYear": value = chineseDigits(civil.year! % 100)
            case "cnMonth": value = chineseNumber(civil.month!)
            case "cnDay": value = chineseNumber(civil.day!)
            case "weekday","weekShort":
                value = (token == "weekday" ? "星期" : "周") + CalendarMetrics.weekdayTitles(mondayFirst:false)[civil.weekday! - 1]
            case "ganzhi": value = lunar().yearName
            case "animal": value = lunar().animal
            case "lunarMonth": value = lunar().monthName
            case "lunarDay": value = lunar().dayName
            case "lunar": value = lunar().monthName + lunar().dayName
            case "branch": value = engine.traditionalTime(date,detailed:false)
            case "ke": value = engine.traditionalTime(date)
            case "term": value = SolarTerms.on(date,engine:engine)?.name ?? ""
            case "winterNine": value = WinterNine(date:date,engine:engine)?.title ?? ""
            case "sanFu": value = SanFu(date:date,engine:engine)?.title ?? ""
            case "zodiac": value = engine.zodiac(date).name
            case "dayOfYear": value = String(engine.progress(date,lunar:false).day)
            case "week": value = String(engine.week(date,iso:iso).week)
            case "ampm": value = engine.format(date,"a")
            default: value = numericField(token)
            }
            values[token] = value
            return value
        }
        func renderFields(_ segment: Substring,optional: Bool = false) -> String {
            var result = ""
            var cursor = segment.startIndex
            let text = String(segment)
            for match in fieldPattern.matches(in:text,range:NSRange(text.startIndex...,in:text)) {
                guard let field = Range(match.range,in:segment),
                      let key = Range(match.range(at:1),in:segment) else { continue }
                let token = String(segment[key])
                guard tokens.contains(token) else { continue }
                let value = value(for:token)
                if optional && value.isEmpty { return "" }
                result += segment[cursor..<field.lowerBound] + value
                cursor = field.upperBound
            }
            result += segment[cursor...]
            return result
        }
        var result = ""
        var cursor = template.startIndex
        for match in optionalPattern.matches(in:template,range:NSRange(template.startIndex...,in:template)) {
            guard let segment = Range(match.range,in:template),
                  let content = Range(match.range(at:1),in:template) else { continue }
            result += renderFields(template[cursor..<segment.lowerBound])
            let rendered = renderFields(template[content],optional:true)
            if rendered.contains(where:{ $0.isLetter || $0.isNumber }) { result += rendered }
            cursor = segment.upperBound
        }
        result += renderFields(template[cursor...])
        return String(result.prefix(160).map { $0.isNewline ? " " : $0 })
    }
}
