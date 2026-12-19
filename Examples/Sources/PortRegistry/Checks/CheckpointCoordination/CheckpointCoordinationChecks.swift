import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum CheckpointCoordinationChecks {
    package typealias Run = PortCheck<CheckpointCoordinationModel.Machine>

    package static var upstream: Run {
        get throws {
            .init("Upstream",
                     configuration: .init(node: [.n1, .n2, .n3], majority: 2, maxLog: 3, maxNat: 5, incorrectlyReplaceLeaderLease: false),
                     checking: [.TypeInvariant, .SafetyInvariant],
                     symmetry: "NodeSymmetry")
        }
    }

    package static var incorrectLease: Run {
        get throws {
            .init("IncorrectLease",
                     configuration: .init(node: [.n1, .n2, .n3], majority: 2, maxLog: 3, maxNat: 5, incorrectlyReplaceLeaderLease: true),
                     checking: [.TypeInvariant],
                     expectingViolations: [.SafetyInvariant],
                     symmetry: "NodeSymmetry")
        }
    }

    package static var scenarios: [Run] { get throws { try [upstream, incorrectLease] } }
}
