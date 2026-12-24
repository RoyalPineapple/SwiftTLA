// By DESIGN.md's rules (R5, R6, R9). split-gen: batch 1 (Sender sends at most 1 message a step).
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct Echo3Harness {
    @Linked(capacity: 2) var echo = Echo3()

    @Action mutating func sendPing() throws {
        try $echo.send(.ping)
    }

    @Action mutating func afterRefusal() throws {
        try #when(true)
    }

    @Outputs(of: \Self.$echo)
    private mutating func echoSaid(_ output: Echo3.Output) throws {
        switch output {
        case .hi: try #when(true)
        }
    }
}
