import Foundation

public enum NoteCompletionFilter: String, CaseIterable {
    case all, incomplete, completed
    public var title: String {
        switch self { case .all: return "全部状态"; case .incomplete: return "未完成"; case .completed: return "已完成" }
    }
    public func matches(_ entry: NoteEntry) -> Bool {
        self == .all || entry.isCompleted == (self == .completed)
    }
}

public struct NoteQuery: Equatable {
    public var range: NoteDateRange
    public var tagID: UUID?
    public var text: String
    public var completion: NoteCompletionFilter
    public init(range: NoteDateRange,tagID: UUID? = nil,text: String = "",completion: NoteCompletionFilter = .all) {
        self.range = range; self.tagID = tagID; self.text = text; self.completion = completion
    }
    public var terms: [String] { text.split(whereSeparator:\.isWhitespace).map(String.init) }
    public var hasContentFilters: Bool { completion != .all || text.contains { !$0.isWhitespace } }
    public func entries(in document: NoteDocument,preserving editingID: UUID? = nil,preservingIDs: Set<UUID> = []) -> [NoteEntry] {
        results(in:document,preserving:editingID,preservingIDs:preservingIDs).displayed
    }
    public func results(in document: NoteDocument,preserving editingID: UUID? = nil,preservingIDs: Set<UUID> = [])
        -> (displayed: [NoteEntry], matchingIDs: Set<UUID>) {
        let words = terms
        var matchingIDs: Set<UUID> = []
        let displayed = document.entries.filter { entry in
            guard matchesScope(entry) else { return false }
            let matchesCompletion = completion.matches(entry)
            guard matchesCompletion || entry.id == editingID || preservingIDs.contains(entry.id) else { return false }
            let matchesText = containsTerms(words,in:entry)
            if matchesCompletion && matchesText { matchingIDs.insert(entry.id); return true }
            // A retained editor or completion animation is visible until it can safely leave the list.
            return entry.id == editingID || (preservingIDs.contains(entry.id) && matchesText)
        }
        return (NoteDocument.orderedForDisplay(displayed),matchingIDs)
    }

    public func matchingIDs(in document: NoteDocument,limitedTo candidates: Set<UUID>? = nil) -> Set<UUID> {
        if candidates?.isEmpty == true { return [] }
        let words = terms
        var ids: Set<UUID> = []
        for entry in document.entries {
            guard candidates?.contains(entry.id) ?? true, matchesScope(entry), completion.matches(entry),
                  containsTerms(words,in:entry) else { continue }
            ids.insert(entry.id)
        }
        return ids
    }

    /// The export sheet can expand its dates and tags. An explicit selection stays within the original query.
    public func exportSource(in document: NoteDocument,selectedIDs: Set<UUID>? = nil) -> NoteDocument {
        let words = terms
        var source = document.cleaned()
        source.entries.removeAll { entry in
            if let selectedIDs {
                guard selectedIDs.contains(entry.id), matchesScope(entry) else { return true }
            }
            return !completion.matches(entry) || !containsTerms(words,in:entry)
        }
        return source
    }

    private func matchesScope(_ entry: NoteEntry) -> Bool {
        range.contains(entry.date) && (tagID.map(entry.tagIDs.contains) ?? true)
    }

    private func containsTerms(_ words: [String],in entry: NoteEntry) -> Bool {
        words.allSatisfy { entry.text.localizedStandardContains($0) }
    }
}
