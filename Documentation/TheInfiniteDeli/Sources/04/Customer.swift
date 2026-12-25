import DeliMenu
import SwiftTLA
import SwiftTLAMacros

/// Someone off the street. They know what they want, and how many turns it takes them to notice a buzz.
@TLAModel
struct Customer {
    /// Where a customer is in their visit.
    enum Visit: String, CaseIterable, Hashable, Sendable {
        case outside
        case inLine
        case atCounter
        case waiting
        case buzzed
        case atWindow
        case done
    }

    @Outputs
    enum Output: Hashable, Sendable {
        case pickup(number: Buzzer)
        case leave
    }

    private(set) var visit: Visit = .outside
    /// What they came in for: nothing yet, then one filling.
    private(set) var wants: Set<MenuItem> = []
    /// How many turns it takes them to notice a buzz.
    private(set) var attention = 0
    /// The buzzer in their hand, if any.
    private(set) var inHand: [Buzzer] = []
    /// Turns left before they notice the buzz.
    private(set) var daydream = 0
    /// What they ate: nothing yet, then one sandwich.
    private(set) var ate: Set<MenuItem> = []

    @Action mutating func walkIn(wanting item: MenuItem, @In(0...1) attention turns: Int) {
        visit = .inLine
        wants = [item]
        attention = turns
    }

    @Action mutating func stepUp() {
        visit = .atCounter
    }

    @Action mutating func handed(_ number: Buzzer) {
        visit = .waiting
        inHand = [number]
    }

    @Action mutating func eightySixed() {
        visit = .done
    }

    @Action mutating func buzz() {
        visit = .buzzed
        daydream = attention
    }

    @Action mutating func eat(_ item: MenuItem) {
        visit = .done
        inHand = []
        ate = [item]
    }

    @Process private static func visitTheDeli() async throws {
        try await collect()
        try await leave()
    }

    /// Wait for the buzz, or for the bad news. Then go to the window.
    @Step private mutating func collect() throws {
        try #when(visit == .done || (visit == .buzzed && daydream == 0))
        if visit == .buzzed && !inHand.isEmpty {
            visit = .atWindow
            outputs.pickup(number: inHand[0])
        }
    }

    @Step private mutating func leave() throws {
        try #when(visit == .done)
        outputs.leave()
    }

    /// Somewhere else in their head, a turn at a time.
    @Process private static func mind() async throws {
        while true {
            try await lookUp()
        }
    }

    @Step private mutating func lookUp() throws {
        try #when(visit == .buzzed && daydream > 0)
        daydream -= 1
    }

    @Reachable var leftHungry: Bool {
        visit == .done && ate.isEmpty
    }

    /// Nobody walks out with a sandwich they didn't ask for.
    @Invariant var gotWhatTheyAskedFor: Bool {
        ate.isSubset(of: wants)
    }
}

/// The street outside: the deli, and whoever has walked in.
@TLAModel
struct Street {
    @Outputs
    enum Output: Hashable, Sendable {
        case fed(item: MenuItem)
        case turnedAway(item: MenuItem)
    }

    /// A buzzer, and the customer holding it.
    struct Holder: Hashable, Sendable, FormalCollectionElement {
        let number: Buzzer
        let id: MemberID<Customer>
    }

    /// A place in line: who, and what they are going to ask for.
    struct Place: Hashable, Sendable, FormalCollectionElement {
        let id: MemberID<Customer>
        let wants: MenuItem
    }

    let menu: Set<MenuItem>

    @Owned private(set) var deli: Deli
    @Owned private(set) var customers: [MemberID<Customer>: Customer] = [:]
    /// Who is waiting to order, first come first served.
    private(set) var line: [Place] = []
    /// Who is standing at the counter. One at a time.
    private(set) var atCounter: [MemberID<Customer>] = []
    /// Who is holding which buzzer.
    private(set) var holders: [Holder] = []
    /// Buzzers held up at the to-go window, first come first served.
    private(set) var atWindow: [Buzzer] = []

    init(menu: Set<MenuItem>) {
        self.menu = menu
        self.deli = Deli(menu: menu)
    }

    /// Someone walks in, wanting something, with some attention span.
    @Action mutating func walkIn(_ id: MemberID<Customer>, @In(\Self.menu) wants: MenuItem, @In(0...1) attention: Int) throws {
        try #when(customers[id] == nil)
        customers[id] = Customer()
        customers[id]?.walkIn(wanting: wants, attention: attention)
        line.append(Place(id: id, wants: wants))
    }

    /// The cashier calls the next person in line, when a buzzer is free.
    @Fair @Action mutating func nextPlease() throws {
        try #when(atCounter.isEmpty && !line.isEmpty)
        let next = line[0]
        try deli.order(next.wants)
        line.remove(at: 0)
        atCounter = [next.id]
        customers[next.id]?.stepUp()
    }

    /// The clerk at the window takes the next buzzer and hands over the bag.
    @Fair(.strong) @Action mutating func handOver() throws {
        try #when(!atWindow.isEmpty)
        try deli.pickup(atWindow[0])
        atWindow.remove(at: 0)
    }

    @Outputs(of: \Self.customers)
    private mutating func customerSaid(_ output: Customer.Output, from id: MemberID<Customer>) {
        switch output {
        case .pickup(let number):
            atWindow.append(number)
        case .leave:
            customers[id] = nil
        }
    }

    @Outputs(of: \Self.deli)
    private mutating func deliSaid(_ output: Deli.Output) throws {
        switch output {
        case .buzzer(let number):
            if !atCounter.isEmpty {
                customers[atCounter[0]]?.handed(number)
                holders.append(Holder(number: number, id: atCounter[0]))
            }
            atCounter = []
        case .eightySixed(let item):
            outputs.turnedAway(item: item)
            if !atCounter.isEmpty {
                customers[atCounter[0]]?.eightySixed()
            }
            atCounter = []
        case .ready(let number):
            let holder = holders.filter { holder in holder.number == number }
            if !holder.isEmpty {
                customers[holder[0].id]?.buzz()
            }
        case .sandwich(let number, let item):
            outputs.fed(item: item)
            let holder = holders.filter { holder in holder.number == number }
            if !holder.isEmpty {
                customers[holder[0].id]?.eat(item)
            }
            holders = holders.filter { holder in holder.number != number }
        }
    }
}
