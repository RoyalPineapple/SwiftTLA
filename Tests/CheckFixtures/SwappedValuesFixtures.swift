import SwiftTLA
import SwiftTLAMacros

/// A deli in one model: the till hands out buzzers and sends tickets to the kitchen's line, the kitchen puts each
/// sandwich on the window, and a customer picks theirs up with the buzzer. The deli only stores the fillings, passes
/// them on and compares them, so the check may swap them for each other.
@TLAModel
struct SwapTill {
    enum Filling: String, CaseIterable, Hashable, Sendable {
        case blt, grilledCheese, reuben, hotDog
    }

    enum Buzzer: Int, CaseIterable, Hashable, Sendable {
        case one = 1, two, three
    }

    enum BuzzerState: Hashable, Sendable {
        case onRack
        case out(ordered: Filling)
    }

    struct Sandwich: Hashable, Sendable {
        let number: Buzzer
        let item: Filling
    }

    let menu: Set<Filling>

    private(set) var rack: [Buzzer] = [.one, .two, .three]
    private(set) var buzzers: TotalMap<Buzzer, BuzzerState> = TotalMap(repeating: .onRack)
    private(set) var tickets: [Sandwich] = []
    private(set) var window: Set<Sandwich> = []

    init(menu: Set<Filling>) {
        self.menu = menu
    }

    @Action mutating func order(@In(\Self.menu) _ item: Filling) throws {
        try #when(!rack.isEmpty)
        let number = rack[0]
        rack.remove(at: 0)
        buzzers[number] = .out(ordered: item)
        tickets.append(Sandwich(number: number, item: item))
    }

    @Action mutating func cook() throws {
        try #when(!tickets.isEmpty)
        window.insert(tickets[0])
        tickets.remove(at: 0)
    }

    @Fair(.each) @Action mutating func pickup(_ number: Buzzer) throws {
        try #when(window.contains { sandwich in sandwich.number == number })
        let sandwich = #choose(from: window) { sandwich in sandwich.number == number }
        window.remove(sandwich)
        buzzers[number] = .onRack
        rack = [number] + rack
    }

    @Invariant var rightSandwich: Bool {
        window.allSatisfy { sandwich in buzzers[sandwich.number] == .out(ordered: sandwich.item) }
    }

    @Reachable var allBusy: Bool { rack.isEmpty }

    @Reachable var bothReady: Bool {
        window.contains(Sandwich(number: .one, item: .blt)) && window.contains(Sandwich(number: .two, item: .grilledCheese))
    }

    @AlwaysEventually var windowClears: Bool { window.isEmpty }
}

/// The till, but the kitchen's code favours one filling: it makes a reuben into a BLT.
@TLAModel
struct SwapFavouringTill {
    enum Filling: String, CaseIterable, Hashable, Sendable { case blt, grilledCheese, reuben, hotDog }

    let menu: Set<Filling>
    private(set) var made: [Filling] = []

    init(menu: Set<Filling>) {
        self.menu = menu
    }

    @Action mutating func order(@In(\Self.menu) _ item: Filling) throws {
        try #when(made.count < 2)
        made.append(item == .reuben ? .blt : item)
    }

    @Invariant var noReuben: Bool { !made.contains(.reuben) }
}

/// A till that picks any sandwich off the window, whatever the buzzer: its `#choose` has more than one to pick from.
@TLAModel
struct SwapGrabbingTill {
    enum Filling: String, CaseIterable, Hashable, Sendable { case blt, grilledCheese, reuben, hotDog }

    let menu: Set<Filling>
    private(set) var window: Set<Filling> = []
    private(set) var handed: [Filling] = []

    init(menu: Set<Filling>) {
        self.menu = menu
    }

    @Action mutating func make(@In(\Self.menu) _ item: Filling) throws {
        try #when(window.count < 2 && handed.count < 2)
        window.insert(item)
    }

    @Action mutating func grab() throws {
        try #when(!window.isEmpty)
        let item = #choose(from: window) { _ in true }
        window.remove(item)
        handed.append(item)
    }

    @Invariant var neverMoreThanTwo: Bool { window.count <= 2 }
}

/// A till that writes notes: free text could spell a filling, so nothing is swapped.
@TLAModel
struct SwapNotingTill {
    enum Filling: String, CaseIterable, Hashable, Sendable { case blt, grilledCheese, reuben, hotDog }

    let menu: Set<Filling>
    private(set) var orders: [Filling] = []
    private(set) var note: String = ""

    init(menu: Set<Filling>) {
        self.menu = menu
    }

    @Action mutating func order(@In(\Self.menu) _ item: Filling) throws {
        try #when(orders.count < 2)
        orders.append(item)
        note = "busy"
    }

    @Invariant var shortLine: Bool { orders.count <= 2 }
}

/// The till with a bug a check finds a few steps in: the rack must never run dry, and three orders empty it. Beside
/// it, a claim over whole runs, which a check searches without swaps.
@TLAModel
struct SwapShortRackTill {
    enum Filling: String, CaseIterable, Hashable, Sendable { case blt, grilledCheese, reuben, hotDog }

