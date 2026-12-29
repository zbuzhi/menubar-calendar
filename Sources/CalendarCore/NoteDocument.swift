import Foundation

public struct NoteTag: Codable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    public var color: String?
    public init(id: UUID = UUID(), name: String, color: String? = nil) { self.id = id; self.name = name; self.color = color }
}

public struct NoteEntry: Codable, Equatable, Identifiable {
    public var id: UUID
    /// Civil date in Asia/Shanghai; deliberately independent of timestamp time zones.
    public var date: String
    public var text: String
    public var tagIDs: [UUID]
    public var dueMinutes: Int?
    public var isCompleted: Bool
    public var createdAt: Date
    public var updatedAt: Date
    public init(id: UUID = UUID(), date: String, text: String = "", tagIDs: [UUID] = [],
                isCompleted: Bool = false, dueMinutes: Int? = nil, now: Date = Date()) {
        self.id = id; self.date = date; self.text = text; self.tagIDs = tagIDs
        self.dueMinutes = dueMinutes; self.isCompleted = isCompleted; createdAt = now; updatedAt = now
    }
}

public struct NoteDocument: Codable, Equatable {
    public static let currentVersion = 3
    public var schemaVersion = currentVersion
    public var tags: [NoteTag]
    /// Array order is the stable display order. Entries may belong to multiple tags.
    public var entries: [NoteEntry]
    public init(tags: [NoteTag] = [NoteTag(name:"工作",color:"blue"), NoteTag(name:"生活",color:"green"), NoteTag(name:"学习",color:"orange"), NoteTag(name:"个人",color:"purple")], entries: [NoteEntry] = []) {
        self.tags = tags; self.entries = entries
    }
    public static func migrate(_ legacy: [String: String]) -> NoteDocument {
        var document = NoteDocument()
        document.entries = legacy.sorted { $0.key < $1.key }.filter { !$0.value.isEmpty }.map {
            NoteEntry(date: $0.key, text: $0.value)
        }
        return document
    }
    public static func decode(_ data: Data) throws -> NoteDocument {
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        var document = try decoder.decode(NoteDocument.self, from: data)
        try document.validate()
        if document.schemaVersion == 2 {
            let colors = ["工作":"blue","生活":"green","学习":"orange","个人":"purple"]
            for i in document.tags.indices where document.tags[i].color == nil { document.tags[i].color = colors[document.tags[i].name] ?? "blue" }
        }
        document.schemaVersion = currentVersion
        return document
    }
    public func validate() throws {
        guard (2...Self.currentVersion).contains(schemaVersion) else { throw CocoaError(.coderReadCorrupt) }
        let ids = Set(tags.map(\.id))
        guard ids.count == tags.count, Set(entries.map(\.id)).count == entries.count,
              entries.allSatisfy({ Set($0.tagIDs).isSubset(of:ids) && ($0.dueMinutes == nil || (0..<1440).contains($0.dueMinutes!)) }) else { throw CocoaError(.coderReadCorrupt) }
    }
    public func encoded(pretty: Bool = true) throws -> Data {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys] : [.sortedKeys]
        return try encoder.encode(self)
    }
    /// Removing a category never deletes its text. Optional transfer replaces only this association.
    public mutating func removeTag(_ id: UUID, transferringTo destination: UUID? = nil) {
        guard destination != id, destination == nil || tags.contains(where:{ $0.id == destination }) else { return }
        tags.removeAll { $0.id == id }
        for i in entries.indices where entries[i].tagIDs.contains(id) {
            entries[i].tagIDs.removeAll { $0 == id }
            if let destination, !entries[i].tagIDs.contains(destination) { entries[i].tagIDs.append(destination) }
            entries[i].updatedAt = Date()
        }
    }
    public mutating func moveTag(_ id: UUID, over target: UUID) {
        guard id != target, let source = tags.firstIndex(where:{ $0.id == id }),
              let destination = tags.firstIndex(where:{ $0.id == target }) else { return }
        let tag = tags.remove(at:source)
        tags.insert(tag,at:min(destination,tags.count))
    }
    public static func timeProgress(for entry: NoteEntry, now: Date, engine: CalendarEngine = CalendarEngine()) -> Double? {
        guard !entry.isCompleted, engine.key(now) == entry.date, let minutes = entry.dueMinutes else { return nil }
        let start = engine.calendar.startOfDay(for:now)
        let due = start.addingTimeInterval(Double(minutes) * 60)
        let created = entry.createdAt
        guard due > created else { return now >= due ? 1 : 0 }
        return min(1,max(0,now.timeIntervalSince(created) / due.timeIntervalSince(created)))
    }
    public func exportEntries(from start: String? = nil,through end: String? = nil,tagIDs: Set<UUID>,includeUntagged: Bool) -> [NoteEntry] {
        let matches = entries.filter { entry in
            (start == nil || entry.date >= start!) && (end == nil || entry.date <= end!) &&
            (entry.tagIDs.isEmpty ? includeUntagged : !tagIDs.isDisjoint(with:entry.tagIDs)) &&
            !entry.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
        }
        return Self.orderedForDisplay(matches)
    }
    public static func isEmptyDraft(_ entry: NoteEntry) -> Bool {
        entry.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && entry.tagIDs.isEmpty && entry.dueMinutes == nil && !entry.isCompleted
    }
    public func cleaned() -> NoteDocument { var copy = self; copy.entries.removeAll(where:Self.isEmptyDraft); return copy }
    public func displayEntries(date: String? = nil,tagID: UUID? = nil) -> [NoteEntry] {
        Self.orderedForDisplay(entries(date:date,tagID:tagID))
    }
    static func orderedForDisplay(_ entries: [NoteEntry]) -> [NoteEntry] {
        entries.enumerated().sorted { lhs,rhs in
            if lhs.element.date != rhs.element.date { return lhs.element.date < rhs.element.date }
            let left = lhs.element.dueMinutes ?? Int.max, right = rhs.element.dueMinutes ?? Int.max
            return left == right ? lhs.offset < rhs.offset : left < right
        }.map(\.element)
    }
    public func entries(date: String? = nil, tagID: UUID? = nil) -> [NoteEntry] {
        entries.filter { (date == nil || $0.date == date) && (tagID == nil || $0.tagIDs.contains(tagID!)) }
    }
    public func continuation(after id: UUID,now: Date = Date()) -> NoteEntry? {
        guard let source = entries.first(where:{ $0.id == id }),
              !source.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return nil }
        return NoteEntry(date:source.date,tagIDs:source.tagIDs,now:now)
    }
    @discardableResult public mutating func reschedule(_ ids: Set<UUID>,to date: Date,engine: CalendarEngine = CalendarEngine(),now: Date = Date()) -> Int {
        let key = engine.key(date)
        var count = 0
        for i in entries.indices where ids.contains(entries[i].id) && entries[i].date != key {
            entries[i].date = key; entries[i].updatedAt = now; count += 1
        }
        return count
    }
    /// A malformed legacy day or a result outside the yyyy-MM-dd storage format cancels the whole move.
    public mutating func postponeOneDay(_ ids: Set<UUID>,engine: CalendarEngine = CalendarEngine(),now: Date = Date()) -> Int? {
        postponeWithDestination(ids,engine:engine,now:now)?.count
    }
    /// A common day can be opened directly after a single-day move.
    public mutating func postponeWithDestination(_ ids: Set<UUID>,engine: CalendarEngine = CalendarEngine(),now: Date = Date()) -> (count: Int, commonDay: Date?)? {
        postpone(ids,engine:engine,now:now) { engine.calendar.date(byAdding:.day,value:1,to:$0) }
    }
    public mutating func postponeToNextWorkday(_ ids: Set<UUID>,holidays: HolidayCalendar,engine: CalendarEngine = CalendarEngine(),now: Date = Date()) -> (count: Int, commonDay: Date?)? {
        postpone(ids,engine:engine,now:now) { holidays.addingWorkDays(1,to:$0,engine:engine) }
    }
    private mutating func postpone(_ ids: Set<UUID>,engine: CalendarEngine,now: Date,
                                   nextDate: (Date) -> Date?) -> (count: Int, commonDay: Date?)? {
        let indices = entries.indices.filter { ids.contains(entries[$0].id) }
        guard indices.count == ids.count else { return nil }
        let formatter = engine.formatter("yyyy-MM-dd")
        var destinations: [String:String] = [:]
        var commonDay: Date?
        for index in indices {
            let key = entries[index].date
            if destinations[key] != nil { continue }
            guard key.utf8.count == 10, let date = formatter.date(from:key), formatter.string(from:date) == key,
                  let next = nextDate(date) else { return nil }
            let destination = formatter.string(from:next)
            guard destination.utf8.count == 10, destination > key else { return nil }
            if destinations.isEmpty { commonDay = next }
            else if commonDay != next { commonDay = nil }
            destinations[key] = destination
        }
        for index in indices {
            entries[index].date = destinations[entries[index].date]!
            entries[index].updatedAt = now
        }
        return (indices.count,commonDay)
    }
}

