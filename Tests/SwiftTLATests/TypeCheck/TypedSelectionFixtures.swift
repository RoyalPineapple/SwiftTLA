import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum IncreasingSelection {
    @_FixtureState struct State {
        var position: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Algorithm("increasingSelection", label: "IncreasingSelection") {
                While(Action.advance, true) {
                    Assign(state.position, to: Select(from: Set<Int>([1, 2, 3])) { candidate in
                        candidate.expr > state.position
                    })
                }
            }
        }
    }
}

@TLAModel(.fixture)
enum ClosedMissingSelection {
    @_FixtureState struct State {
        var position: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Algorithm("closedMissingSelection") {
                Do(Action.advance) {
                    Assign(state.position, to: Select(from: Set<Int>([1])) { _ in false })
                }
            }
        }
    }
}

@TLAModel(.fixture)
enum MissingStringSelection {
    @_FixtureState struct State {
        var selected: FormalString = "none"
    }

    enum Action: String, CaseIterable, Sendable {
        case select
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Algorithm("missingStringSelection") {
                Do(Action.select) {
                    Assign(state.selected, to: Select(from: Set<FormalString>(["alpha"])) { _ in false })
                }
            }
        }
    }
}

@TLAModel(.fixture)
enum NestedMissingSelection {
    @_FixtureState struct State {
        var position: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Algorithm("nestedMissingSelection") {
                Do(Action.advance) {
                    Assign(state.position, to: Select(from: Set<Int>([1])) { _ in false } + 1)
                }
            }
        }
    }
}

@TLAModel(.fixture)
enum AggregateMissingSelection {
    @_FixtureState struct State {
        var selected: [Int]
    }

    enum Action: String, CaseIterable, Sendable {
        case select
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "AggregateMissingSelection") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                selected: .value(Array<Int>([])))

            Do(Action.select) {
                Assign(state.selected, to: TupleExpr<Int>.literal(
                    Select(from: Set<Int>([1])) { _ in false }, 0
                ).assuming(Array<Int>.self))
            }
        }
    }
}

@TLAModel(.fixture)
enum NestedOverflowSelection {
    @_FixtureState struct State {
        var position: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Algorithm("nestedOverflowSelection") {
                Do(Action.advance) {
                    Assign(state.position, to: Select(from: Set<Int>([9_223_372_036_854_775_807])) { _ in true } + 1)
                }
            }
        }
    }
}

@TLAModel(.fixture)
enum BooleanSelection {
    @_FixtureState struct State {
        var flag: Bool = true
    }

    enum Action: String, CaseIterable, Sendable {
        case select
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "BooleanSelection") { state in
            Algorithm("booleanSelection") {
                Do(Action.select) {
                    Assign(state.flag, to: Select(from: Set<Bool>([true, false])) { _ in true })
                }
            }
        }
    }
}

@TLAModel(.fixture)
enum EnumSelection {
    enum Mode: String, CaseIterable, FiniteTLAValueDomain {
        case zed, alpha
        static var defaultValue: Self { .zed }
        static let finiteValues = allCases
    }

    @_FixtureState struct State {
        var selected: Mode
    }

    enum Action: String, CaseIterable, Sendable {
        case select
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                selected: .value(Mode.zed))
            Algorithm("enumSelection") {
                Do(Action.select) {
                    Assign(state.selected, to: Select(from: Mode.all) { _ in true })
                }
            }
        }
    }
}

@TLAModel(.fixture)
enum StringSelection {
    @_FixtureState struct State {
        var selected: FormalString = "zed"
    }

    enum Action: String, CaseIterable, Sendable {
        case select
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Algorithm("stringSelection") {
                Do(Action.select) {
                    Assign(state.selected, to: Select(from: Set<FormalString>(["zed", "alpha"])) { _ in true })
                }
            }
        }
    }
}

@TLAModel(.fixture)
enum CanonicalUnicodeStringSelection {
    @_FixtureState struct State {
        var selected: FormalString = "é"
    }

    enum Action: String, CaseIterable, Sendable {
        case select
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Algorithm("canonicalUnicodeStringSelection") {
                Do(Action.select) {
                    Assign(state.selected, to: Select(from: Set<FormalString>(["é", "z"])) { _ in true })
                }
            }
        }
    }
}

@TLAModel(.fixture)
enum StateDependentUnicodeStringSelection {
    @_FixtureState struct State {
        var candidates: Set<FormalString>
        var selected: FormalString = "é"
    }

    enum Action: String, CaseIterable, Sendable {
        case select
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "StateDependentUnicodeStringSelection") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                candidates: .value(Set<FormalString>(["é", "z"])))

            Do(Action.select) {
                Assign(state.selected, to: Select(from: state.candidates) { _ in true })
            }
        }
    }
}

@TLAModel(.fixture)
enum SequenceSelection {
    @_FixtureState struct State {
        var selected: [Int]
    }

    enum Action: String, CaseIterable, Sendable {
        case select
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                selected: .value([2]))
            Algorithm("sequenceSelection") {
                Do(Action.select) {
                    Assign(state.selected, to: Select(from: Set<[Int]>([[2], [1, 0], [1]])) { _ in true })
                }
            }
        }
    }
}

@TLAModel(.fixture)
enum ConditionalSelectionFailure {
    @_FixtureState struct State {
        var attempt: Bool
        var selected: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case select
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                attempt: .oneOf(SetExpr<Bool>.literal(false, true)))
            Algorithm("conditionalSelectionFailure") {
                Do(Action.select) {
                    If(state.attempt) {
                        Assign(state.selected, to: Select(from: Set<Int>([1])) { _ in false })
                    } else: {
                        Assign(state.selected, to: 2)
                    }
                }
            }
        }
    }
}

@TLAModel(.fixture)
enum ConditionalChoiceConditionFailure {
    @_FixtureState struct State {
        var selected: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case select
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Algorithm("conditionalChoiceConditionFailure") {
                Do(Action.select) {
                    If(Select(from: Set<Bool>([true])) { _ in false }) {
                        Assign(state.selected, to: 1)
                    } else: {
                        Assign(state.selected, to: 2)
                    }
                }
            }
        }
    }
}

@TLAModel(.fixture)
enum DynamicSequenceSelection {
    @_FixtureState struct State {
        var candidates: Set<[Int]>
        var selected: [Int]
    }

    enum Action: String, CaseIterable, Sendable {
        case select
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                candidates: .value(Set<[Int]>([[2], [1, 0], [1]])),
                selected: .value([2]))
            Algorithm("dynamicSequenceSelection") {
                Do(Action.select) {
                    Assign(state.selected, to: Select(from: state.candidates) { _ in true })
                }
            }
        }
    }
}

@TLAModel(.fixture)
enum DynamicBooleanSequenceSelection {
    @_FixtureState struct State {
        var candidates: Set<[Bool]>
        var selected: [Bool]
    }

    enum Action: String, CaseIterable, Sendable {
        case select
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                candidates: .value(Set<[Bool]>([[true], [false, true], [false]])),
                selected: .value([true]))
            Algorithm("dynamicBooleanSequenceSelection") {
                Do(Action.select) {
                    Assign(state.selected, to: Select(from: state.candidates) { _ in true })
                }
            }
        }
    }
}