    enum Buzzer: Int, CaseIterable, Hashable, Sendable {
        case one = 1, two, three
    }

    struct Sandwich: Hashable, Sendable {
        let number: Buzzer
        let item: Filling
    }

    let menu: Set<Filling>

    private(set) var rack: [Buzzer] = [.one, .two, .three]
    private(set) var tickets: [Sandwich] = []
    private(set) var window: Set<Sandwich> = []

    init(menu: Set<Filling>) {
        self.menu = menu
    }

    @Action mutating func order(@In(\Self.menu) _ item: Filling) throws {
        try #when(!rack.isEmpty)
        let number = rack[0]
        rack.remove(at: 0)
        tickets.append(Sandwich(number: number, item: item))
    }

    @Action mutating func cook() throws {
        try #when(!tickets.isEmpty)
        window.insert(tickets[0])
        tickets.remove(at: 0)
    }

    @Fair(.each) @Action mutating func pickup(_ number: Buzzer) throws {
        try #when(window.contains { sandwich in sandwich.number == number })
        let sandwich = #choose(from: window) { sandwich in sandwich.number == number }
        window.remove(sandwich)
        rack = [number] + rack
    }

    @Invariant var rackNeverEmpty: Bool { !rack.isEmpty }

    @AlwaysEventually var windowClears: Bool { window.isEmpty }

    @Invariant var ticketsFit: Bool { tickets.count <= 3 }

    @Invariant var windowFits: Bool { window.count <= 3 }

    /// Names the BLT, so it keeps the BLT in place and gets a search of its own, after the two claims above.
    @Invariant var noBLTCooked: Bool { !window.contains { sandwich in sandwich.item == .blt } }
}

/// Picks the least member, so swapping `a` and `b` changes the pick: the owner the pick names is a violation only for
/// one of them. From the soundness review of #choose over maps (ChooseSymEnum).
@TLAModel
struct SwapLeastMemberTill {
    enum Member: CaseIterable { case b, a }
    private static let members = Set<Member>([.a, .b])
    @Symmetry var memberSymmetry: Set<Member> { Set(Member.allCases) }
    private(set) var owner: Member = #anyOf(Member.allCases)
    private(set) var started = false
    private(set) var pick: Set<Member> = []

    @Action mutating func choose() throws {
        try #when(!started)
        started = true
        pick = [#choose(from: Self.members) { _ in true }]
    }

    @Invariant var ownerPicked: Bool { !started || pick.contains(owner) }
}

/// The same with the least map: the pick leaves out one owner, and only that owner's state is a violation
/// (ChooseSymB in the review).
@TLAModel
struct SwapLeastMapTill {
    enum Member: CaseIterable { case b, a }
    private static let members = Set<Member>([.a, .b])
    private static let flags = Set<Bool>([false, true])
    @Symmetry var memberSymmetry: Set<Member> { Set(Member.allCases) }
    private(set) var owner: Member = #anyOf(Member.allCases)
    private(set) var started = false
    private(set) var pick: TotalMap<Member, Bool> = TotalMap(repeating: false)

    private var least: TotalMap<Member, Bool> {
        #choose(from: TotalMap<Member, Bool>.all(from: Self.members, to: Self.flags)) { m in Self.members.contains { m[$0] } }
    }

    @Action mutating func choose() throws {
        try #when(!started)
        started = true
        pick = least
    }

    @Invariant var ownerLeftOut: Bool { !started || !pick[owner] }
}

/// Only the holder knows that a BLT matters. The owned shelf records every
/// delivery without distinguishing fillings.
@TLAModel
struct SwapCounter {
    enum Filling: String, CaseIterable, Hashable, Sendable { case blt, grilledCheese, reuben }

    @TLAModel
    struct Shelf {
        private(set) var stocked = false

        @Action mutating func fill() { stocked = true }
    }

    @Owned private(set) var shelf = Shelf()
    private(set) var order: [Filling] = []

    @Action mutating func place(_ filling: Filling) {
        shelf.fill()
        order = [filling]
    }

    @Invariant var bltOnShelf: Bool { !order.contains(.blt) || shelf.stocked }
}

/// The two settings produce the same reachable states. Only one reaches
/// a nonunique deterministic selection before refusing the action.
@TLAModel
struct SwapRefusingTill {
    enum Filling: String, CaseIterable, Hashable, Sendable { case blt, reuben }
    let menu: Set<Filling>
    let inspect: Bool
    private(set) var order: Set<Filling> = []

    init(menu: Set<Filling>, inspect: Bool) {
        self.menu = menu
        self.inspect = inspect
    }

    @Action mutating func cook() throws {
        try #when(order.isEmpty)
        let item = try #oneOf(menu)
        order.insert(item)
    }

    @Action mutating func reject() throws {
        try #when(inspect && !menu.isEmpty)
        let item = #choose(from: menu) { _ in true }
        try #when(!menu.contains(item))
        order.insert(item)
    }

    @Invariant var oneAtATime: Bool { order.count <= 1 }
}
