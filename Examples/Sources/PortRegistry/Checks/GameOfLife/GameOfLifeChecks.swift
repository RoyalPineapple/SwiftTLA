import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum GameOfLifeChecks {
    package typealias Run = PortCheck<GameOfLifeModel.Machine>

    package static let gameOfLife: Run = .init("GameOfLife", configuration: .init(gridSize: 4), checking: [.TypeOK])
}
