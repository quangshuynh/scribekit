//
//  TranscriptSearchFolding.swift
//  ScribeKit
//

import Foundation

/// Text outside ASCII reduced to bytes that History's search can compare,
/// with exactly the answers `String.range(of:options:)` gives.
///
/// Case-insensitive `String.range(of:options:)` compares one character at a
/// time. Two characters match when they are canonically equivalent, or when
/// their case foldings are. When each folding is a single character, that
/// comes down to one question: are the foldings canonically equivalent? For
/// nearly every character in use, the folding composes to one Unicode scalar.
/// That covers every accented Latin letter, Greek, Cyrillic, CJK, Hangul and
/// kana. That scalar is the character's *key*, and two such characters match
/// exactly when their keys are equal.
///
/// Text in which every character has a key can therefore be matched by
/// comparing the UTF-8 bytes of its keys. A position in those bytes becomes a
/// character offset by counting the scalars before it, one per character.
///
/// A character has a key only where that is provably the same answer:
///
/// - **Its case folding is one character.** `ß` folds to `ss`, a ligature to
///   its letters, and `İ` to `i` with a combining dot.
///   `String.range(of:options:)` matches those by expanding them, which one
///   scalar per character cannot express.
/// - **Foundation's folding and the standard library's case data agree on
///   it.** They disagree on a few letters, such as the Cyrillic `ᲀ` and
///   Cherokee. The folding `String.range(of:options:)` itself uses is not
///   public, so those letters have no key rather than a guessed one.
/// - **It and its folding each compose to one scalar, by Swift's own
///   canonical equivalence.** Foundation's composition is not trusted on its
///   own: it composes some supplementary letters followed by a mark into an
///   unrelated character.
/// - **It does not begin with a combining mark.**
///
/// Text with any character that has no key is not reduced at all. Search
/// compares it through `String.range(of:options:)`, as it always did, so the
/// answer never depends on which way it was found.
///
/// A value, not a shared table. Each folding remembers what it has learned
/// about the scalars it has met, so an index built on several tasks gives
/// each task its own.
nonisolated struct TranscriptSearchFolding {

    /// What one scalar outside ASCII contributes.
    private enum Contribution {
        /// It is a character of its own beside any other such scalar, and
        /// this is its key.
        case key(Unicode.Scalar)

        /// It is a character of its own, and it has no key.
        case noKey

        /// It can join a neighbour in one character — a combining mark, a
        /// regional indicator, a Hangul jamo — so the text must be read one
        /// character at a time.
        case joins
    }

    /// Why reading text where it lies stopped before its end.
    private enum Stop {
        /// A character has no key.
        case noKey

        /// A scalar can join a neighbour, so the text must be read one
        /// character at a time.
        case joins

        /// The text must be read one scalar at a time, into a buffer of its
        /// own: a key is longer or shorter than the scalar it stands for.
        case byScalar
    }

    /// The scalars outside ASCII met so far.
    private var known: [Unicode.Scalar: Contribution] = [:]

    /// Creates a folding that has met nothing yet.
    init() {}

    /// The bytes search compares for some text.
    ///
    /// Each character contributes the UTF-8 of its key, so there is exactly
    /// one scalar per character. ASCII letters are lowered, and every other
    /// ASCII character, a tab or a line break included, is kept as it is,
    /// because `String.range(of:options:)` keeps it.
    ///
    /// Text made only of scalars that stand alone is read where it lies: its
    /// UTF-8 is copied once, each ASCII letter lowered and each other scalar
    /// overwritten by its key, which nearly always has the same length. Text
    /// whose keys change its length, or whose storage is not contiguous, is
    /// read one scalar at a time instead. Text with a combining mark or
    /// another joining scalar is read one character at a time. All three give
    /// the same keys.
    ///
    /// - Parameter text: The text to fold.
    /// - Returns: The key bytes, or `nil` when some character has no key.
    mutating func keys(of text: String) -> [UInt8]? {
        var stop: Stop?
        let read = text.utf8.withContiguousStorageIfAvailable { keysInPlace(of: $0, stop: &stop) }
        switch stop {
        case nil:
            if let read { return read }
        case .noKey?:
            return nil
        case .joins?:
            return Self.keysByCharacter(of: text)
        case .byScalar?:
            break
        }
        return keysByScalar(of: text)
    }

    /// Text read where it lies.
    ///
    /// - Parameters:
    ///   - utf8: The text's UTF-8, which Swift has already validated.
    ///   - stop: Set when the reading cannot finish here, and why.
    /// - Returns: The key bytes, or nothing to keep when `stop` is set.
    private mutating func keysInPlace(of utf8: UnsafeBufferPointer<UInt8>, stop: inout Stop?) -> [UInt8] {
        var bytes = Array(utf8)
        var index = 0
        while index < utf8.count {
            let byte = utf8[index]
            if byte < 0x80 {
                if byte &- UInt8(ascii: "A") < 26 {
                    bytes[index] = byte | 0x20
                } else if byte == UInt8(ascii: "\r"), index + 1 < utf8.count, utf8[index + 1] == UInt8(ascii: "\n") {
                    // A carriage return and a line feed are one character,
                    // which has no key.
                    stop = .noKey
                    return []
                }
                index += 1
                continue
            }
            let length = byte < 0xE0 ? 2 : byte < 0xF0 ? 3 : 4
            var value = UInt32(byte & (0xFF >> (length + 1)))
            for offset in 1..<length { value = value << 6 | UInt32(utf8[index + offset] & 0x3F) }
            guard let scalar = Unicode.Scalar(value) else {
                // A string's UTF-8 is valid, so this never happens; were it
                // to, reading one scalar at a time decides.
                stop = .byScalar
                return []
            }
            switch contribution(of: scalar) {
            case .key(let key):
                guard key.utf8.count == length else {
                    stop = .byScalar
                    return []
                }
                for (offset, unit) in key.utf8.enumerated() { bytes[index + offset] = unit }
            case .noKey:
                stop = .noKey
                return []
            case .joins:
                stop = .joins
                return []
            }
            index += length
        }
        return bytes
    }

    /// Text read one scalar at a time, into a buffer of its own.
    private mutating func keysByScalar(of text: String) -> [UInt8]? {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(text.utf8.count)
        var afterCarriageReturn = false
        for scalar in text.unicodeScalars {
            if scalar.isASCII {
                // A carriage return and a line feed are one character, which
                // has no key.
                if afterCarriageReturn, scalar == "\n" { return nil }
                afterCarriageReturn = scalar == "\r"
                bytes.append(Self.lowered(UInt8(truncatingIfNeeded: scalar.value)))
                continue
            }
            afterCarriageReturn = false
            switch contribution(of: scalar) {
            case .key(let key): bytes.append(contentsOf: key.utf8)
            case .noKey: return nil
            case .joins: return Self.keysByCharacter(of: text)
            }
        }
        return bytes
    }

    /// One character's key.
    ///
    /// - Parameter character: The character.
    /// - Returns: The one scalar its case folding composes to, or `nil` when
    ///   matching it on that scalar could give a different answer from
    ///   `String.range(of:options:)`.
    static func key(of character: Character) -> Unicode.Scalar? {
        let scalars = character.unicodeScalars
        guard let first = scalars.first else { return nil }
        if character.isASCII {
            guard let only = onlyScalar(of: scalars) else { return nil }
            return Unicode.Scalar(lowered(UInt8(truncatingIfNeeded: only.value)))
        }
        guard !first.properties.isGraphemeExtend,
              let composed = composedScalar(of: String(character)),
              let folded = caseFolding(of: composed)
        else { return nil }
        return composedScalar(of: folded)
    }

    /// What a scalar contributes, learned once.
    private mutating func contribution(of scalar: Unicode.Scalar) -> Contribution {
        if let contribution = known[scalar] { return contribution }
        let contribution: Contribution = if !Self.standsAlone(scalar) {
            .joins
        } else if let key = Self.key(of: Character(scalar)) {
            .key(key)
        } else {
            .noKey
        }
        known[scalar] = contribution
        return contribution
    }

    /// Text read one character at a time.
    private static func keysByCharacter(of text: String) -> [UInt8]? {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(text.utf8.count)
        for character in text {
            guard let key = key(of: character) else { return nil }
            bytes.append(contentsOf: key.utf8)
        }
        return bytes
    }

    /// A scalar's case folding, where Foundation and the standard library
    /// agree on it.
    ///
    /// Agreement means one of two things. Foundation leaves the scalar as it
    /// is and the standard library says case folding does not change it. Or
    /// Foundation's folding is the scalar upper-cased and then lower-cased,
    /// and the standard library says case folding does change it.
    ///
    /// - Parameter scalar: The scalar.
    /// - Returns: Its folding, or `nil` when the two disagree.
    private static func caseFolding(of scalar: Unicode.Scalar) -> String? {
        let text = String(scalar)
        let folded = text.folding(options: [.caseInsensitive], locale: nil)
        if folded == text { return scalar.properties.changesWhenCaseFolded ? nil : folded }
        guard scalar.properties.changesWhenCaseFolded, folded == text.uppercased().lowercased() else { return nil }
        return folded
    }

    /// The one scalar canonically equivalent to some text, when there is one.
    ///
    /// The scalar must also be its own composed form, so that every way of
    /// writing the same text has the same answer. Foundation proposes the
    /// composition, and Swift's own canonical equivalence confirms it.
    ///
    /// - Parameter text: The text, at most a character or two.
    /// - Returns: The scalar, or `nil` when no single scalar is equivalent.
    private static func composedScalar(of text: String) -> Unicode.Scalar? {
        if let only = onlyScalar(of: text.unicodeScalars), !only.properties.isFullCompositionExclusion {
            return only
        }
        let composed = text.precomposedStringWithCanonicalMapping
        guard let only = onlyScalar(of: composed.unicodeScalars),
              !only.properties.isFullCompositionExclusion,
              composed == text
        else { return nil }
        return only
    }

    /// The only scalar of a sequence, or `nil` when it has more or none.
    private static func onlyScalar(of scalars: some Collection<Unicode.Scalar>) -> Unicode.Scalar? {
        guard let first = scalars.first, scalars.index(after: scalars.startIndex) == scalars.endIndex else {
            return nil
        }
        return first
    }

    /// Whether a scalar is a character of its own next to any scalar that
    /// is also one.
    ///
    /// A scalar that extends the character before it fails the first test. A
    /// scalar that begins one with the character after it fails the second.
    /// A scalar that joins its own kind, a regional indicator or a Hangul
    /// jamo, fails the third. No rule of grapheme segmentation joins two
    /// scalars that pass all three, except a carriage return and a line feed,
    /// which ``keys(of:)`` handles.
    ///
    /// - Parameter scalar: A scalar outside ASCII.
    private static func standsAlone(_ scalar: Unicode.Scalar) -> Bool {
        let letter: Unicode.Scalar = "a"
        return characterCount(letter, scalar) == 2
            && characterCount(scalar, letter) == 2
            && characterCount(scalar, scalar) == 2
    }

    /// How many characters two scalars make.
    private static func characterCount(_ first: Unicode.Scalar, _ second: Unicode.Scalar) -> Int {
        var scalars = String.UnicodeScalarView()
        scalars.append(first)
        scalars.append(second)
        return String(scalars).count
    }

    /// An ASCII byte with `A`–`Z` lowered.
    private static func lowered(_ byte: UInt8) -> UInt8 {
        (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(byte) ? byte + 32 : byte
    }
}
