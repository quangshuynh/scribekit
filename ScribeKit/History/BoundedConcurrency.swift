//
//  BoundedConcurrency.swift
//  ScribeKit
//

import Foundation

/// Runs independent pieces of work on a bounded number of concurrent tasks,
/// off the main actor, and hands their results back in the order of the input.
///
/// History's load, its index and its search each do the same thing to every
/// meeting in the save folder, one meeting at a time, and measuring them showed
/// the time going on work for the processor — parsing Markdown, folding text,
/// comparing it — rather than on waiting for the disk. This spreads that work
/// over the processor's cores without changing what it produces: results come
/// back in input order, whichever task finishes first, so a caller assembles
/// exactly what it would have assembled doing the work one item at a time.
///
/// The width is bounded, never a task per item at once: at most one task per
/// active processor, and never more than ``maximumWidth``.
nonisolated enum BoundedConcurrency {

    /// The most tasks run at once, however many processors there are.
    static let maximumWidth = 8

    /// How many tasks run at once on this Mac: one per active processor, at
    /// most ``maximumWidth``.
    static var defaultWidth: Int {
        max(1, min(ProcessInfo.processInfo.activeProcessorCount, maximumWidth))
    }

    /// Transforms every element, at most `width` at a time, and returns the
    /// results in the order of `elements`.
    ///
    /// Cancelling the calling task cancels the work still running; a
    /// transform that checks `Task.isCancelled` can stop early, and what it
    /// returns is still placed in order. Callers that care whether the work
    /// finished check for cancellation afterwards.
    ///
    /// - Parameters:
    ///   - elements: The work, one element per piece.
    ///   - width: How many pieces run at once. One runs them in order on the
    ///     calling task.
    ///   - transform: The work for one element. Called from several tasks at
    ///     once, so it must not share mutable state.
    /// - Returns: One result per element, in the order of `elements`.
    @concurrent
    static func map<Element: Sendable, Output: Sendable>(
        _ elements: [Element],
        width: Int = defaultWidth,
        _ transform: @escaping @Sendable (Element) -> Output
    ) async -> [Output] {
        guard elements.count > 1, width > 1 else { return elements.map(transform) }

        return await withTaskGroup(of: (Int, Output).self) { group in
            var outputs = [Output?](repeating: nil, count: elements.count)
            var next = 0

            func startNext() {
                let position = next
                let element = elements[position]
                next += 1
                group.addTask { (position, transform(element)) }
            }

            for _ in 0..<min(width, elements.count) { startNext() }
            while let (position, output) = await group.next() {
                outputs[position] = output
                if next < elements.count { startNext() }
            }
            return outputs.map { $0! }
        }
    }

    /// Splits elements into contiguous runs for ``map(_:width:_:)``, so that
    /// small pieces of work are not each given a task of their own.
    ///
    /// - Parameters:
    ///   - elements: The elements to split.
    ///   - count: How many runs to aim for. There are never more runs than
    ///     elements, and never an empty one.
    /// - Returns: The runs, in order; joined, they are `elements`.
    static func chunks<Element>(of elements: [Element], count: Int) -> [ArraySlice<Element>] {
        guard !elements.isEmpty else { return [] }
        let runs = max(1, min(count, elements.count))
        let size = (elements.count + runs - 1) / runs
        return stride(from: 0, to: elements.count, by: size).map {
            elements[$0..<min($0 + size, elements.count)]
        }
    }
}
