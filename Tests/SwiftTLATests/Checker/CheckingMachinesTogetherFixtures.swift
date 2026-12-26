import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct RallyServer {
    @Outputs enum Output: Hashable, Sendable { case ball }

    fileprivate(set) var serves = 0

    @Action mutating func serve() throws {
        try #when(serves < 1)
        serves += 1
        outputs.ball()
    }

    @Action mutating func hit() {
        outputs.ball()
    }
}

@TLAModel
struct RallyReturner {
    @Outputs enum Output: Hashable, Sendable { case ball }

    fileprivate(set) var ready = true

    @Action mutating func hit() throws {
        try #when(ready)
        outputs.ball()
    }
}

/// Each player is linked and returns every ball; each player's door and the balls it hits hold two at most. With the
/// queues full each way, each delivery would add a ball where there is no room, so none is a step.
@TLAModel
struct StuckRally {
    @Linked(capacity: 2) var server = RallyServer()
    @Linked(capacity: 2) var returner = RallyReturner()

    @Action mutating func serve() throws {
        try $server.send(.serve)
    }

    @Action mutating func serverHit() throws {
        try $server.send(.hit)
    }

    @Action mutating func returnerHit() throws {
        try $returner.send(.hit)
    }

    @Outputs(of: \Self.$server)
    private mutating func serverSaid(_ output: RallyServer.Output) throws {
        switch output {
        case .ball: try $returner.send(.hit)
        }
    }

    @Outputs(of: \Self.$returner)
    private mutating func returnerSaid(_ output: RallyReturner.Output) throws {
        switch output {
        case .ball: try $server.send(.hit)
        }
    }
}
