import SwiftTLA

package enum DijkstraMutexChecks {
    package typealias Run = DijkstraMutexModel.Machine.ValidationScenario

    package static var fourProcessSafety: Run {
        get throws {
            try .run("Safety4Processors", configuration: .init(Proc: [.one, .two, .three, .four]),
                     checking: [.MutualExclusion])
        }
    }

    package static var threeProcessLiveness: Run {
        get throws {
            try .run("Liveness3Processors", configuration: .init(Proc: [.one, .two, .three]),
                     checking: [.MutualExclusion, .DeadlockFreedom], fairness: .NonCriticalMayStutter)
        }
    }
}
