// Two processes acquire and release a lock that grants exclusive access to a critical section.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/locks_auxiliary_vars/Lock.tla

import SwiftTLA
import SwiftTLAMacros

/// The two-process lock example from the PlusCal auxiliary-variables
/// collection. `l2` explicitly returns to `l0`, mirroring the source loop.
@TLAModel(refinementTarget: true)
package enum LockModel {
    package enum Process: Int, CaseIterable, FiniteTLAValueDomain {
        case one = 1
        case two = 2

        package static var defaultValue: Self { .one }
        package static let finiteValues = allCases

        package var tlaValue: TLAValue { .int(rawValue) }
    }

    package struct State { package var lock = 1 }

    package enum Action: Hashable, Sendable {
        @TLAName("l0") case waitOutside(process: Process)
        @TLAName("l1") case acquireLock(process: Process)
        @TLAName("cs") case useCriticalSection(process: Process)
        @TLAName("l2") case releaseLock(process: Process)
        case Terminating
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "Lock") { state in
            Extends(.integers)
            Algorithm("Lock") {
                let acquire = Macro { (value: MacroParameter<Int>) in
                    Guard(value == 1)
                    value.set(0)
                }
                let release = Macro { (value: MacroParameter<Int>) in
                    value.set(1)
                }

                Each(Process.all) { _ in
                    Do(Action.Label.waitOutside) {
                        Skip()
                    }
                    Do(Action.Label.acquireLock) {
                        acquire(state.lock)
                    }
                    Do(Action.Label.useCriticalSection) {
                        Skip()
                    }
                    Do(Action.Label.releaseLock) {
                        release(state.lock)
                        Goto(Action.Label.waitOutside)
                    }
                }

                Invariant("TypeOK") {
                    (0...1).contains(state.lock)
                    Process.all.allSatisfy { process in
                        process.isAt(anyOf: Action.Label.waitOutside, .acquireLock, .useCriticalSection, .releaseLock)
                    }
                }
                let holders = Process.all.filter { process in process.isAt(anyOf: Action.Label.useCriticalSection, .releaseLock) }
                Invariant("LockInv") {
                    holders.count <= 1
                    holders.isEmpty || state.lock == 0
                }
            }
        }
    }
}

package enum LockChecks {
    package typealias Run = LockModel.Machine.ValidationScenario

    package static let twoProcess = Run.run("twoProcess",
        label: "Lock",
        checking: [.TypeOK, .LockInv])

    package static let scenarios = [twoProcess]
}
