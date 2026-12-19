import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum NonBlockingAtomicCommitChecks {
    package typealias Run = PortCheck<NonBlockingAtomicCommitModel.Machine>

    package static var twoParticipants: Run {
        get {
            .init("twoParticipants",
                     configuration: .init(participants: [.p0, .p1], decideBeforeForwarding: false),
                     checking: [.AC1, .AC2, .AC3_1, .AC4_alt, .AC3_2, .AC5],
                     deadlock: nil)
        }
    }

    package static var earlyDecision: Run {
        get {
            .init("earlyDecision",
                     configuration: .init(participants: [.p0, .p1], decideBeforeForwarding: true),
                     checking: [],
                     expectingViolations: [.AC1],
                     deadlock: nil)
        }
    }

    package static let singleParticipant = Run("SingleParticipant",
        configuration: .init(participants: [.p1], decideBeforeForwarding: false),
        checking: [.AC1, .AC2, .AC3_1, .AC4_alt, .AC3_2, .AC5], deadlock: nil)

    package static let singleEarlyDecision = Run("SingleEarlyDecision",
        configuration: .init(participants: [.p1], decideBeforeForwarding: true), checking: [.AC1], deadlock: nil)

    package static var scenarios: [Run] { [twoParticipants, earlyDecision, singleParticipant, singleEarlyDecision] }
}
