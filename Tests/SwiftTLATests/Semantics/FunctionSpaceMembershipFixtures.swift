import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

/// Starts from every total function from the configured keys `0..<size` to {0, 1}; with no keys, the one empty
/// function.
@TLAModel(named: "ConfiguredFunctionDomainModel")
struct ConfiguredFunctionDomainModel {
    let size: Int

    private(set) var values: [Int: Int]

    init(size: Int) {
        self.size = size
        values = #anyOf(Dictionary.all(from: 0..<size, to: Set([0, 1])))
    }

    @Action mutating func keep() throws { try #when(true) }

    @Invariant var total: Bool { Dictionary.all(from: 0..<size, to: Set([0, 1])).contains(values) }

    static func scenarios() throws -> [Machine.ValidationScenario] {
        [
            .run("empty", label: "Empty", configuration: .init(size: 0), checking: [.total]),
            .run("twoKeys", label: "Two keys", configuration: .init(size: 2), checking: [.total])
        ]
    }
}

/// Starts from functions built over the configured keys: one reads its key, the other ignores it.
@TLAModel(named: "ConfiguredFunctionMappingModel")
struct ConfiguredFunctionMappingModel {
    let size: Int

    private(set) var values: [Int: Int]
    private(set) var constants: [Int: Int]

    init(size: Int) {
        self.size = size
        values = Dictionary(uniqueKeysWithValues: (0..<size).map { key in (key, key + size) })
        constants = Dictionary(uniqueKeysWithValues: (0..<size).map { key in (key, -1) })
    }

    @Action mutating func keep() throws { try #when(true) }

    static func scenarios() throws -> [Machine.ValidationScenario] {
        [
            .run("empty", label: "Empty", configuration: .init(size: 0), checking: []),
            .run("twoKeys", label: "Two keys", configuration: .init(size: 2), checking: [])
        ]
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

@TLAModel(.fixture)
enum FunctionSpaceMembershipModel {
    enum Key: String, CaseIterable, FiniteTLAValueDomain { case first, second, third }

    @_FixtureState struct State {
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
