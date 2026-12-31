// Example ID: generated-machine-testing

import SwiftTLA

func runGeneratedMachineTesting() throws {
    var machine = try BoundedCounter(configuredWith: .init())
    let transitionBefore = machine
    try machine.step(.advance)
    let beforeFailure = machine

    assert(transitionBefore.value == 0)
    let isEnabled = try machine.isEnabled(.advance)
    assert(isEnabled == false)
    assert(machine.value == 1)

    var rejected = false
    do {
        try machine.step(.advance)
    } catch is GeneratedMachineError {
        rejected = true
    }
    assert(rejected)
    assert(machine == beforeFailure)
}
