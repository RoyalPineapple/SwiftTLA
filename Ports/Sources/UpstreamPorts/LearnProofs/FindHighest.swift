// A loop scans a sequence while keeping the largest value seen so far.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/LearnProofs/FindHighest.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum FindHighestModel {
    private enum Step: String, CaseIterable {
        case scanNextValue = "lb"
    }

    package static var spec: TLASpec {
        #spec("Highest") { model in
            Extends(.integers)
            let maxLength = model.parameter(tlaName: "MaxLength", as: Int.self, in: Int.all)
            let maxNat = model.parameter(tlaName: "MaxNat", as: Int.self, in: Int.all)
            Assume(maxLength >= 0 && maxNat >= 0)
            Algorithm("Highest") { scope in
                let values = scope.sharedVar(tlaName: "f", initiallyIn: Sequences(
                    of: IntRange(0, through: maxNat),
                    lengths: IntRange(0, through: maxNat)
                ))
                let highest = scope.sharedVar(tlaName: "h", initial: -1)
                let nextIndex = scope.sharedVar(tlaName: "i", initial: 1)

                While(Step.scanNextValue, nextIndex <= values.count) {
                    highest.set(If(highest >= values[nextIndex], then: highest, else: values[nextIndex]))
                    nextIndex += 1
                }

                StateConstraint(values.count <= maxLength)
                Invariant("TypeOK") {
                    values.count <= maxNat
                    values.allSatisfy { value in value >= 0 && value <= maxNat }
                    nextIndex >= 1 && nextIndex <= values.count + 1 && nextIndex <= maxNat
                    highest >= -1 && highest <= maxNat
                }
                Invariant("InductiveInvariant") {
                    values.prefix(length: nextIndex - 1).allSatisfy { value in value <= highest }
                }
                Invariant("DoneIndexValue") {
                    (!Finished()) || nextIndex == values.count + 1
                }
                Invariant("Correctness") {
                    (!Finished()) || !values.contains { value in value > highest }
                }
            }
        }
    }
}

package enum FindHighestChecks {
    package typealias Run = FindHighestModel.Machine.ValidationScenario

    package static var mcFindHighest: Run {
        get throws {
            try .run("MCFindHighest",
                     configuration: .init(maxLength: 3, maxNat: 4),
                     checking: [.TypeOK, .InductiveInvariant, .DoneIndexValue, .Correctness])
        }
    }

    package static var shortSequences: Run {
        get throws {
            try .run("ShortSequences",
                     configuration: .init(maxLength: 2, maxNat: 3),
                     checking: [.TypeOK, .InductiveInvariant, .DoneIndexValue, .Correctness])
        }
    }

    package static var scenarios: [Run] { get throws { try [mcFindHighest, shortSequences] } }
}
