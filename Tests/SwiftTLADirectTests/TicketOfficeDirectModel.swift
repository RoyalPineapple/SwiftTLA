import SwiftTLADirect

/// The Ticket Office of the walkthrough, with its authored method bodies and `try` before each `require`.
struct TicketOfficeDirectModel: DirectModel {
    let reserveFirst: Bool
    var pending: Set<Int> = []
    var booked: Set<Int> = []

    static let buyers = 1...2

    mutating func begin(buyer: Int) throws {
        try require(booked.isEmpty)
        try require(!pending.contains(buyer))
        try require(!reserveFirst || pending.isEmpty)
        pending.insert(buyer)
    }

    mutating func approve(buyer: Int) throws {
        try require(pending.contains(buyer))
        pending.remove(buyer)
        booked.insert(buyer)
    }

    mutating func decline(buyer: Int) throws {
        try require(pending.contains(buyer))
        pending.remove(buyer)
    }

    var oneSeat: Bool { booked.count <= 1 }

    // The table of contents that the model macro will write.
    static let actions = [
        DirectAction("begin", parameterCount: 1), DirectAction("approve", parameterCount: 1),
        DirectAction("decline", parameterCount: 1)
    ]
    static let invariants = [DirectInvariant<Self>("oneSeat") { $0.oneSeat }]

    mutating func step(_ index: Int) throws -> String {
        let buyer = try oneOf(Self.buyers)
        switch index {
        case 0: try begin(buyer: buyer); return ".begin(buyer: \(buyer))"
        case 1: try approve(buyer: buyer); return ".approve(buyer: \(buyer))"
        default: try decline(buyer: buyer); return ".decline(buyer: \(buyer))"
        }
    }
}
