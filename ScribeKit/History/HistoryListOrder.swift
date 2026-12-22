//
//  HistoryListOrder.swift
//  ScribeKit
//

import Foundation

/// How History orders the meetings it lists when nothing is being searched
/// for.
///
/// A search lists its results by how well they match, and that ranking is
/// never overridden: a sort order applies to browsing the save folder, not to
/// answering a query.
nonisolated enum HistorySortOrder: String, CaseIterable, Identifiable, Sendable {

    /// The most recent meeting first. The order History has always used.
    case newestFirst

    /// The earliest meeting first.
    case oldestFirst

    /// Alphabetically by the name the meeting is listed under.
    case title

    /// The meeting that ran longest first.
    case longestFirst

    var id: String { rawValue }

    /// The order's name, as the Sort menu shows it.
    var displayName: String {
        switch self {
        case .newestFirst: "Newest First"
        case .oldestFirst: "Oldest First"
        case .title: "Title"
        case .longestFirst: "Longest First"
        }
    }
}

/// Arranges an unsearched listing.
nonisolated enum HistoryListOrder {

    /// Orders a listing: pinned meetings first, then everything in the chosen
    /// order.
    ///
    /// Every comparison ends on the meeting's folder path, so two meetings
    /// that tie on everything else still have one order, the same on every
    /// launch. A meeting with no recorded length sorts after every meeting
    /// with one under ``HistorySortOrder/longestFirst``, rather than being
    /// given a length it does not have.
    ///
    /// - Parameters:
    ///   - results: The meetings to list, as an empty query produced them.
    ///   - order: The order the user chose.
    /// - Returns: The same meetings, rearranged.
    static func arranged(_ results: [HistorySearchResult], by order: HistorySortOrder) -> [HistorySearchResult] {
        results.sorted { lhs, rhs in
            let left = lhs.session
            let right = rhs.session
            if left.labels.isPinned != right.labels.isPinned { return left.labels.isPinned }
            if let decided = isOrderedBefore(left, right, by: order) { return decided }
            return left.directory.path < right.directory.path
        }
    }

    /// Compares two meetings under one order.
    ///
    /// - Returns: Whether `lhs` comes first, or `nil` when they tie and the
    ///   path must decide.
    private static func isOrderedBefore(
        _ lhs: HistorySession,
        _ rhs: HistorySession,
        by order: HistorySortOrder
    ) -> Bool? {
        switch order {
        case .newestFirst:
            return newer(lhs, rhs)
        case .oldestFirst:
            guard lhs.sortDate != rhs.sortDate else { return nil }
            return lhs.sortDate < rhs.sortDate
        case .title:
            switch lhs.displayTitle.localizedStandardCompare(rhs.displayTitle) {
            case .orderedAscending: return true
            case .orderedDescending: return false
            case .orderedSame: return newer(lhs, rhs)
            }
        case .longestFirst:
            if let left = lhs.duration, let right = rhs.duration, left != right { return left > right }
            if (lhs.duration == nil) != (rhs.duration == nil) { return lhs.duration != nil }
            return newer(lhs, rhs)
        }
    }

    /// The newer of two meetings first, or `nil` when they started together.
    private static func newer(_ lhs: HistorySession, _ rhs: HistorySession) -> Bool? {
        guard lhs.sortDate != rhs.sortDate else { return nil }
        return lhs.sortDate > rhs.sortDate
    }
}
