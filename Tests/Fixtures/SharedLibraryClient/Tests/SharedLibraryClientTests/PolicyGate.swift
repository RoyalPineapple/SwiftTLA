import SharedPhaseLibrary
import SwiftTLA
import SwiftTLAMacros

@SharedModel
enum PolicyGate {
    struct State {
        var ready: Bool
        var locked: Bool
        var admitted: Bool = false
    }

    enum Action: String, CaseIterable, Sendable { case evaluateAdmission }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (scope: SpecificationScope) in
            let state = State.initially(in: scope,
                ready: .oneOf(SetExpr<Bool>.literal(false, true)),
                locked: .oneOf(SetExpr<Bool>.literal(false, true)))
            Do(Action.evaluateAdmission) {
                state.admitted.set(AdmissionPolicy.permits(state.ready, state.locked))
            }
        }
    }
}
