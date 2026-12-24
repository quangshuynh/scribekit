//
//  TranscriptByteSearchTests.swift
//  ScribeKitTests
//

import Testing
@testable import ScribeKit

@Suite("Transcript byte search")
struct TranscriptByteSearchTests {

    @Test("Finding bytes agrees with comparing them position by position, wherever the search starts")
    func byteSearchAgreesWithAPositionByPositionSearch() {
        /// The comparison the byte search replaced.
        func reference(_ needle: [UInt8], _ haystack: [UInt8], _ start: Int) -> Int? {
            guard !needle.isEmpty, haystack.count >= needle.count else { return nil }
            var index = max(0, start)
            while index <= haystack.count - needle.count {
                if Array(haystack[index..<index + needle.count]) == needle { return index }
                index += 1
            }
            return nil
        }

        var state: UInt64 = 0x2545_F491_4F6C_DD1D
        func next(_ bound: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 33) % UInt64(bound))
        }
        let alphabet = Array("ab ".utf8)
        for _ in 0..<20_000 {
            let haystack = (0..<next(40)).map { _ in alphabet[next(alphabet.count)] }
            let needle = (0..<next(5)).map { _ in alphabet[next(alphabet.count)] }
            let start = next(haystack.count + 6) - 3
            #expect(
                TranscriptSearchIndex.firstOccurrence(of: needle, in: haystack, from: start)
                    == reference(needle, haystack, start),
                "needle \(needle), haystack \(haystack), from \(start)"
            )
        }
    }
}
