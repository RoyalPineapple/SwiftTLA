// The algorithm finds the lexicographically least rotation of a circular sequence.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/LeastCircularSubstring/LeastCircularSubstring.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("MCLeastCircularSubstring") @TLAModel
package struct LeastCircularSubstringModel {
    @TLAName("CharSetSize") package let alphabetSize: Int
    @TLAName("MaxStringLength") package let maximumLength: Int

    @TLAName("b") private(set) package var input: [Int: Int]
    @TLAName("n") private(set) package var length: Int
    @TLAName("f") private(set) package var failureLinks: TotalMap<Int, Int>
    @TLAName("i") private(set) package var matched = -1
    @TLAName("j") private(set) package var cursor = 1
    @TLAName("k") private(set) package var bestStart = 0

    init(alphabetSize: Int, maximumLength: Int) {
        self.alphabetSize = alphabetSize
        self.maximumLength = maximumLength
        input = #anyOf(ZSequences.words(over: 0..<alphabetSize, maximumLength: maximumLength))
        length = input.count
        failureLinks = TotalMap(keys: 0...(length * 2), repeating: -1)
    }

    @TLAName("LeastCircularSubstring") @Process
    private static func search() async throws {
        while try await checkCursor() {
            try await readFailureLink()
            while try await compareAfterMatch() {
                if try await compareRotations() {
                    try await shiftCandidate()
                }
                try await followFailureLink()
            }
            if try await compareFirstCharacter() {
                if try await compareStarts() {
                    try await replaceCandidate()
                }
                try await clearFailureLink()
            } else {
                try await extendMatch()
            }
            try await advanceCursor()
        }
    }

    // An empty input exits at L3 before either comparison evaluates an index.
    private var currentCharacter: Int { Self.character(at: cursor % length, of: input) }
    private var candidateCharacter: Int { Self.character(at: (bestStart + matched + 1) % length, of: input) }

    /// `b[index]` for an index of the word `b`. The word comes from the corpus `ZSequences.words`, whose words are
    /// dictionaries over `0..<n`, so `b` stays a dictionary and its value at `index` is read as the one value among
    /// its values that `b[index]` equals.
    static func character(at index: Int, of input: [Int: Int]) -> Int {
        #choose(from: Set(input.values)) { value in input[index] == value }
    }

    @TLAName("L3")
    @Step private func checkCursor() -> Bool { cursor < length * 2 }

    @TLAName("L5")
    @Step private mutating func readFailureLink() { matched = failureLinks[cursor - bestStart - 1] }

    @TLAName("L6")
    @Step private func compareAfterMatch() -> Bool { currentCharacter != candidateCharacter && matched != -1 }

    @TLAName("L7")
    @Step private func compareRotations() -> Bool { currentCharacter < candidateCharacter }

    @TLAName("L8")
    @Step private mutating func shiftCandidate() { bestStart = cursor - matched - 1 }

    @TLAName("L9")
    @Step private mutating func followFailureLink() { matched = failureLinks[matched] }

    @TLAName("L10")
    @Step private func compareFirstCharacter() -> Bool { currentCharacter != candidateCharacter && matched == -1 }

    @TLAName("L11")
    @Step private func compareStarts() -> Bool { currentCharacter < candidateCharacter }

    @TLAName("L12")
    @Step private mutating func replaceCandidate() { bestStart = cursor }

    @TLAName("L13")
    @Step private mutating func clearFailureLink() { failureLinks[cursor - bestStart] = -1 }

    @TLAName("L14")
    @Step private mutating func extendMatch() { failureLinks[cursor - bestStart] = matched + 1 }

    @TLAName("LVR")
    @Step private mutating func advanceCursor() { cursor += 1 }

    // Upstream `b \in Corpus`, written as its definition (a word of at most MaxStringLength letters of the alphabet),
    // so a check tests this word instead of building every word of the corpus for each state.
    @TLAName("TypeInvariant") @Invariant var validState: Bool {
        let positions = 0...(length * 2)
        return input.count <= maximumLength && Set(input.keys) == Set(0..<input.count)
            && input.values.allSatisfy { (0..<alphabetSize).contains($0) }
            && length == input.count
            && Set(failureLinks.keys) == Set(positions)
            && failureLinks.values.allSatisfy { $0 == -1 || positions.contains($0) }
            && (matched == -1 || positions.contains(matched))
            && (cursor == 1 || positions.contains(cursor))
            && (bestStart == 0 || input.keys.contains(bestStart))
    }

    @TLAName("Correctness") @Invariant var foundLeastRotation: Bool {
        // The configured corpus supplies the contiguous zero-based domain.
        let sequence = ZeroBasedSequence<Int>(uniqueKeysWithValues: input.keys.map { index in (index, Self.character(at: index, of: input)) })
        let candidate = ZeroBasedSequenceOperators.rotation(of: sequence, leftBy: bestStart)
        return position != .finished || input.keys.allSatisfy { shift in
            let other = ZeroBasedSequenceOperators.rotation(of: sequence, leftBy: shift)
            return ZeroBasedSequenceOperators.lexicographicallyPrecedesOrEquals(candidate, other)
                && (candidate != other || bestStart <= shift)
        }
    }
}

package enum LeastCircularSubstringChecks {
    package typealias Run = LeastCircularSubstringModel.Machine.ValidationScenario

    package static let small = run("Small", alphabetSize: 2, maximumLength: 6)
    package static let medium = run("Medium", alphabetSize: 3, maximumLength: 8)
    package static let scenarios = [small, medium]

    private static func run(_ name: String, alphabetSize: Int, maximumLength: Int) -> Run {
        .run(name, configuration: .init(alphabetSize: alphabetSize, maximumLength: maximumLength),
             checking: [.TypeInvariant, .Correctness])
    }
}
