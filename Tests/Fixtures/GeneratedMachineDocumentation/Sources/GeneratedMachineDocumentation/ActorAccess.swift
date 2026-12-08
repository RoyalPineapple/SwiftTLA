// Example ID: generated-machine-actor

import SwiftTLA

func runActorAccess() async throws {
    let actor = try BoundedCounter.Machine.Actor()
    try await actor.send(.advance)
    let seeded = try BoundedCounter.Machine.Actor(.init(value: 0))

    let actorState = await actor.state
    let seededState = await seeded.state
    assert(actorState.value == 1)
    assert(seededState.value == 0)
}
