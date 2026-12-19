import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum DieHardestParallelChecks {
    package typealias Run = PortCheck<DieHardestParallelModel.Machine>

    private static let ordinary = DieHardestParallelModel.Configuration(
        capacities: [TotalMap(["j1": 9, "j2": 10]), TotalMap(["j1": 1, "j2": 3])], goal: 2, freeze: false)

    package static var nextParallel: Run {
        get throws {
            .init("NextParallel",
                     configuration: ordinary,
                     checking: [],
                     expectingViolations: [.NotSolved])
        }
    }

    package static var nextParallelFreeze: Run {
        get throws {
            .init("NextParallelFreeze",
                     configuration: .init(capacities: [TotalMap(["j1": 9, "j2": 10]), TotalMap(["j1": 1, "j2": 3])], goal: 2, freeze: true),
                     checking: [],
                     expectingViolations: [.NotSolved])
        }
    }

    /// The published global search holds a component fixed on every branch
    /// after its first solution. Filling a full jug or emptying an empty one
    /// already permits that move in every reachable component of this puzzle.
    package static var nextParallelGlobalFreeze: Run {
        get throws {
            return try .init("NextParallelGlobalFreeze",
                            configuration: ordinary,
                            checking: [],
                            expectingViolations: [.NotSolved],
                            checkingMode: .decisiveCounterexample,
                            freezing: .init([\.c1, \.c2], whenContaining: ordinary.goal))
        }
    }

    package static var scenarios: [Run] { get throws { try [nextParallel, nextParallelFreeze] } }
}
