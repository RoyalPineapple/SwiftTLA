import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum IncreasingSelection {
    struct State {
        var position: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            let increasingSelection = Algorithm(label: "IncreasingSelection") {
                While(Action.advance, true) {
                    Assign(state.position, to: Select(from: Set<Int>([1, 2, 3])) { candidate in
                        candidate.expr > state.position
                    })
                }
            }
            increasingSelection
        }
    }
}

@TLAModel
enum ClosedMissingSelection {
    struct State {
        var position: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            let closedMissingSelection = Algorithm {
                Do(Action.advance) {
                    Assign(state.position, to: Select(from: Set<Int>([1])) { _ in false })
                }
            }
            closedMissingSelection
        }
    }
}

@TLAModel
enum MissingStringSelection {
    struct State {
        var selected: FormalString = "none"
    }

    enum Action: String, CaseIterable, Sendable {
        case select
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            let missingStringSelection = Algorithm {
                Do(Action.select) {
                    Assign(state.selected, to: Select(from: Set<FormalString>(["alpha"])) { _ in false })
                }
            }
            missingStringSelection
        }
    }
}

@TLAModel
enum NestedMissingSelection {
    struct State {
        var position: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            let nestedMissingSelection = Algorithm {
                Do(Action.advance) {
                    Assign(state.position, to: Select(from: Set<Int>([1])) { _ in false } + 1)
                }
            }
            nestedMissingSelection
        }
    }
}

@TLAModel
enum AggregateMissingSelection {
    struct State {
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

@TLAModel
enum NestedOverflowSelection {
    struct State {
        var position: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            let nestedOverflowSelection = Algorithm {
                Do(Action.advance) {
                    Assign(state.position, to: Select(from: Set<Int>([9_223_372_036_854_775_807])) { _ in true } + 1)
                }
            }
            nestedOverflowSelection
        }
    }
}

@TLAModel
enum BooleanSelection {
    struct State {
        var flag: Bool = true
    }

    enum Action: String, CaseIterable, Sendable {
        case select
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "BooleanSelection") { state in
            let booleanSelection = Algorithm {
                Do(Action.select) {
                    Assign(state.flag, to: Select(from: Set<Bool>([true, false])) { _ in true })
                }
            }
            booleanSelection
        }
    }
}

@TLAModel
enum EnumSelection {
    enum Mode: String, CaseIterable, FiniteTLAValueDomain {
        case zed, alpha
        static var defaultValue: Self { .zed }
        static let finiteValues = allCases
    }

    struct State {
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
            let enumSelection = Algorithm {
                Do(Action.select) {
                    Assign(state.selected, to: Select(from: Mode.all) { _ in true })
                }
            }
            enumSelection
        }
    }
}

@TLAModel
enum StringSelection {
    struct State {
        var selected: FormalString = "zed"
    }

    enum Action: String, CaseIterable, Sendable {
        case select
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            let stringSelection = Algorithm {
                Do(Action.select) {
                    Assign(state.selected, to: Select(from: Set<FormalString>(["zed", "alpha"])) { _ in true })
                }
            }
            stringSelection
        }
    }
}

@TLAModel
enum CanonicalUnicodeStringSelection {
    struct State {
        var selected: FormalString = "é"
    }

    enum Action: String, CaseIterable, Sendable {
        case select
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            let canonicalUnicodeStringSelection = Algorithm {
                Do(Action.select) {
                    Assign(state.selected, to: Select(from: Set<FormalString>(["é", "z"])) { _ in true })
                }
            }
            canonicalUnicodeStringSelection
        }
    }
}

@TLAModel
enum StateDependentUnicodeStringSelection {
    struct State {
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

@TLAModel
enum SequenceSelection {
    struct State {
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
            let sequenceSelection = Algorithm {
                Do(Action.select) {
                    Assign(state.selected, to: Select(from: Set<[Int]>([[2], [1, 0], [1]])) { _ in true })
                }
            }
            sequenceSelection
        }
    }
}

@TLAModel
enum ConditionalSelectionFailure {
    struct State {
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
            let conditionalSelectionFailure = Algorithm {
                Do(Action.select) {
                    If(state.attempt) {
                        Assign(state.selected, to: Select(from: Set<Int>([1])) { _ in false })
                    } else: {
                        Assign(state.selected, to: 2)
                    }
                }
            }
            conditionalSelectionFailure
        }
    }
}

@TLAModel
enum ConditionalChoiceConditionFailure {
    struct State {
        var selected: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case select
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            let conditionalChoiceConditionFailure = Algorithm {
                Do(Action.select) {
                    If(Select(from: Set<Bool>([true])) { _ in false }) {
                        Assign(state.selected, to: 1)
                    } else: {
                        Assign(state.selected, to: 2)
                    }
                }
            }
            conditionalChoiceConditionFailure
        }
    }
}

@TLAModel
enum DynamicSequenceSelection {
    struct State {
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
            let dynamicSequenceSelection = Algorithm {
                Do(Action.select) {
                    Assign(state.selected, to: Select(from: state.candidates) { _ in true })
                }
            }
            dynamicSequenceSelection
        }
    }
}

@TLAModel
enum DynamicBooleanSequenceSelection {
    struct State {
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
            let dynamicBooleanSequenceSelection = Algorithm {
                Do(Action.select) {
                    Assign(state.selected, to: Select(from: state.candidates) { _ in true })
                }
            }
            dynamicBooleanSequenceSelection
        }
    }
}
