import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum SequenceMembershipModel {
    @_FixtureConfiguration struct Configuration {
        @TLADomain(IntRange(0, through: 100)) package let maximum: Int
        @TLADomain(IntRange(0, through: 100)) package let length: Int
        @TLADomain(IntRange(0, through: 2)) package let __zeroBasedSequenceIndex_1: Int
    }

    @_FixtureState struct State {
        var __zeroBasedSequenceIndex: Int = 0
        var sequence: ZeroBasedSequence<Int>
        var result: Bool = false
    }

    enum Action: String, CaseIterable, Sendable {
        case check
        case candidateFailure
        case domainFailure
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "SequenceMembershipModel") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope,
                sequence: .value(If(config.length == 2,
                then: ZeroBasedSequence<Int>.literal(config.__zeroBasedSequenceIndex_1 + State.initial(\.__zeroBasedSequenceIndex),
                    config.__zeroBasedSequenceIndex_1 + State.initial(\.__zeroBasedSequenceIndex) + 1),
                else: ZeroBasedSequence<Int>.filled(length: config.length, with: config.__zeroBasedSequenceIndex_1 + State.initial(\.__zeroBasedSequenceIndex)))))

            Import(ZSequences.module, configuring: ZSequences.boundedNaturalNumbers(through: config.maximum))
            Do(Action.check) {
                Assign(state.result, to: ZSequences.sequences(over: Set<Int>([0, 1])).contains(state.sequence))
            }
            Do(Action.candidateFailure) {
                Assign(state.result, to: ZSequences.sequences(over: Set<Int>([0, 1])).contains(
                    ZeroBasedSequence<Int>.filled(length: 1, with: 1 / state.__zeroBasedSequenceIndex)))
            }
            Do(Action.domainFailure) {
                Assign(state.result, to: ZSequences.sequences(over: Set<Int>([]).inserting(1 / state.__zeroBasedSequenceIndex)).contains(state.sequence))
            }
        }
    }
}
