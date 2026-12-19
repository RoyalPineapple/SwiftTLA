import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum SingleLaneBridgeChecks {
    package typealias Run = PortCheck<SingleLaneBridgeModel.Machine>

    package static let mc = run("MC", .init(rightLane: [.rightOne, .rightTwo], leftLane: [.leftOne, .leftTwo],
                                            bridge: [4, 5], positions: [1, 2, 3, 4, 5, 6, 7, 8]))
    package static let adjacentLanes = run("AdjacentLanes", .init(rightLane: [.rightOne], leftLane: [.leftOne],
                                                                  bridge: [2], positions: [1, 2, 3]))

    package static let swappedLanes = run("SwappedLanes", .init(rightLane: [.leftOne], leftLane: [.rightOne],
                                                                bridge: [2], positions: [1, 2, 3]))
    package static let rightApproach = run("RightApproach", .init(rightLane: [.rightOne], leftLane: [.leftOne],
                                                                 bridge: [3], positions: [1, 2, 3, 4]))

    // Must-fail check for TypeOK (Location \in [Cars -> Positions]); no published scenario selects it.
    // The upstream ASSUMEs do not require Positions to be contiguous. With Positions = {1, 3, 4} and
    // Bridge = {3}, l1 starts at StartPos = 1, and MoveOutsideBridge moves it to LMove(1) = 2, which is
    // not in Positions.
    package static let gappedPositions: Run = .init("GappedPositions",
        configuration: .init(rightLane: [.rightOne], leftLane: [.leftOne], bridge: [3], positions: [1, 3, 4]),
        checking: [], expectingViolations: [.TypeOK], deadlock: nil)

    private static func run(_ name: String, _ configuration: SingleLaneBridgeModel.Configuration) -> Run {
        .init(name, configuration: configuration, checking: [.Invariants, .CarsInBridgeExitBridge, .CarsEnterBridge])
    }
}
