//
//  SerialTurnsTests.swift
//  ScribeKitTests
//

import Foundation
import Testing
@testable import ScribeKit

@MainActor
@Suite("Serial turns")
struct SerialTurnsTests {

    /// What the turns did, in order.
    private final class Log {
        var entries: [String] = []
    }

    /// One turn's work: it records its start, suspends twice, and records
    /// its end.
    private func work(_ name: String, in turns: SerialTurns, logging log: Log) async {
        await turns.run {
            log.entries.append("\(name) starts")
            await Task.yield()
            await Task.yield()
            log.entries.append("\(name) ends")
        }
    }

    @Test("Turns run one at a time, in the order they were asked for, across suspensions")
    func turnsDoNotOverlap() async {
        let turns = SerialTurns()
        let log = Log()

        async let first: Void = work("first", in: turns, logging: log)
        async let second: Void = work("second", in: turns, logging: log)
        async let third: Void = work("third", in: turns, logging: log)
        _ = await (first, second, third)

        #expect(log.entries.count == 6)
        for pair in stride(from: 0, to: log.entries.count, by: 2) {
            let name = log.entries[pair].replacingOccurrences(of: " starts", with: "")
            #expect(log.entries[pair + 1] == "\(name) ends", "a turn ran inside another")
        }
        #expect(!turns.isTaken)
    }

    @Test("A turn's result is handed back, and the next turn starts once it has")
    func resultsComeBack() async {
        let turns = SerialTurns()
        let value = await turns.run { 42 }
        #expect(value == 42)
        #expect(!turns.isTaken)
        #expect(await turns.run { "again" } == "again")
    }
}
