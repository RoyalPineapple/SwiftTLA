import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum ChangRobertsChecks {
    package typealias Run = PortCheck<ChangRobertsModel.Machine>

    package static let mcChangRoberts = ring("MCChangRoberts", [1, 2, 3])
    package static let twoNodes = ring("TwoNodes", [1, 2])

    private static func ring(_ name: String, _ nodeIDs: [Int]) -> Run {
        .init(name, configuration: .init(nodeCount: nodeIDs.count, nodeIDs: nodeIDs),
             checking: [.TypeOK, .Correctness, .Liveness], deadlock: nil)
    }

    package static let apChangRoberts = Run("APChangRoberts",
        configuration: .init(nodeCount: 3, nodeIDs: [3, 1, 2]),
        checking: [.TypeOK, .Correctness], deadlock: nil, behavior: .initialAndNext)

    package static let scenarios = [mcChangRoberts, apChangRoberts, twoNodes]
}
