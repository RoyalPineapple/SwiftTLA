// A loop scans a sequence while keeping the largest value seen so far.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/LearnProofs/FindHighest.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum FindHighestModel {
    package struct Configuration: Sendable {
        @TLAName("MaxLength") package let maxLength: Int
        @TLAName("MaxNat") package let maxNat: Int
    }

    package struct State {
        @TLAName("f") package var values: [Int]
        @TLAName("h") package var highest: Int = -1
        @TLAName("i") package var nextIndex: Int = 1
    }

    package enum Action: String, CaseIterable, Sendable {
        case scanNextValue = "lb"
        case Terminating
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "Highest") { (model: SpecificationScope, config: Configuration.Fields) in
            Extends(.integers)
            Assume(config.maxLength >= 0 && config.maxNat >= 0)
            let state = State.initially(in: model, values: .oneOf(Sequences(
                of: IntRange(0, through: config.maxNat),
                lengths: IntRange(0, through: config.maxNat)
            )))
            Algorithm("Highest") {
                While(Action.scanNextValue, state.nextIndex <= state.values.count) {
                    state.highest.set(If(state.highest >= state.values[state.nextIndex], then: state.highest, else: state.values[state.nextIndex]))
                    state.nextIndex += 1
                }

                StateConstraint(state.values.count <= config.maxLength)
                Invariant("TypeOK") {
                    state.values.count <= config.maxNat
                    state.values.allSatisfy { value in value >= 0 && value <= config.maxNat }
                    state.nextIndex >= 1 && state.nextIndex <= state.values.count + 1 && state.nextIndex <= config.maxNat
                    state.highest >= -1 && state.highest <= config.maxNat
                }
                Invariant("InductiveInvariant") {
                    state.values.prefix(length: state.nextIndex - 1).allSatisfy { value in value <= state.highest }
                }
                Invariant("DoneIndexValue") {
                    (!Finished()) || state.nextIndex == state.values.count + 1
                }
                Invariant("Correctness") {
                    (!Finished()) || !state.values.contains { value in value > state.highest }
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
