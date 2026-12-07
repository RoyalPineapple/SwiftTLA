import SwiftTLA
import SwiftTLAMacros

@TLAModel(refinementTarget: true)
enum AbstractValueModel {
    struct State { var value = 0 }
    enum Action: String, CaseIterable, Sendable { case stay }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.stay) { state.value.set(state.value) }
        }
    }
}

@TLAModel
enum InvalidGeneratedRefinementMapping {
    struct State { var count = 0 }
    enum Action: String, CaseIterable, Sendable { case stay }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.stay) { state.count.set(state.count) }
            let abstract = Instance(of: AbstractValueModel.Machine.self) {}
            abstract
            let Refines = Refinement(instance: abstract) {}
            Refines
        }
    }
}
