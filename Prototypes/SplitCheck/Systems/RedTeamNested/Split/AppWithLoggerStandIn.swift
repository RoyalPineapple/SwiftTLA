// Written by hand by the DESIGN.md rules from App in Nested.swift, with Logger replaced by LoggerStandIn.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct AppWithLoggerStandIn {
    @Linked var logger = LoggerStandIn()
    private(set) var notes = 0
    private(set) var ticks = 0

    @Fair @Action mutating func note() throws {
        try #when(notes < 2)
        notes += 1
        try $logger.send(.note)
    }

    @Outputs(of: \Self.$logger)
    private mutating func loggerSaid(_ output: LoggerStandIn.Output) {
        switch output {
        case .tick: ticks += 1
        }
    }

    @Eventually var twoTicks: Bool { ticks == 2 }
}
