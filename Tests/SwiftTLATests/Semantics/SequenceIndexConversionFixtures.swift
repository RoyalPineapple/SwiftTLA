import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum SequenceIndexConversionMachine: Sendable {
    enum Element: String, CaseIterable, FiniteTLAValueDomain, Sendable { case first, second }

    @_FixtureConfiguration struct Configuration {
        @TLADomain(Set<[Int]>([Array<Int>([]), Array<Int>([7]), Array<Int>([3, 1, 3])])) package let input: [Int]
    }

    typealias Offsets = ZeroBasedSequence<Int>

    @_FixtureState struct State {
        var rootMembers: [Element]
        var zero: Offsets
        var one: [Int]
        var empty: [Int]
        var members: [Element]
    }

    enum Action: String, CaseIterable, Sendable {
        case rotate
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "SequenceIndexConversionMachine") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            Import(ZSequences.module, configuring: ZSequences.boundedNaturalNumbers(through: 3))
            let state = State.initially(in: initialScope,
                rootMembers: .value(ZSequences.oneBased(from:
                ZSequences.zeroBased(from: Array<Element>([.second, .first, .second])))),
                zero: .value(ZSequences.zeroBased(from: config.input)),
                one: .value(ZSequences.oneBased(from: State.initial(\.zero))),
                empty: .value(ZSequences.oneBased(from:
                    ZSequences.zeroBased(from: Array<Int>([])))),
                members: .value(ZSequences.oneBased(from:
                    ZSequences.zeroBased(from: State.initial(\.rootMembers)))))
            let empty = state.empty


            Algorithm("conversion", label: "Conversion") {
                Do(Action.rotate) {
                    Assign(state.zero, to: ZeroBasedSequenceOperators.rotation(of: state.zero, leftBy: 1))
                    Assign(state.one, to: ZSequences.oneBased(from: state.zero))
                    Goto(Action.rotate)
                }
                Invariant("agrees") { state.one == ZSequences.oneBased(from: state.zero) && state.members.count == 3 && empty.count == 0 }
            }
            Validation("empty", label: "Empty") {
                Bind(config.input, to: Array<Int>([]))
            }
            Validation("single", label: "Single") {
                Bind(config.input, to: Array<Int>([7]))
            }
            Validation("repeated", label: "Repeated") {
                Bind(config.input, to: Array<Int>([3, 1, 3]))
            }
        }
    }
}

@TLAModel(.fixture)
enum AuthoredSequenceStorageModel {
    typealias Offsets = ZeroBasedSequence<Int>

    @_FixtureState struct State {
        var zero: Offsets
        var one: [Int] = [3, 1, 3]
        var marked = false

        static var initial: Self {
            .init(zero: [0: 3, 1: 1, 2: 3], one: [3, 1, 3], marked: false)
        }
    }

    enum Action: String, CaseIterable, Sendable { case rotate, reverse, overflowingRotation, mark }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, initially: .init(marked: .oneOf(SetExpr<Bool>.literal(false, true)))) { state in
            Import(ZSequences.module, configuring: ZSequences.boundedNaturalNumbers(through: 3))
            Do(Action.rotate) {
                Assign(state.zero, to: ZeroBasedSequenceOperators.rotation(of: state.zero, leftBy: 1))
                Assign(state.one, to: ZSequences.oneBased(from: state.zero))
            }
            Do(Action.reverse) {
                Assign(state.zero, to: ZeroBasedSequenceOperators.rotation(of: state.zero, leftBy: -1))
            }
            Do(Action.overflowingRotation) {
                Assign(state.zero, to: ZeroBasedSequenceOperators.rotation(of: state.zero, leftBy: Int.max))
            }
            Do(Action.mark) { Assign(state.marked, to: true) }
        }
    }
}
