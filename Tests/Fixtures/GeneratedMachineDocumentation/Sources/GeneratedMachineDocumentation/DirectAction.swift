// Example ID: generated-machine-direct-action

import SwiftTLA

func runDirectAction() throws {
    var machine = try BoundedCounter(configuredWith: .init())
    let actions = try machine.enabledActions()
    let transitionBefore = machine
    try machine.step(.advance)

    assert(actions == [.advance])
    assert(transitionBefore.value == 0)
    assert(machine.value == 1)
}
