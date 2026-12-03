import Foundation

/// Everything that happens between pressing the activation shortcut and the
/// click: the query, the label prefix, and which target is focused.
///
/// Kept free of AppKit so it can be tested.
public struct ClickSession {
    public private(set) var targets: [Target]
    public private(set) var query = ""
    public private(set) var labelPrefix = ""
    public private(set) var selection = 0
    /// Label mode is the default: letters type labels. `/` switches to search,
    /// where letters type the query and `⇧`+letters still type labels.
    public private(set) var isSearching = false

    /// Queries that mean "show me everything", for when you just want to look.
    public static let wildcardQueries: Set<String> = ["*", ";"]

    public init(targets: [Target]) {
        self.targets = targets
    }

    // MARK: - Derived state

    public var isLabelTyping: Bool { !labelPrefix.isEmpty }

    /// Target IDs that should get a visible label.
    public var visibleTargets: [Target] {
        var list = matches
        if !labelPrefix.isEmpty {
            list = list.filter { $0.label.hasPrefix(labelPrefix) }
        }
        return list
    }

    /// Search matches, best first. Wildcards and an empty query match all.
    public var matches: [Target] {
        let normalized = Search.normalize(query)
        guard !normalized.isEmpty, !Self.wildcardQueries.contains(normalized) else { return targets }
        let scored = targets.compactMap { target -> (Target, Int)? in
            guard let score = Search.score(query: normalized, target: target) else { return nil }
            return (target, score)
        }
        return scored.sorted { $0.1 > $1.1 }.map(\.0)
    }

    public var focused: Target? {
        let list = visibleTargets
        guard !list.isEmpty else { return nil }
        return list[min(selection, list.count - 1)]
    }

    /// The single target a Return press would click.
    public var clickTarget: Target? {
        guard !query.isEmpty || isLabelTyping else { return focused }
        return focused
    }

    public var isExactLabelMatch: Bool {
        guard !labelPrefix.isEmpty else { return false }
        return visibleTargets.contains { $0.label == labelPrefix }
    }

    // MARK: - Inputs

    public mutating func appendToQuery(_ text: String) {
        query += text
        selection = 0
    }

    public mutating func deleteBackward() {
        if !labelPrefix.isEmpty {
            labelPrefix.removeLast()
        } else if !query.isEmpty {
            query.removeLast()
        } else if isSearching {
            isSearching = false
        }
        selection = 0
    }

    public mutating func beginSearch() {
        isSearching = true
        labelPrefix = ""
        selection = 0
    }

    /// Leave search and go back to label mode with every label showing.
    public mutating func endSearch() {
        isSearching = false
        query = ""
        labelPrefix = ""
        selection = 0
    }

    public mutating func appendToLabel(_ character: Character) {
        labelPrefix.append(character)
        selection = 0
    }

    public mutating func clearLabel() {
        labelPrefix = ""
        selection = 0
    }

    public mutating func moveSelection(by delta: Int) {
        let count = visibleTargets.count
        guard count > 0 else { return }
        selection = ((selection + delta) % count + count) % count
    }

    public mutating func focus(_ target: Target) {
        if let index = visibleTargets.firstIndex(where: { $0.id == target.id }) {
            selection = index
        }
    }

    public var isQuerying: Bool { !query.isEmpty }
}

public enum Search {
    public static func normalize(_ text: String) -> String {
        text.lowercased().filter { !$0.isWhitespace }
    }

    /// Higher is better; nil means no match.
    public static func score(query: String, target: Target) -> Int? {
        var best: Int?
        for key in target.searchKeys {
            if let score = score(query: query, in: key) {
                best = max(best ?? Int.min, score)
            }
        }
        return best
    }

    static func score(query: String, in candidate: String) -> Int? {
        let haystack = Array(normalize(candidate))
        let needle = Array(normalize(query))
        guard !needle.isEmpty, !haystack.isEmpty else { return nil }

        if haystack == needle { return 1000 }
        if haystack.starts(with: needle) { return 900 - min(99, haystack.count - needle.count) }
        let text = String(haystack)
        if let range = text.range(of: String(needle)) {
            let offset = text.distance(from: text.startIndex, to: range.lowerBound)
            return 800 - min(99, offset)
        }
        // Subsequence match, preferring matches that start on word boundaries.
        var index = 0
        var gaps = 0
        var boundaryBonus = 0
        var previousWasBoundary = true
        for (position, character) in haystack.enumerated() {
            guard index < needle.count else { break }
            if character == needle[index] {
                if previousWasBoundary { boundaryBonus += 8 }
                if position > 0, haystack[position - 1].isWhitespace || haystack[position - 1] == "-" || haystack[position - 1] == "_" {
                    boundaryBonus += 8
                }
                index += 1
            } else if index > 0 {
                gaps += 1
            }
            previousWasBoundary = character.isWhitespace || "-_/".contains(character)
        }
        guard index == needle.count else { return nil }
        return 500 + boundaryBonus - min(200, gaps)
    }
}
