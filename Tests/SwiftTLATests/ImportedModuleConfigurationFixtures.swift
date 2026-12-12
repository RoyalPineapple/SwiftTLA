import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum ConfiguredModuleMachine {
    struct Configuration {
        @TLADomain(IntRange(0, through: 3)) package let maximum: Int
    }

    struct State {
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

            let worker = Algorithm(label: "Worker") {
                Do(Action.keep) { Assign(state.value, to: state.value) }
            }
            worker
            SwiftTLA.Validation("zero", label: "Zero") {
                Bind(config.maximum, to: 0)
            }
            SwiftTLA.Validation("three", label: "Three") {
                Bind(config.maximum, to: 3)
            }
        }
    }
}

@TLAModel
enum ConfiguredSequenceMachine {
    struct Configuration {
        @TLADomain(IntRange(0, through: 2)) package let maximum: Int
    }

    struct State {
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

            let worker = Algorithm(label: "Worker") {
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
            worker
            SwiftTLA.Validation("empty", label: "Empty") {
                Bind(config.maximum, to: 0)
            }
            SwiftTLA.Validation("pairs", label: "Pairs") {
                Bind(config.maximum, to: 2)
            }
        }
    }
}
