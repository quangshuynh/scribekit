//
//  SerialTurns.swift
//  ScribeKit
//

/// Runs pieces of asynchronous work one at a time, in the order they asked.
///
/// Work on the main actor still interleaves at every `await`. Two writes to a
/// meeting's derived sidecar started a moment apart would both read the
/// revision on disk before either had written, and the second would then be
/// refused as if something else had changed the file. Taking a turn makes the
/// second wait until the first has finished, so it starts from what the first
/// wrote.
///
/// Turns are handed over in the order they were asked for. A turn is held for
/// the whole of its work, suspensions included, and handed straight to the
/// next one waiting when it ends.
final class SerialTurns {

    /// Whether a turn is being taken now.
    private(set) var isTaken = false

    /// The turns waiting, oldest first.
    private var waiting: [CheckedContinuation<Void, Never>] = []

    /// Creates an empty queue of turns.
    init() {}

    /// Runs work once every turn asked for before it has ended.
    ///
    /// - Parameter work: The work, which holds the turn until it returns.
    /// - Returns: Whatever `work` returns.
    func run<T>(_ work: () async -> T) async -> T {
        if isTaken {
            await withCheckedContinuation { waiting.append($0) }
        } else {
            isTaken = true
        }
        defer {
            if waiting.isEmpty {
                isTaken = false
            } else {
                waiting.removeFirst().resume()
            }
        }
        return await work()
    }
}
