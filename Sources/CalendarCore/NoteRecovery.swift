import Foundation

/// A preview is computed once from the chosen file and an immutable local snapshot.
public struct NoteRecovery {
    public let local: NoteDocument
    public let merged: NoteDocument
    public let existingEntries: Int
    public let conflictingEntries: Int
    public let ignoredDrafts: Int
    public var addedEntries: Int { merged.entries.count - local.entries.count }
    public var addedTags: Int { merged.tags.count - local.tags.count }
    public var hasChanges: Bool { addedEntries > 0 || addedTags > 0 }

    public init(backup: Data, local: NoteDocument) throws {
        try local.validate()
        let incoming = try NoteDocument.decode(backup)
        let formatter = CalendarEngine().formatter("yyyy-MM-dd")
        for key in Set(incoming.entries.map(\.date)) {
            guard key.utf8.count == 10, let date = formatter.date(from:key),
                  formatter.string(from:date) == key else { throw CocoaError(.fileReadCorruptFile) }
        }

        var result = local
        let localTagIDs = Set(local.tags.map(\.id))
        var names = Dictionary(local.tags.map { ($0.name,$0.id) },uniquingKeysWith:{ first,_ in first })
        var redirected: [UUID:UUID] = [:]
        for tag in incoming.tags where !localTagIDs.contains(tag.id) {
            guard !tag.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {
                throw CocoaError(.fileReadCorruptFile)
            }
            // Separate installations create their own IDs for the same default categories.
            if let existing = names[tag.name] {
                redirected[tag.id] = existing
            } else {
                result.tags.append(tag)
                names[tag.name] = tag.id
            }
        }

        let originals = Dictionary(uniqueKeysWithValues:local.entries.map { ($0.id,$0) })
        var skipped = 0, conflicts = 0, drafts = 0
        for var entry in incoming.entries {
            if NoteDocument.isEmptyDraft(entry) { drafts += 1; continue }
            var seen: Set<UUID> = []
            entry.tagIDs = entry.tagIDs.map { redirected[$0] ?? $0 }.filter { seen.insert($0).inserted }
            if let original = originals[entry.id] {
                skipped += 1
                // JSON timestamps have second precision. Compare user content independently of timestamps.
                entry.createdAt = original.createdAt
                entry.updatedAt = original.updatedAt
                if entry != original { conflicts += 1 }
            } else {
                result.entries.append(entry)
            }
        }
        try result.validate()
        self.local = local
        merged = result
        existingEntries = skipped
        conflictingEntries = conflicts
        ignoredDrafts = drafts
    }
}
