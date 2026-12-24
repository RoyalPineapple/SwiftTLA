import SwiftTLA
import SwiftTLAMacros

/// A truck the kitchen calls. Two processes: one drives its other stops, one arrives.
@TLAModel
struct NestedTruck {
    @Outputs enum Output: Hashable, Sendable { case arrived }

    private(set) var called = false
    private(set) var stopsMade = 0

    @Action mutating func call() throws {
        try #when(!called)
        called = true
        stopsMade = 0
    }

    @Process private static func route() async throws {
        while true {
            try await serveAnother()
        }
    }

    @Step private mutating func serveAnother() throws {
        try #when(called && stopsMade < 2)
        stopsMade += 1
    }

    @Process private static func drive() async throws {
        while true {
            try await arrive()
        }
    }

    @Step private mutating func arrive() throws {
        try #when(called && stopsMade >= 1)
        called = false
        outputs.arrived()
    }
}

/// A kitchen with a cooking process whose `accept` calls the truck when the walk-in is empty. The truck brings two.
@TLAModel
struct NestedAcceptingKitchen {
    @Outputs enum Output: Hashable, Sendable { case served }

    @Linked var truck = NestedTruck()
    private(set) var orders = 0
    private(set) var stock = 0
    private(set) var truckCalled = false

    @Action mutating func accept() throws {
        orders += 1
        if stock == 0 && !truckCalled {
            truckCalled = true
            try $truck.send(.call)
        }
    }

    @Process private static func cook() async throws {
        while true {
            try await prepare()
        }
    }

    @Step private mutating func prepare() throws {
        try #when(orders > 0 && stock > 0)
        orders -= 1
        stock -= 1
        outputs.served()
    }

    @Outputs(of: \Self.$truck)
    private mutating func unload(_ arrival: NestedTruck.Output) {
        switch arrival {
        case .arrived:
            stock = 2
            truckCalled = false
        }
    }
}

@TLAModel
struct NestedAcceptingTill {
    @Linked(capacity: 2) var kitchen = NestedAcceptingKitchen()
    private(set) var outstanding = 0
    private(set) var taken = false

    @Action mutating func order() throws {
        try #when(outstanding < 2)
        outstanding += 1
        try $kitchen.send(.accept)
    }

    @Outputs(of: \Self.$kitchen)
    private mutating func receive(_ output: NestedAcceptingKitchen.Output) {
        switch output {
        case .served:
            outstanding -= 1
            taken = true
        }
    }

    @Reachable var tookOne: Bool { taken }
}
