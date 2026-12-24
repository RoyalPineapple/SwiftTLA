// Written by hand by the DESIGN.md rules from App in StuckChoice.swift, with Logger replaced by LoggerStandIn.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct AppWithLoggerStandIn {
    @Linked var logger = LoggerStandIn()
    private(set) var ticks = 0

    @Action mutating func poke() throws {
        try $logger.send(.poke)
    }

    @Outputs(of: \Self.$logger)
    private mutating func loggerSaid(_ output: LoggerStandIn.Output) {
        switch output {
        case .tick:
            if ticks < 2 {
                ticks += 1
            }
        }
    }

    @Eventually var twoTicks: Bool { ticks == 2 }
}
