import PortTestScope
import UpstreamPorts
import Testing
import SwiftTLA
@testable import UpstreamParity

@Suite(PublishedPortsScope())
struct GameOfLifeCorpusConfigurationTests {
    @Test("Game of Life's published configuration reaches independent native validation")
    func nativePipelineSelectsPublishedConfiguration() throws {
        #expect(try modelValidationScenarios().contains {
            $0.id == "game-of-life-0" && $0.scenario.name == "GameOfLife"
        })
    }

    @Test("Game of Life admits every configured grid and keeps upstream checks")
    func completeInitialFunctionSpace() throws {
        let scenario = try #require(GameOfLifeModel.Machine.validationScenarios().first)
        let rendered = try renderCorpusValidation(scenario)
        #expect(rendered.checkNames == ["TypeOK"])
        #expect(rendered.checksDeadlock)
        #expect(rendered.tlaBundle.cfg.contains("N = 4"))
        #expect(try scenario.initialMachines().count == 65_536)
    }

    @Test("Generated Game of Life machine updates every cell synchronously")
    func blinkerTransition() throws {
        typealias Position = GameOfLifeModel.Position
        let positions = (1...4).flatMap { column in
            (1...4).map { row in Position(first: column, second: row) }
        }
        let vertical: Set<Position> = [
            .init(first: 2, second: 2), .init(first: 2, second: 3), .init(first: 2, second: 4),
        ]
        let horizontal: Set<Position> = [
            .init(first: 1, second: 3), .init(first: 2, second: 3), .init(first: 3, second: 3),
        ]
        func grid(_ alive: Set<Position>) -> [Position: Bool] {
            Dictionary(uniqueKeysWithValues: positions.map { ($0, alive.contains($0)) })
        }
        let scenario = try #require(GameOfLifeModel.Machine.validationScenarios().first)
        var machine = try GameOfLifeModel.Machine.makeMachine(
            .init(grid: grid(vertical)), configuration: scenario.configuration)
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
        try machine.send(.advanceGeneration)
        #expect(machine.state.grid == grid(horizontal))
        try machine.send(.advanceGeneration)
        #expect(machine.state.grid == grid(vertical))
    }
}
