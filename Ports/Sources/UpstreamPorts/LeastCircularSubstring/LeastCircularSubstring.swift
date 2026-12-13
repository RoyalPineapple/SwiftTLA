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
        @TLAName("b") package var input: [Int: Int]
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
        case Terminating
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "MCLeastCircularSubstring") { (scope: SpecificationScope, config: Configuration.Fields) in
            Import(ZSequences.module, configuring: ZSequences.boundedNaturalNumbers(through: config.maximumLength))
            let alphabet = IntRange(0, through: config.alphabetSize - 1)
            let inputs = FormalCall(as: Set<[Int: Int]>.self, "ZSeq", alphabet)
            let state = State.initially(in: scope,
                input: .oneOf(inputs),
                length: .value(State.initial(\.input).keys.count),
                failureLinks: .value(Dictionary<Int, Int>.mapping(
                    over: IntRange(0, through: State.initial(\.length) * 2)) { _ in -1 }),
                matched: .value(-1), cursor: .value(1), bestStart: .value(0))
            Algorithm("LeastCircularSubstring") {
                Do(Action.checkCursor) {
                    If(state.cursor < state.length * 2) { Goto(Action.readFailureLink) } else: { Stop() }
                }
                Do(Action.readFailureLink) { state.matched.set(state.failureLinks[state.cursor - state.bestStart - 1]) }
                Do(Action.compareAfterMatch) {
                    If(state.input[state.cursor.modulo(state.length)] != state.input[(state.bestStart + state.matched + 1).modulo(state.length)] && state.matched != -1) {
                        Goto(Action.compareRotations)
                    } else: { Goto(Action.compareFirstCharacter) }
                }
                Do(Action.compareRotations) {
                    If(state.input[state.cursor.modulo(state.length)] < state.input[(state.bestStart + state.matched + 1).modulo(state.length)]) {
                        Goto(Action.shiftCandidate)
                    } else: { Goto(Action.followFailureLink) }
                }
                Do(Action.shiftCandidate) { state.bestStart.set(state.cursor - state.matched - 1) }
                Do(Action.followFailureLink) {
                    state.matched.set(state.failureLinks[state.matched])
                    Goto(Action.compareAfterMatch)
                }
                Do(Action.compareFirstCharacter) {
                    If(state.input[state.cursor.modulo(state.length)] != state.input[(state.bestStart + state.matched + 1).modulo(state.length)] && state.matched == -1) {
                        Goto(Action.compareStarts)
                    } else: { Goto(Action.extendMatch) }
                }
                Do(Action.compareStarts) {
                    If(state.input[state.cursor.modulo(state.length)] < state.input[(state.bestStart + state.matched + 1).modulo(state.length)]) {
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
                    inputs.contains(state.input)
                        && state.length == state.input.keys.count
                        && Functions(from: IntRange(0, through: state.length * 2),
                            to: IntRange(0, through: state.length * 2).inserting(-1)).contains(state.failureLinks)
                        && IntRange(0, through: state.length * 2).inserting(-1).contains(state.matched)
                        && IntRange(0, through: state.length * 2).inserting(1).contains(state.cursor)
                        && state.input.keys.inserting(0).contains(state.bestStart)
                }
                Invariant("Correctness") {
                    !Finished() || state.input.keys.allSatisfy { shift in
                        // ZSeq supplies the zero-based domain, and the algorithm never assigns to input.
                        let input = Expr<ZeroBasedSequence<Int>>(state.input.stateExpr)
                        let candidate = ZeroBasedSequenceOperators.rotation(of: input, leftBy: state.bestStart)
                        let other = ZeroBasedSequenceOperators.rotation(of: input, leftBy: shift)
                        return ZeroBasedSequenceOperators.lexicographicallyPrecedesOrEquals(candidate, other)
                            && (candidate != other || state.bestStart <= shift)
                    }
                }
            }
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
