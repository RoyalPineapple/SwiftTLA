// A loop scans a sequence while keeping the largest value seen so far.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/LearnProofs/FindHighest.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("Highest") @TLAModel
package struct FindHighestModel {
    @TLAName("MaxLength") package let maxLength: Int
    @TLAName("MaxNat") package let maxNat: Int

    @TLAName("f") private(set) package var values: [Int]
    @TLAName("h") private(set) package var highest = -1
    @TLAName("i") private(set) package var nextIndex = 1

    init(maxLength: Int, maxNat: Int) {
        self.maxLength = maxLength
        self.maxNat = maxNat
        values = #anyOf(Array.all(of: 0...maxNat, counts: 0...maxNat))
    }

    @Assumption var nonnegativeBounds: Bool { maxLength >= 0 && maxNat >= 0 }
    @Constraint var boundedLength: Bool { values.count <= maxLength }

    @TLAName("Highest") @Process
    private static func findHighest() async throws {
        while try await scanNextValue() {}
    }

    @TLAName("lb")
    @Step private mutating func scanNextValue() -> Bool {
        if nextIndex <= values.count {
            let current = values[nextIndex - 1]
            highest = highest >= current ? highest : current
            nextIndex += 1
            return true
        } else {
            return false
        }
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        values.count <= maxNat && values.allSatisfy { value in value >= 0 && value <= maxNat }
            && nextIndex >= 1 && nextIndex <= values.count + 1 && nextIndex <= maxNat
            && highest >= -1 && highest <= maxNat
    }

    @TLAName("InductiveInvariant") @Invariant var examinedValuesAreBounded: Bool {
        values.prefix(length: nextIndex - 1).allSatisfy { value in value <= highest }
    }

    @TLAName("DoneIndexValue") @Invariant var finishedIndex: Bool {
        position != .finished || nextIndex == values.count + 1
    }

    @TLAName("Correctness") @Invariant var correctness: Bool {
        position != .finished || !values.contains { value in value > highest }
    }
}

package enum FindHighestChecks {
    package typealias Run = FindHighestModel.Machine.ValidationScenario

    package static let mcFindHighest: Run = .run("MCFindHighest",
                    configuration: .init(maxLength: 3, maxNat: 4),
                    checking: [.TypeOK, .InductiveInvariant, .DoneIndexValue, .Correctness])

    package static let shortSequences: Run = .run("ShortSequences",
                    configuration: .init(maxLength: 2, maxNat: 3),
                    checking: [.TypeOK, .InductiveInvariant, .DoneIndexValue, .Correctness])

    package static let scenarios: [Run] = [mcFindHighest, shortSequences]
}
