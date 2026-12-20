import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum DijkstraScholtenChecks {
    package typealias Run = PortCheck<DijkstraScholtenModel.Machine>

    package static var counters: Run {
        get throws {
            .init("Counters",
                     configuration: .init(processes: [.leader, .p1, .p2, .p3], leader: .leader, edges: [[.leader, .p1], [.p1, .p2], [.p2, .p1], [.p2, .p3]], counterLimit: 3),
                     checking: [.TypeOK, .CountersConsistent, .TreeWithRoot, .DT1Inv, .DT2],
                     deadlock: nil)
        }
    }

    package static var twoProcesses: Run {
        get throws {
            .init("TwoProcesses",
                     configuration: .init(processes: [.leader, .p3], leader: .leader, edges: [[.leader, .p3]], counterLimit: 4),
                     checking: [.TypeOK, .CountersConsistent, .TreeWithRoot, .DT1Inv, .DT2],
                     deadlock: nil)
        }
    }

    // Must-fail check for DT2 (Terminated ~> neutral(Leader)) and the hand-written Neutral helper,
    // which TreeWithRoot and DT1Inv also use. INIT/NEXT drops fairness. Leader sends to P3, P3 receives
    // and goes idle, then Leader goes idle: no process is active and msgs is all zero, so upstream
    // Terminated holds, but sentUnacked[<<Leader, P3>>] = 1, so neutral(Leader) is false. Stuttering there
    // forever violates DT2.
    package static var unfairTwoProcesses: Run {
        get throws {
            .init("UnfairTwoProcesses",
                     configuration: .init(processes: [.leader, .p3], leader: .leader, edges: [[.leader, .p3]], counterLimit: 4),
                     checking: [.TypeOK, .CountersConsistent, .TreeWithRoot, .DT1Inv],
                     expectingViolations: [.DT2],
                     deadlock: nil,
                     behavior: .initialAndNext)
        }
    }
}
