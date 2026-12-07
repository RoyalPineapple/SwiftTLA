import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum ConfiguredFunctionDomainModel {
    struct Configuration {
        @TLADomain(IntRange(0, through: 2)) package let size: Int
    }

    struct State {
        var values: [Int: Int]
    }

    enum Action: String, CaseIterable, Sendable {
        case keep
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "ConfiguredFunctionDomainModel") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope,
                values: .oneOf(Functions(
                    from: IntRange(0, through: config.size - 1), to: Set<Int>([0, 1]))))

            let worker = Algorithm(label: "Worker") {
                Do(Action.keep) { Assign(state.values, to: state.values) }
                Invariant("total") { Functions(from: IntRange(0, through: config.size - 1), to: Set<Int>([0, 1])).contains(state.values) }
            }
            worker
            let empty = SwiftTLA.Validation(label: "Empty") { Bind(config.size, to: 0) }
            empty
            let twoKeys = SwiftTLA.Validation(label: "Two keys") { Bind(config.size, to: 2) }
            twoKeys
        }
    }
}

@TLAModel
enum ConfiguredFunctionMappingModel {
    struct Configuration {
        @TLADomain(IntRange(0, through: 2)) package let size: Int
    }

    struct State {
        var values: [Int: Int]
        var constants: [Int: Int]
    }

    enum Action: String, CaseIterable, Sendable {
        case keep
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "ConfiguredFunctionMappingModel") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope,
                values: .value(Dictionary<Int, Int>.mapping(
                    over: IntRange(0, through: config.size - 1)) { key in key + config.size }),
                constants: .value(Dictionary<Int, Int>.mapping(
                    over: IntRange(0, through: config.size - 1)) { _ in -1 }))

            let worker = Algorithm(label: "Worker") {
                Do(Action.keep) {
                    Assign(state.values, to: state.values)
                    Assign(state.constants, to: state.constants)
                }
            }
            worker
            let empty = SwiftTLA.Validation(label: "Empty") { Bind(config.size, to: 0) }
            empty
            let twoKeys = SwiftTLA.Validation(label: "Two keys") { Bind(config.size, to: 2) }
            twoKeys
        }
    }
}

enum CollidingFunctionKey: Hashable, TLAValueType {
    case first, second
    static var defaultValue: Self { .first }
    var tlaValue: TLAValue { .int(0) }
    init?(formalValue: TLAValue) {
        guard formalValue == .int(0) else { return nil }
        self = .first
    }
}

@TLAModel
enum FunctionSpaceMembershipModel {
    enum Key: String, CaseIterable, FiniteTLAValueDomain { case first, second, third }

    struct State {
        var result: Bool = false
        var zero: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case accepted
        case candidateFailure
        case largeAccepted
        case integerRangeAccepted
        case integerRangeRejected
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.accepted) {
                Assign(state.result, to: Functions(from: Key.all, to: Set<Int>([0, 1]))
                    .contains(Function<Key, Int>.mapping { _ in 0 }))
            }
            Do(Action.candidateFailure) {
                Assign(state.result, to: Functions(from: Key.all, to: Set<Int>([]))
                    .contains(Function<Key, Int>.mapping { _ in 1 / state.zero }))
            }
            Do(Action.largeAccepted) {
                Assign(state.result, to: Functions(from: IntRange(0, through: 99), to: Set<Int>([0, 1]))
                    .contains(Dictionary<Int, Int>.mapping(over: IntRange(0, through: 99)) { _ in 0 }))
            }
            Do(Action.integerRangeAccepted) {
                Assign(state.result, to: Functions(from: IntRange(0, through: 2), to: Int.all)
                    .contains(Dictionary<Int, Int>.mapping(over: IntRange(0, through: 2)) { _ in 0 }))
            }
            Do(Action.integerRangeRejected) {
                Assign(state.result, to: Functions(from: IntRange(0, through: 2), to: Int.all)
                    .contains(Dictionary<Int, Int>.mapping(over: IntRange(0, through: 1)) { _ in 0 }))
            }
        }
    }
}
