import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct RecoveryPath {
    private(set) var origin: Int = #anyOf([7, 13, 19])
    private(set) var count = Int.max - 3

    @Action mutating func choose() throws {
        try #when(origin == 13 && count == Int.max - 3)
        let jump = try #oneOf(0...2)
        let slot = try #oneOf(0...2)
        try #when(slot > 0 && slot <= jump)
        // The first success jumps by one. Both (2, 1) and (2, 2) reach the same next state.
        count += jump
    }

    @Action mutating func prepare() throws {
        try #when(count == Int.max - 1)
        count += 1
    }

    @Action mutating func overflow() throws {
        try #when(count == Int.max)
        count += 1
    }
}

@TLAModel
struct EnabledPrefix {
    private(set) var value = 0

    @Action mutating func ready() throws {
        try #when(value == 0)
    }

    @Action mutating func advance() throws {
        try #when(isEnabled(.action(.ready)))
        value = 1
    }

    @Action mutating func overflow() throws {
        try #when(value == 1)
        value += Int.max
    }
}

/// Two requirements share a single chosen receiver. The failure happens only
/// after both answers have arrived, on a non-first owner and member binding.
@TLAModel
struct RecoveryAliases {
    @Linked var pair = ChosenStartPair()
    @Owned private(set) var reader = StartPairReader(primary: \Self.$pair, secondary: \Self.$pair)
    private(set) var target: Int = #anyOf([3, 2])
    private(set) var count = 100_000

    @Action mutating func overflow() throws {
        try #when(target == 2 && reader.finished && reader.first == target && reader.second == target)
        let square = count * count
        count = square * square
    }
}

/// Leave a hole in the pool. The only caller is at array index zero but has the other ID.
@TLAModel
struct RecoveryCopies {
    @Linked var desk = TicketDesk()
    @Linked var clients: [MemberID<TicketClient>: TicketClient] = [:]
    private(set) var reserved: Set<MemberID<TicketClient>> = []
    private(set) var served = false
    private(set) var count = 100_000

    @Action mutating func reserve(_ id: MemberID<TicketClient>) throws {
        try #when(reserved.isEmpty)
        reserved.insert(id)
    }

    @Action mutating func open(_ id: MemberID<TicketClient>) throws {
        try #when(!reserved.isEmpty && !reserved.contains(id) && $clients[id] == nil)
        $clients.insert(TicketClient(desk: \Self.$desk), forKey: id)
    }

    @Outputs(of: \Self.$clients)
    private mutating func clientSaid(_ output: TicketClient.TicketClientOut, from id: MemberID<TicketClient>) {
        switch output {
        case .served: served = true
        }
    }

    @Action mutating func overflow() throws {
        try #when(served)
        let square = count * count
        count = square * square
    }
}
