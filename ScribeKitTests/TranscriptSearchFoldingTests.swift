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
}
