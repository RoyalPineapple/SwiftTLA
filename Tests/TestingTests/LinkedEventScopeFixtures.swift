import SwiftTLA
import SwiftTLAMacros

@Outputs enum ScopedDebugEvent: Hashable, Sendable {
    case announced(value: Int)
}

@TLAModel(outputs: ScopedDebugEvent.self)
struct ScopedDebugEmitter {
    private(set) var phase = 0
    private(set) var debug = 0

    @Action mutating func advance() throws {
        try #when(phase < 2)
        if phase == 0 {
            let bit = try #oneOf(0...1)
            debug = bit
        } else {
            outputs.announced(value: debug)
            debug = 0
        }
        phase += 1
    }
}

@TLAModel
struct ScopedDebugOwner {
    @Linked var dropped = ScopedDebugEmitter()
    @Linked var retained = ScopedDebugEmitter()
    private(set) var droppedSent = 0
    private(set) var retainedSent = 0
    private(set) var received = false

    @Action mutating func advanceDropped() throws {
        try #when(droppedSent < 2)
        try $dropped.send(.advance)
        droppedSent += 1
    }

    @Action mutating func advanceRetained() throws {
        try #when(retainedSent < 2)
        try $retained.send(.advance)
        retainedSent += 1
    }

    @Outputs(of: \Self.$dropped)
    private mutating func ignore(_ event: ScopedDebugEvent) {
        switch event {
        case .announced: break
        }
    }

    @Outputs(of: \Self.$retained)
    private mutating func receive(_ event: ScopedDebugEvent) {
        switch event {
        case .announced: received = true
        }
    }

    @Reachable var bothRequestedAndReceived: Bool {
        droppedSent == 2 && retainedSent == 2 && received
    }
}
