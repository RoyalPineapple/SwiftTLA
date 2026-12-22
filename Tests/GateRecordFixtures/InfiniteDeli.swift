import SwiftTLA
import SwiftTLAMacros

/// The deli at closing time: three customers take a number, the counter calls the numbers in order, and once everyone
/// has eaten, the staff get a moment to rest.
@TLAModel
package struct Deli {
    package enum Customer: CaseIterable, Hashable, Sendable { case ann, bo, cy }

    private(set) package var tickets: [Customer: Int] = [:]
    private(set) package var fed: Set<Customer> = []
    private(set) package var nextTicket = 7
    private(set) package var nowServing = 7

    @Fair(.each) @Action package mutating func takeANumber(_ customer: Customer) throws {
        try #when(!tickets.keys.contains(customer) && !fed.contains(customer))
        tickets[customer] = nextTicket
        nextTicket += 1
    }

    @Fair(.each) @Action package mutating func serve(_ customer: Customer) throws {
        try #when(tickets[customer] == nowServing)
        tickets.removeValue(forKey: customer)
        fed.insert(customer)
        nowServing += 1
    }

    @Invariant package var servesCustomersInOrder: Bool { nowServing >= previous.nowServing }

    @Eventually package var everyoneEats: [Customer: Bool] {
        Dictionary(uniqueKeysWithValues: Customer.allCases.map { customer in (customer, fed.contains(customer)) })
    }

    @AlwaysEventually package var staffGetABreak: Bool { nowServing == nextTicket }
}

/// The same deli with one planted bug: after 7 the counter calls 9.
@TLAModel
package struct SkippingDeli {
    package enum Customer: CaseIterable, Hashable, Sendable { case ann, bo, cy }

    private(set) package var tickets: [Customer: Int] = [:]
    private(set) package var fed: Set<Customer> = []
    private(set) package var nextTicket = 7
    private(set) package var nowServing = 7

    @Fair(.each) @Action package mutating func takeANumber(_ customer: Customer) throws {
        try #when(!tickets.keys.contains(customer) && !fed.contains(customer))
        tickets[customer] = nextTicket
        nextTicket += 1
    }

    @Fair(.each) @Action package mutating func serve(_ customer: Customer) throws {
        try #when(tickets[customer] == nowServing)
        tickets.removeValue(forKey: customer)
        fed.insert(customer)
        if nowServing == 7 {
            nowServing = 9
        } else {
            nowServing += 1
        }
    }

    @Invariant package var servesCustomersInOrder: Bool { nowServing >= previous.nowServing }

    @Eventually package var everyoneEats: [Customer: Bool] {
        Dictionary(uniqueKeysWithValues: Customer.allCases.map { customer in (customer, fed.contains(customer)) })
    }
}

/// The deli that never closes: whoever has eaten gets hungry again and joins the back of the line. The counter shouts
/// "who's next?" and serves whoever answers first.
@TLAModel
package struct ShoutingInfiniteDeli {
    package enum Customer: CaseIterable, Hashable, Sendable { case ann, bo, cy }

    private(set) package var line: [Customer] = []

    @Fair(.each) @Action package mutating func getInLine(_ customer: Customer) throws {
        try #when(!line.contains(customer))
        line.append(customer)
    }

    @Fair @Action package mutating func serve(_ customer: Customer) throws {
        try #when(line.contains(customer))
        line = line.filter { $0 != customer }
    }

    @AlwaysEventually package var everyoneEats: [Customer: Bool] {
        Dictionary(uniqueKeysWithValues: Customer.allCases.map { customer in (customer, !line.contains(customer)) })
    }

    @AlwaysEventually package var staffGetABreak: Bool { line.isEmpty }
}

/// The deli that never closes, where a ticket is a place in line: the counter serves the front of the line.
@TLAModel
package struct InfiniteDeli {
    package enum Customer: CaseIterable, Hashable, Sendable { case ann, bo, cy }

    private(set) package var line: [Customer] = []

    @Fair(.each) @Action package mutating func getInLine(_ customer: Customer) throws {
        try #when(!line.contains(customer))
        line.append(customer)
    }

    @Fair @Action package mutating func serveNext() throws {
        try #when(!line.isEmpty)
        line = Array(line.dropFirst())
    }

    @AlwaysEventually package var everyoneEats: [Customer: Bool] {
        Dictionary(uniqueKeysWithValues: Customer.allCases.map { customer in (customer, !line.contains(customer)) })
    }

    @AlwaysEventually package var staffGetABreak: Bool { line.isEmpty }
}
