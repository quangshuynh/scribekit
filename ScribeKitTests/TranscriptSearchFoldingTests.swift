//
//  TranscriptSearchFoldingTests.swift
//  ScribeKitTests
//

import Foundation
import Testing
@testable import ScribeKit

/// Text outside ASCII reduced to the bytes search compares: one composed,
/// case-folded scalar per character, and nothing at all for a character
/// whose folding that cannot express.
@Suite("Transcript search folding")
struct TranscriptSearchFoldingTests {

    /// The key bytes of some text, from a folding that has seen nothing yet.
    private func keys(_ text: String) -> [UInt8]? {
        var folding = TranscriptSearchFolding()
        return folding.keys(of: text)
    }

    @Test("Each accented character becomes the one scalar its case folding composes to")
    func accentedTextFoldsToComposedLowerCase() {
        #expect(keys("Réunion d’ÉQUIPE à Côté, Œuvre Ÿ")
                == Array("réunion d’équipe à côté, œuvre ÿ".utf8))
    }

    @Test("A decomposed accent folds exactly as the composed one does")
    func decomposedAccentsFoldAsComposedOnes() {
        #expect(keys("E\u{301}TE\u{301}") == Array("été".utf8))
        #expect(keys("ze\u{301}phyr") == keys("ZÉPHYR"))
    }

    @Test("Letters that differ only by case fold together, Greek final sigma included")
    func casesFoldTogether() {
        #expect(keys("ΣΊΣΥΦΟΣ") == keys("σίσυφος"))
        #expect(keys("РАЗВЁРТЫВАНИЕ") == keys("развёртывание"))
    }

    @Test("Text with no case is its own key",
          arguments: ["日本語", "한국어", "ひらがな", "😀", "d’", "-"])
    func caselessTextIsItsOwnKey(text: String) {
        #expect(keys(text) == Array(text.utf8))
    }

    @Test("A character whose case folding is more than one character has no key",
          arguments: ["Straße", "ẞ", "ﬁn", "İstanbul", "ŉ", "ᾳ"])
    func expandingFoldsHaveNoKey(text: String) {
        #expect(keys(text) == nil)
    }

    @Test("A character Foundation folds differently from the standard library's case data has no key",
          arguments: ["\u{1C80}", "\u{13A0}", "\u{AB70}"])
    func disputedFoldsHaveNoKey(text: String) {
        #expect(keys(text) == nil)
    }

    @Test("A character that composes to no single scalar has no key",
          arguments: ["q\u{303}", "\u{10435}\u{300}", "👍🏽", "🇫🇷", "❤️", "a\r\nb", "\u{301}e"])
    func uncomposableCharactersHaveNoKey(text: String) {
        #expect(keys(text) == nil)
    }

    @Test("A folding that has met a scalar before gives the same keys as a new one")
    func remembersWhatItLearned() {
        var folding = TranscriptSearchFolding()
        let texts = ["Été à Côté", "ÉTÉ", "Straße", "côté", "e\u{301}te\u{301}"]
        for text in texts + texts {
            #expect(folding.keys(of: text) == keys(text))
        }
    }

    @Test("A key longer or shorter than its character still stands for exactly that character",
          arguments: [("Ⱥb", "ⱥb"), ("x\u{212A}m", "xkm"), ("\u{212B}ngström", "ångström"), ("ȾⱧ", "ⱦⱨ")])
    func keysOfAnotherLength(text: String, expected: String) {
        #expect(keys(text) == Array(expected.utf8))
    }

    @Test("A carriage return has a key, unless a line feed follows it")
    func carriageReturns() {
        #expect(keys("é\r") == Array("é\r".utf8))
        #expect(keys("é\rx\n") == Array("é\rx\n".utf8))
        #expect(keys("é\r\n") == nil)
    }

    @Test("A string Foundation bridged gets the keys a native one does")
    func bridgedStrings() {
        for text in ["Réunion d’ÉQUIPE", "Ⱥb", "Straße", "e\u{301}te\u{301}", "a\r\nb"] {
            let bridged = NSString(string: text) as String
            #expect(keys(bridged) == keys(text))
        }
    }

    @Test("Random text gets exactly the keys its characters have one at a time")
    func randomTextKeysAreItsCharactersKeys() {
        var generator = RandomText(seed: 0xF01D)
        var folding = TranscriptSearchFolding()
        var keyed = 0
        for _ in 0..<20_000 {
            let text = generator.text(elements: generator.next(12))
            var expected: [UInt8]? = []
            for character in text {
                guard let key = TranscriptSearchFolding.key(of: character) else {
                    expected = nil
                    break
                }
                expected?.append(contentsOf: key.utf8)
            }
            let actual = folding.keys(of: text)
            if actual != expected { Issue.record("\(RandomText.scalars(text)): \(String(describing: actual))") }
            keyed += expected == nil ? 0 : 1
        }
        #expect(keyed > 2_000, "enough of the texts had keys to compare")
    }
}
