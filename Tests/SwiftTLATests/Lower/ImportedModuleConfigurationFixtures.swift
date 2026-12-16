import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum ConfiguredModuleMachine {
    @_FixtureConfiguration struct Configuration {
        @TLADomain(IntRange(0, through: 3)) package let maximum: Int
    }

    @_FixtureState struct State {
        var value: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case keep
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "ConfiguredModuleMachine") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            Import(ZSequences.module, configuring: ZSequences.boundedNaturalNumbers(through: config.maximum))
            let state = State.initially(in: initialScope,
                value: .value(config.maximum))

            Algorithm("worker", label: "Worker") {
                Do(Action.keep) { Assign(state.value, to: state.value) }
            }
            Validation("zero", label: "Zero") {
                Bind(config.maximum, to: 0)
            }
            Validation("three", label: "Three") {
                Bind(config.maximum, to: 3)
            }
        }
    }
}

@TLAModel(.fixture)
enum ConfiguredSequenceMachine {
    @_FixtureConfiguration struct Configuration {
        @TLADomain(IntRange(0, through: 2)) package let maximum: Int
    }

    @_FixtureState struct State {
        var sequence: ZeroBasedSequence<Int>
        var length: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case rotate
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "ConfiguredSequenceMachine") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            Import(ZSequences.module, configuring: ZSequences.boundedNaturalNumbers(through: config.maximum))
            let state = State.initially(in: initialScope,
                sequence: .oneOf(ZSequences.sequences(over: Set<Int>([0, 1]))),
                length: .value(ZeroBasedSequenceOperators.length(of: State.initial(\.sequence))))

            Algorithm("worker", label: "Worker") {
                Do(Action.rotate) {
                    Assign(state.sequence, to: ZeroBasedSequenceOperators.rotation(of: state.sequence, leftBy: 1))
                }
                Invariant("lengthPreserved") { ZeroBasedSequenceOperators.length(of: state.sequence) == state.length }
                Invariant("rotationsPreserveLength") {
                    ForAll(in: ZSequences.rotations(of: state.sequence)) { rotation in
                        ZeroBasedSequenceOperators.length(of: rotation.seq) == state.length && rotation.shift >= 0
                    }
                }
            }
            Validation("empty", label: "Empty") {
                Bind(config.maximum, to: 0)
            }
            Validation("pairs", label: "Pairs") {
                Bind(config.maximum, to: 2)
            }
        }
    }
}
