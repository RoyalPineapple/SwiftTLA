// The algorithm finds the lexicographically least rotation of a circular sequence.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/LeastCircularSubstring/LeastCircularSubstring.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "MCLeastCircularSubstring")
package struct LeastCircularSubstringModel {
    @TLAName("CharSetSize") package let alphabetSize: Int
    @TLAName("MaxStringLength") package let maximumLength: Int

    @TLAName("b") package var input: [Int: Int]
    @TLAName("n") package var length: Int
    @TLAName("f") package var failureLinks: [Int: Int]
    @TLAName("i") package var matched = -1
    @TLAName("j") package var cursor = 1
    @TLAName("k") package var bestStart = 0

    init(alphabetSize: Int, maximumLength: Int) {
        self.alphabetSize = alphabetSize
        self.maximumLength = maximumLength
        input = anyOf(ZSequences.words(over: 0..<alphabetSize, maximumLength: maximumLength))
        length = input.count
        failureLinks = Dictionary(uniqueKeysWithValues: (0...(length * 2)).map { ($0, -1) })
    }

    @Process("LeastCircularSubstring")
    static func search() async throws {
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
    private var currentCharacter: Int { input[cursor % length]! }
    private var candidateCharacter: Int { input[(bestStart + matched + 1) % length]! }

    @TLAName("L3")
    func checkCursor() -> Bool { cursor < length * 2 }

    @TLAName("L5")
    mutating func readFailureLink() { matched = failureLinks[cursor - bestStart - 1]! }

    @TLAName("L6")
    func compareAfterMatch() -> Bool { currentCharacter != candidateCharacter && matched != -1 }

    @TLAName("L7")
    func compareRotations() -> Bool { currentCharacter < candidateCharacter }

    @TLAName("L8")
    mutating func shiftCandidate() { bestStart = cursor - matched - 1 }

    @TLAName("L9")
    mutating func followFailureLink() { matched = failureLinks[matched]! }

    @TLAName("L10")
    func compareFirstCharacter() -> Bool { currentCharacter != candidateCharacter && matched == -1 }

    @TLAName("L11")
    func compareStarts() -> Bool { currentCharacter < candidateCharacter }

    @TLAName("L12")
    mutating func replaceCandidate() { bestStart = cursor }

    @TLAName("L13")
    mutating func clearFailureLink() { failureLinks[cursor - bestStart] = -1 }

    @TLAName("L14")
    mutating func extendMatch() { failureLinks[cursor - bestStart] = matched + 1 }

    @TLAName("LVR")
    mutating func advanceCursor() { cursor += 1 }

    @Invariant("TypeInvariant") var validState: Bool {
        let positions = 0...(length * 2)
        return ZSequences.words(over: 0..<alphabetSize, maximumLength: maximumLength).contains(input)
            && length == input.count
            && Set(failureLinks.keys) == Set(positions)
            && failureLinks.values.allSatisfy { $0 == -1 || positions.contains($0) }
            && (matched == -1 || positions.contains(matched))
            && (cursor == 1 || positions.contains(cursor))
            && (bestStart == 0 || input.keys.contains(bestStart))
    }

    @Invariant("Correctness") var foundLeastRotation: Bool {
        // The configured corpus supplies the contiguous zero-based domain.
        let sequence = ZeroBasedSequence<Int>(uniqueKeysWithValues: input.keys.map { index in (index, input[index]!) })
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
