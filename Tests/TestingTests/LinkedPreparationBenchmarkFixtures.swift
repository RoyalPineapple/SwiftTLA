import SwiftTLA
import SwiftTLAMacros

/// Two open operations, each reaching forty private destinations exactly once.
/// A leaf's selected claims distinguish up to four groups of completed states.
/// Independent offsets require distinct local configurations without changing
/// the amount of work or the number of observable classes.
@TLAModel
struct LinkedPreparationLeaf {
    let offset: Int
    private(set) var done = false
    private(set) var debug = 0

    @Action mutating func reserve() throws -> Bool {
        try #when(!done)
        let bit = try #oneOf(0...39)
        debug = offset + bit
        done = true
        return true
    }

    @Action mutating func remove() throws -> Bool {
        try #when(!done)
        let bit = try #oneOf(0...39)
        debug = offset + bit
        done = true
        return true
    }

    @Reachable var completed: Bool { done }
    @Reachable var highDebug: Bool { done && debug >= offset + 10 }
    @Reachable var oddDebug: Bool { done && (debug - offset) % 2 == 1 }
}

@TLAModel
struct LinkedPreparationCompactLeaf {
    @Outputs enum Output: Hashable, Sendable { case counted(value: Int) }

    let reply: Int
    private(set) var done = false
    private(set) var debug = 0

    @Action mutating func reserve() throws {
        try #when(!done)
        let bit = try #oneOf(0...5)
        debug = bit
        done = true
        outputs.counted(value: reply)
    }

    @Action mutating func remove() throws {
        try #when(!done)
        let bit = try #oneOf(0...5)
        debug = bit
        done = true
        outputs.counted(value: reply)
    }
}

/// Each run chooses one site, keeping the root state product bounded while
/// preparing all four declared sites through the ordinary generated topology.
@TLAModel
struct LinkedPreparationCombinedRoot {
    @Linked var firstReserve = LinkedPreparationCompactLeaf(reply: 1)
    @Linked var firstRemove = LinkedPreparationCompactLeaf(reply: 1)
    @Linked var secondReserve = LinkedPreparationCompactLeaf(reply: 2)
    @Linked var secondRemove = LinkedPreparationCompactLeaf(reply: 2)
    private(set) var choice = 0
    private(set) var answer = 0

    @Action mutating func chooseFirstReserve() throws {
        try #when(choice == 0)
        choice = 1
        try $firstReserve.send(.reserve)
    }

    @Action mutating func chooseFirstRemove() throws {
        try #when(choice == 0)
        choice = 2
        try $firstRemove.send(.remove)
    }

    @Action mutating func chooseSecondReserve() throws {
        try #when(choice == 0)
        choice = 3
        try $secondReserve.send(.reserve)
    }

    @Action mutating func chooseSecondRemove() throws {
        try #when(choice == 0)
        choice = 4
        try $secondRemove.send(.remove)
    }

    @Outputs(of: \Self.$firstReserve)
    private mutating func firstReserved(_ reply: LinkedPreparationCompactLeaf.Output) {
        switch reply {
        case .counted(let value): answer = value
        }
    }

    @Outputs(of: \Self.$firstRemove)
    private mutating func firstRemoved(_ reply: LinkedPreparationCompactLeaf.Output) {
        switch reply {
        case .counted(let value): answer = value
        }
    }

    @Outputs(of: \Self.$secondReserve)
    private mutating func secondReserved(_ reply: LinkedPreparationCompactLeaf.Output) {
        switch reply {
        case .counted(let value): answer = value
        }
    }

    @Outputs(of: \Self.$secondRemove)
    private mutating func secondRemoved(_ reply: LinkedPreparationCompactLeaf.Output) {
        switch reply {
        case .counted(let value): answer = value
        }
    }

    @Reachable var firstReservedReply: Bool { choice == 1 && answer == 1 }
    @Reachable var firstRemovedReply: Bool { choice == 2 && answer == 1 }
    @Reachable var secondReservedReply: Bool { choice == 3 && answer == 2 }
    @Reachable var secondRemovedReply: Bool { choice == 4 && answer == 2 }
}