/// A selective deletion receipt: restoring it preserves edits made to other notes afterward.
public struct NoteDeletion {
    private let records: [(index: Int,entry: NoteEntry)]
    public var count: Int { records.count }
    public init(document: NoteDocument,ids: Set<UUID>) {
        records = document.entries.enumerated().compactMap { ids.contains($0.element.id) ? ($0.offset,$0.element) : nil }
    }
    public func missingCount(in document: NoteDocument) -> Int {
        let existing = Set(document.entries.map(\.id))
        return records.filter { !existing.contains($0.entry.id) }.count
    }
    public func restore(into document: inout NoteDocument) {
        var existing = Set(document.entries.map(\.id))
        let tags = Set(document.tags.map(\.id))
        for record in records where !existing.contains(record.entry.id) {
            var entry = record.entry
            entry.tagIDs.removeAll { !tags.contains($0) }
            document.entries.insert(entry,at:min(record.index,document.entries.count))
            existing.insert(entry.id)
        }
    }
}

public enum NoteSwipe {
    public static let revealDistance: CGFloat = 76
    public static func shouldConfirmDelete(_ distance: CGFloat) -> Bool { distance <= -revealDistance }
}

public enum NoteProgressTint {
    /// Muted initially; transitions continuously through orange to red near the deadline.
    public static func rgb(_ progress: Double) -> RGBColor {
        let p = min(1,max(0,progress))
        let start = RGBColor(0.56,0.62,0.68), orange = RGBColor(0.94,0.57,0.22), red = RGBColor(0.88,0.24,0.23)
        let a = p < 0.65 ? start : orange, b = p < 0.65 ? orange : red
        let t = p < 0.65 ? p / 0.65 : (p - 0.65) / 0.35
        return RGBColor(a.red + (b.red - a.red) * t,a.green + (b.green - a.green) * t,a.blue + (b.blue - a.blue) * t)
    }
}
