// Example ID: generated-machine-actor

import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum CounterHost {
    enum Process: String, FiniteTLAValueDomain {
        case only
    }

    enum Step: String, CaseIterable {
        case advance
    }

    static var spec: TLASpec {
        #spec {
            Algorithm("counterHost") { scope in
                let value = scope.sharedVar(initial: 0)
                Each(Process.all) { _ in
                    Do(Step.advance, when: value < 1) {
                        value += 1
                        Stop()
                    }
                }
            }
        }
    }

}

func runActorAccess() async throws {
    let actor = try CounterHost.Machine.Actor()
    try await actor.send(.advance)
    let seeded = try CounterHost.Machine.Actor(.init(value: 0))

    let actorState = await actor.state
    let seededState = await seeded.state
    assert(actorState.value == 1)
    assert(seededState.value == 0)
}
