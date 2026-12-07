import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum ProjectedProgress {
    struct Position: Hashable, Sendable {
        let progress: Int
        let noise: Int
    }

    struct State {
        var position: Position
    }

    enum Action: String, CaseIterable, Sendable {
        case toggle
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ProjectedProgress") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                position: .value(Position(progress: 0, noise: 0)))

            Do(Action.toggle) { Assign(state.position.noise, to: 1 - state.position.noise) }
            Do(Action.advance, when: state.position.progress == 0) { Assign(state.position.progress, to: 1) }
            WeakFairnessNext(on: state.position.progress)
            StrongFairnessNext(on: state.position.progress)
            WeakFairnessNext(preserving: state.position.noise)
            Temporal("Complete", .eventually(state.position.progress == 1))
        }
    }
}

@TLAModel
enum ProjectedStuttering {
    struct State {
        var progress: Int = 0
        var noise: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case toggle
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ProjectedStuttering") { state in
            let toggle = Do(Action.toggle) { Assign(state.noise, to: 1 - state.noise) }
            toggle
            WeakFairness(toggle, on: state.progress)
            StrongFairness(toggle, on: state.progress)
            Temporal("Changed", .eventually(state.noise == 1))
        }
    }
}
