import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct SenderWithEcho3StandIn {
    @Linked(capacity: 2) var echo = Echo3StandIn()
    private(set) var sent = 0
    private(set) var heard = 0

    @Action mutating func call() throws {
        try #when(sent < 4)
        sent += 1
        try $echo.send(.ping)
    }

    @Outputs(of: \Self.$echo)
    private mutating func echoSaid(_ output: Echo3StandIn.Output) {
        switch output {
        case .hi: heard += 1
        }
    }

    @Invariant var atMostThreeUnanswered: Bool { sent - heard <= 3 }
}
