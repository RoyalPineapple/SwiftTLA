import SwiftTLA
import SwiftTLAMacros
import UpstreamParity

@TLAModel
enum DeadlockScenarios {
    struct State {
        var value: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case wait
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "DeadlockScenarios") { state in
            let blocked = Algorithm(label: "Blocked") {
                Do(Action.wait, when: state.value < 0) { Goto(Action.wait) }
            }
            blocked
            let unexpectedDeadlock = Validation(label: "Unexpected deadlock") {}
            unexpectedDeadlock
            let expectedDeadlock = Validation(label: "Expected deadlock") {}.expectDeadlock(.violated)
            expectedDeadlock
        }
    }
}

struct IncompleteCounterScenario: ModelValidationScenario {
    typealias Machine = ConfiguredCounter.Machine
    typealias Property = ConfiguredCounter.Machine.Property
    let original: ConfiguredCounter.Machine.ValidationScenario
    static var modelDeclarationName: String { ConfiguredCounter.Machine.ValidationScenario.modelDeclarationName }
    var compilationIdentity: String { original.compilationIdentity }
    var name: String { original.name }
    var displayName: String { original.displayName }
    var checking: ModelChecks<Property> { original.checking }
    var behavior: ModelBehavior { original.behavior }
    var expectations: [Property: ValidationExpectation] { [:] }
    var deadlockExpectation: ValidationExpectation? { original.deadlockExpectation }
    func initialMachines() throws -> [Machine] { try original.initialMachines() }
    var formalPropertyNames: [Property: String] { original.formalPropertyNames }
}

@TLAModel
enum RecordedOverflowModel {
    struct State {
        var count: Int = 9_223_372_036_854_775_807
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "RecordedOverflowModel") { state in
            let algorithm = Algorithm(label: "RecordedOverflowModel") {
                Do(Action.advance) { Assign(state.count, to: state.count + 1) }
            }
            algorithm
            let validation = Validation(label: "Overflow") {}
            validation
        }
    }
}

@TLAModel
enum InitialFailureWithSiblingModel {
    struct State {
        var divisor: Int
        var quotient: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case stay
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "InitialFailureWithSiblingModel") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                divisor: .oneOf(SetExpr<Int>.literal(0, 1)),
                quotient: .value(1 / State.initial(\.divisor)))
            let algorithm = Algorithm(label: "InitialFailureWithSiblingModel") {
                Do(Action.stay) { Assign(state.quotient, to: state.quotient) }
            }
            algorithm
            let validation = Validation(label: "Initial outcomes") {}
            validation
        }
    }
}
