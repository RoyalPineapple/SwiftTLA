import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum IntEnumToggleModel {
    enum Mode: Int, CaseIterable, FiniteTLAValueDomain, StateExprConvertible {
        case idle = 0
        case active = 1

        static func == (lhs: Self, rhs: Self) -> Bool { true }
        func hash(into hasher: inout Hasher) { hasher.combine(0) }
        static var defaultValue: Self { .idle }
        static let finiteValues = allCases
    }

    struct State {
        var mode: Mode
    }

    enum Action: String, CaseIterable, Sendable {
        case toggle
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "IntEnumToggle") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                mode: .value(Mode.idle))

            let algorithm = Algorithm(label: "Toggle") {
                Do(Action.toggle) {
                    Assign(state.mode, to: If(state.mode == Mode.idle, then: Mode.active, else: Mode.idle))
                    Goto(Action.toggle)
                }
            }
            algorithm
            Invariant("TypeOK") { state.mode == Mode.idle || state.mode == Mode.active }
        }
    }
}

@TLAModel
enum StringEnumToggleModel {
    enum Status: String, CaseIterable, FiniteTLAValueDomain, StateExprConvertible {
        case on = "e\u{301}", off, alias = "é"

        static var defaultValue: Self { .on }
        static let finiteValues: [Self] = [.on, .off]
    }

    struct State {
        var status: Status
    }

    enum Action: String, CaseIterable, Sendable {
        case toggle
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "StringEnumToggle") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                status: .value(Status.on))

            let algorithm = Algorithm(label: "Toggle") {
                Do(Action.toggle) {
                    Assign(state.status, to: If(state.status == Status.on, then: Status.off, else: Status.on))
                    Goto(Action.toggle)
                }
            }
            algorithm
            Invariant("TypeOK") {
                (state.status == Status.on || state.status == Status.off)
                    && state.status.assuming(String.self).assuming(Status.self) == state.status
            }
        }
    }
}
