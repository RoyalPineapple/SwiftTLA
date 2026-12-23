import SwiftTLA
import SwiftTLAMacros
import SwiftTLATesting
import Testing

/// A cook who says when an order is up.
@TLAModel
struct NestedCopiesCook {
    @Outputs enum Output: Hashable, Sendable { case up }
    private(set) var cooking = false

    @Action mutating func cook() {
        cooking = true
        outputs.up()
    }
}

/// A kitchen that hires cooks, each by its own id, and passes on that an order is up.
@TLAModel
struct NestedCopiesKitchen {
    @Outputs enum Output: Hashable, Sendable { case up }
    @Owned private(set) var cooks: [MemberID<NestedCopiesCook>: NestedCopiesCook] = [:]
    private(set) var served: Set<MemberID<NestedCopiesCook>> = []

    @Fair @Action mutating func hire(_ id: MemberID<NestedCopiesCook>) throws {
        try #when(cooks[id] == nil)
        cooks[id] = NestedCopiesCook()
        cooks[id]?.cook()
    }

    @Outputs(of: \Self.cooks)
    private mutating func cookSaid(_ output: NestedCopiesCook.Output, from id: MemberID<NestedCopiesCook>) {
        switch output {
        case .up:
            served.insert(id)
            outputs.up()
        }
    }
}

/// A deli that owns its kitchen. Its cooks are copies two models down.
@TLAModel
struct NestedCopiesDeli {
    @Owned private(set) var kitchen = NestedCopiesKitchen()
    private(set) var hired: Set<MemberID<NestedCopiesCook>> = []
    private(set) var orders = 0

    @Fair @Action mutating func hire(_ id: MemberID<NestedCopiesCook>) throws {
        try #when(!hired.contains(id))
        try kitchen.hire(id)
        hired.insert(id)
    }

    @Outputs(of: \Self.kitchen)
    private mutating func kitchenSaid(_ output: NestedCopiesKitchen.Output) {
        switch output {
        case .up: orders += 1
        }
    }

    @Reachable var served: Bool { orders > 0 }
}

/// A deli linked to a kitchen it does not own: the key path goes through the kitchen's door.
@TLAModel
struct NestedCopiesLinkedDeli {
    @Linked var kitchen = NestedCopiesKitchen()
    private(set) var hired: Set<MemberID<NestedCopiesCook>> = []
    private(set) var orders = 0

    @Fair @Action mutating func hire(_ id: MemberID<NestedCopiesCook>) throws {
        try #when(!hired.contains(id))
        try $kitchen.send(.hire(id: id))
        hired.insert(id)
    }

    @Outputs(of: \Self.$kitchen)
    private mutating func kitchenSaid(_ output: NestedCopiesKitchen.Output) {
        switch output {
        case .up: orders += 1
        }
    }

    @Reachable var served: Bool { orders > 0 }
}

struct NestedCopiesCheckTests {
    @Test("#check bounds copies held by an owned member by a key path through it")
    func owned() async throws {
        let report = try await #check(NestedCopiesDeli.self, copies: [\.kitchen.cooks: 2])
        #expect(report.outcome == .held)
        #expect(report.copies == ["kitchen.cooks": 2])
        #expect(report.bounds == ["2 kitchen.cooks at once"])
    }

    @Test("#check bounds copies held by a linked member by a key path through its door")
    func linked() async throws {
        let report = try await #check(NestedCopiesLinkedDeli.self, copies: [\.$kitchen.cooks: 2])
        #expect(report.outcome == .held)
        #expect(report.copies == ["kitchen.cooks": 2])
    }

    @Test("The checker names nested copies by their whole path, and refuses the bare name of copies below the top")
    func paths() throws {
        let roles = NestedCopiesDeli.Machine._systemCopyRoles.map(\.role)
        #expect(roles == ["kitchen.cooks"])
        #expect(try NestedCopiesDeli.Machine.initialMachines(copies: ["kitchen.cooks": 2]).isEmpty == false)
        #expect(throws: SystemMachineError.self) { try NestedCopiesDeli.Machine.initialMachines(copies: ["cooks": 2]) }
        #expect(throws: SystemMachineError.self) { try NestedCopiesDeli.Machine.initialMachines(copies: [:]) }
    }
}
