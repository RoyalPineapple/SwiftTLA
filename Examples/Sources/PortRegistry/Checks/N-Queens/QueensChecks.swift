import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum QueensChecks {
    package typealias Run = PortCheck<QueensModel.Machine>

    package static let fourQueens = run("FourQueens", boardSize: 4)
    package static let oneQueen = run("OneQueen", boardSize: 1)

    private static func run(_ name: String, boardSize: Int) -> Run {
        .init(name,
             configuration: .init(boardSize: boardSize),
             checking: [.TypeInvariant, .Invariant],
             expectingViolations: [.NoSolutions],
             deadlock: nil)
    }
}
