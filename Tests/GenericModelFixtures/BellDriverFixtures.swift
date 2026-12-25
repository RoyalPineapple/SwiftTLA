import SwiftTLA
import SwiftTLAMacros

/// The smallest author model with both kinds of work: an input it takes (`ring`) and work of its own (`fade`).
@TLAModel
struct Bell {
    private(set) var rings = 0
    private(set) var faded = 0

    @Action mutating func ring() throws {
        try #when(rings < 2)
        rings += 1
    }

    @Action mutating func fade() throws {
        try #when(faded < rings)
        faded += 1
    }
}

/// The runtime's driver for one `Bell`, as a SwiftTLA model (the approved runtime design's `Driver`, its smallest case):
/// the bell, its inbox and one step that runs either the delivery of the inbox's front or the bell's own work. Its
/// scheduler picks which: the check tries every ready turn; the app asks its gateway, whose order the `Scheduler`
/// engine model checks alone.
@TLAModel
struct BellDriver {
    /// What the app sends the bell.
    enum Message: String, TLAKey, CaseIterable {
        case ring
    }

    /// Picks which of the ready turns runs next: the app's is the `Scheduler` rule, oldest first. A check tries every
    /// turn it could pick.
    protocol TurnOrder: Sendable {
        func next(of ready: [Int]) -> Int
    }

    @Service var scheduler: any TurnOrder
    @Owned private(set) var bell = Bell()
    @Owned private(set) var inbox = Mailbox<Message>(capacity: 1)

    @Action mutating func send(_ message: Message) throws {
        try inbox.put(message)
    }

    /// One step of the actor: 1 delivers the inbox's front to the bell, 2 runs the bell's own work. The scheduler picks
    /// one of the turns that can run; each branch tests again what its calls need, so nothing says no after the pick.
    @Fair @Action mutating func step() throws {
        let canDeliver = !inbox.messages.isEmpty && bell.rings < 2
        let canWork = bell.faded < bell.rings
        let ready = (canDeliver ? [1] : []) + (canWork ? [2] : [])
        try #when(!ready.isEmpty)
        let turn = scheduler.next(of: ready)
        if turn == 1 && !inbox.messages.isEmpty && bell.rings < 2 {
            try bell.ring()
            try inbox.take()
        } else if bell.faded < bell.rings {
            try bell.fade()
        }
    }
}

/// `Bell` with its own work as a turn of its process: the model a generic driver runs. Its states and steps are
/// `BellDriver`'s, the bell's `fade` being the driver's second pick.
@TLAModel
struct FadingBell {
    private(set) var rings = 0
    private(set) var faded = 0

    @Action mutating func ring() throws {
        try #when(rings < 2)
        rings += 1
    }

    @Process private static func run() async throws {
        while true {
            try await fade()
        }
    }

    @Step private mutating func fade() throws {
        try #when(faded < rings)
        faded += 1
    }
}
