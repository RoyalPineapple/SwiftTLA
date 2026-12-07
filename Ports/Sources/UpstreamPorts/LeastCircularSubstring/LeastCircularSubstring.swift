// The algorithm finds the lexicographically least rotation of a circular sequence.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/LeastCircularSubstring/LeastCircularSubstring.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum LeastCircularSubstringModel {
    package struct Configuration {
        @TLAName("CharSetSize") package let alphabetSize: Int
        @TLAName("MaxStringLength") package let maximumLength: Int
    }

    package struct State {
        @TLAName("b") package var input: ZeroBasedSequence<Int>
        @TLAName("n") package var length: Int
        @TLAName("f") package var failureLinks: [Int: Int]
        @TLAName("i") package var matched: Int
        @TLAName("j") package var cursor: Int
        @TLAName("k") package var bestStart: Int
    }

    package enum Action: String, CaseIterable, Sendable {
        case checkCursor = "L3"
        case readFailureLink = "L5"
        case compareAfterMatch = "L6"
        case compareRotations = "L7"
        case shiftCandidate = "L8"
        case followFailureLink = "L9"
        case compareFirstCharacter = "L10"
        case compareStarts = "L11"
        case replaceCandidate = "L12"
        case clearFailureLink = "L13"
        case extendMatch = "L14"
        case advanceCursor = "LVR"
        case terminating = "Terminating"
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "MCLeastCircularSubstring") { (scope: SpecificationScope, config: Configuration.Fields) in
            Import(ZSequences.module, configuring: ZSequences.boundedNaturalNumbers(through: config.maximumLength))
            let alphabet = IntRange(0, through: config.alphabetSize - 1)
            let state = State.initially(in: scope,
                input: .oneOf(ZSequences.sequences(over: alphabet)),
                length: .value(ZSequences.length(of: State.initial(\.input))),
                failureLinks: .value(Dictionary<Int, Int>.mapping(
                    over: IntRange(0, through: State.initial(\.length) * 2)) { _ in -1 }),
                matched: .value(-1), cursor: .value(1), bestStart: .value(0))
            Algorithm("LeastCircularSubstring") {
                Do(Action.checkCursor) {
                    If(state.cursor < state.length * 2) { Goto(Action.readFailureLink) } else: { Stop() }
                }
                Do(Action.readFailureLink) { state.matched.set(state.failureLinks[state.cursor - state.bestStart - 1]) }
                Do(Action.compareAfterMatch) {
                    If(state.input[state.cursor % state.length] != state.input[(state.bestStart + state.matched + 1) % state.length] && state.matched != -1) {
                        Goto(Action.compareRotations)
                    } else: { Goto(Action.compareFirstCharacter) }
                }
                Do(Action.compareRotations) {
                    If(state.input[state.cursor % state.length] < state.input[(state.bestStart + state.matched + 1) % state.length]) {
                        Goto(Action.shiftCandidate)
                    } else: { Goto(Action.followFailureLink) }
                }
                Do(Action.shiftCandidate) { state.bestStart.set(state.cursor - state.matched - 1) }
                Do(Action.followFailureLink) {
                    state.matched.set(state.failureLinks[state.matched])
                    Goto(Action.compareAfterMatch)
                }
                Do(Action.compareFirstCharacter) {
                    If(state.input[state.cursor % state.length] != state.input[(state.bestStart + state.matched + 1) % state.length] && state.matched == -1) {
                        Goto(Action.compareStarts)
                    } else: { Goto(Action.extendMatch) }
                }
                Do(Action.compareStarts) {
                    If(state.input[state.cursor % state.length] < state.input[(state.bestStart + state.matched + 1) % state.length]) {
                        Goto(Action.replaceCandidate)
                    } else: { Goto(Action.clearFailureLink) }
                }
                Do(Action.replaceCandidate) { state.bestStart.set(state.cursor) }
                Do(Action.clearFailureLink) {
                    state.failureLinks[state.cursor - state.bestStart].set(-1)
                    Goto(Action.advanceCursor)
                }
                Do(Action.extendMatch) { state.failureLinks[state.cursor - state.bestStart].set(state.matched + 1) }
                Do(Action.advanceCursor) {
                    state.cursor += 1
                    Goto(Action.checkCursor)
                }

                Invariant("TypeInvariant") {
                    ZSequences.sequences(over: alphabet).contains(state.input)
                        && state.length == ZSequences.length(of: state.input)
                        && Functions(from: IntRange(0, through: state.length * 2),
                            to: IntRange(0, through: state.length * 2).inserting(-1)).contains(state.failureLinks)
                        && IntRange(0, through: state.length * 2).inserting(-1).contains(state.matched)
                        && IntRange(0, through: state.length * 2).inserting(1).contains(state.cursor)
                        && ZSequences.indices(of: state.input).inserting(0).contains(state.bestStart)
                }
                Invariant("Correctness") {
                    !Finished() || ZSequences.rotations(of: state.input).allSatisfy { other in
                        ZSequences.lexicographicallyPrecedesOrEquals(
                            ZSequences.rotation(of: state.input, leftBy: state.bestStart), other.seq)
                            && (ZSequences.rotation(of: state.input, leftBy: state.bestStart) != other.seq || state.bestStart <= other.shift)
                    }
                }
            }
        }
    }
}

package enum LeastCircularSubstringChecks {
    package typealias Run = LeastCircularSubstringModel.Machine.ValidationScenario

    package static var small: Run {
        get throws {
            try .run("Small",
                     configuration: .init(alphabetSize: 2, maximumLength: 6),
                     checking: [.TypeInvariant, .Correctness])
        }
    }

    package static var medium: Run {
        get throws {
            try .run("Medium",
                     configuration: .init(alphabetSize: 3, maximumLength: 8),
                     checking: [.TypeInvariant, .Correctness])
        }
    }

    package static var scenarios: [Run] { get throws { try [small, medium] } }
}
