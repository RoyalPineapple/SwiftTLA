import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum NQueensChecks {
    package typealias Run = PortCheck<NQueensModel.Machine>

    package static let fourQueens = run("FourQueens", boardSize: 4)
    package static let oneQueen = run("OneQueen", boardSize: 1)

    private static func run(_ name: String, boardSize: Int) -> Run {
        .init(name,
             configuration: .init(boardSize: boardSize),
             checking: [.Invariant, .TypeInvariant, .Termination],
             expectingViolations: [.NoSolutions])
    }
}
