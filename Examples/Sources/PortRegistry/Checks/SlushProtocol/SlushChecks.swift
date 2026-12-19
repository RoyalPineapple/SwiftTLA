import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum SlushChecks {
    package typealias Run = PortCheck<SlushModel.Machine>

    private static func threeNodes(_ name: String, iterations: Int, sampleSize: Int, threshold: Int) throws -> Run {
        .init(name,
            configuration: .init(slushIterationCount: iterations, sampleSetSize: sampleSize, pickFlipThreshold: threshold,
                node: [.n1, .n2, .n3],
                slushLoopProcess: [.l1, .l2, .l3],
                slushQueryProcess: [.q1, .q2, .q3],
                hostMapping: [[.n1, .l1, .q1], [.n2, .l2, .q2], [.n3, .l3, .q3]],
                noColor: .none, noMessage: .none),
            checking: [.TypeInvariant])
    }

    package static var slushSmall: Run {
        get throws { try threeNodes("SlushSmall", iterations: 1, sampleSize: 2, threshold: 2) }
    }

    package static var slushMedium: Run {
        get throws { try threeNodes("SlushMedium", iterations: 4, sampleSize: 1, threshold: 1) }
    }

    package static var slushLarge: Run {
        get throws {
            .init("SlushLarge",
                     configuration: .init(slushIterationCount: 1, sampleSetSize: 2, pickFlipThreshold: 2,
                         node: [.n1, .n2, .n3, .n4],
                         slushLoopProcess: [.l1, .l2, .l3, .l4],
                         slushQueryProcess: [.q1, .q2, .q3, .q4],
                         hostMapping: [[.n1, .l1, .q1], [.n2, .l2, .q2], [.n3, .l3, .q3], [.n4, .l4, .q4]],
                         noColor: .none, noMessage: .none),
                     checking: [.TypeInvariant])
        }
    }

    package static var scenarios: [Run] { get throws { try [slushSmall, slushMedium, slushLarge] } }
}
