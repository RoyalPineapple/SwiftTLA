import SwiftTLAExport
import SwiftTLAGateCore
import Testing

/// A temporal mark on a `TotalMap<Id, Bool>` makes one claim per id: `@Eventually var everyoneEats: TotalMap<Int, Bool>` over a
/// fixed set of customers is `@Temporal func everyoneEats(@In(\Self.customers) customer: Int)`, each customer's own
/// promise, and not one promise that they all eat at once.
struct PerIdMarkGateTests {
    private static func source(_ claim: String) -> String {
        """
        @TLAModel struct Deli {
            static let customers: Set<Int> = [1, 2, 3]
            private(set) var served: Set<Int> = []
            @Fair @Action mutating func serve(@In(\\Self.customers) customer: Int) throws {
                try #when(!served.contains(customer))
                served.insert(customer)
            }
            \(claim)
        }
        """
    }

    @Test(arguments: [
        ("@Eventually var everyoneEats: TotalMap<Int, Bool> { "
            + "TotalMap(keys: Self.customers) { customer in served.contains(customer) } }",
         "@Temporal func everyoneEats(@In(\\Self.customers) customer: Int) -> TemporalProperty { "
            + ".eventually(served.contains(customer)) }",
         "everyoneEats == \\A customer \\in customers : <>(customer \\in served)"),
        ("@AlwaysEventually var everyoneEats: TotalMap<Int, Bool> { "
            + "TotalMap(keys: Self.customers) { customer in served.contains(customer) } }",
         "@Temporal func everyoneEats(@In(\\Self.customers) customer: Int) -> TemporalProperty { "
            + ".alwaysEventually(served.contains(customer)) }",
         "everyoneEats == \\A customer \\in customers : []<>(customer \\in served)"),
    ])
    func aMarkPerIdIsOneClaimForEachId(marked: String, written: String, line: String) throws {
        let mark = Gate.check(source: Self.source(marked), file: "Deli.swift")
        let formula = Gate.check(source: Self.source(written), file: "Deli.swift")
        try #require(mark.diagnostics.isEmpty, "\(mark.diagnostics)")
        try #require(formula.diagnostics.isEmpty, "\(formula.diagnostics)")
        let model = try #require(mark.models.first)
        let twin = try #require(formula.models.first)
        #expect(model.temporals.count == 1)
        #expect(model.temporals.first?.parameters.count == 1)
        let module = try model.exported()
        let expected = try twin.exported()
        #expect(module.tla == expected.tla)
        #expect(module.configuration == expected.configuration)
        #expect(module.tla.contains(line), "\(module.tla)")
    }

    private static let finiteKeys: String = "Ids read from state need a key type with finitely many values: Bool or an "
        + "enum without payloads."
    private static let intIdsFromState: String = "@Eventually var everyoneEats: [Int: Bool] { "
        + "Dictionary(uniqueKeysWithValues: served.map { customer in (customer, customer > 1) }) }"
    private static let literal: String = "@Eventually var everyoneEats: [Int: Bool] { [1: served.contains(1)] }"
    private static let leadsTo: String = "@LeadsTo(from: \\Self.waiting) var everyoneEats: TotalMap<Int, Bool> { "
        + "TotalMap(keys: Self.customers) { customer in served.contains(customer) } }\n"
        + "var waiting: Bool { served.isEmpty }"
    private static let leadsToForm: String = "@LeadsTo requires the Bool it starts from and an instance "
        + "`var name: Bool { ... }` with only a getter: `@LeadsTo(from: \\Self.waiting) var served: Bool { ... }`."

    /// Customers come in and join the line, and leave it when served; who has come in changes from state to state.
    private static func line(_ claim: String) -> String {
        """
        @TLAModel struct Line {
            enum Customer: CaseIterable { case ann, bo }
            private(set) var line: [Customer] = []
            private(set) var arrived: Set<Customer> = []
            private(set) var fed: Set<Customer> = []
            @Action mutating func join(customer: Customer) throws {
                try #when(!arrived.contains(customer))
                arrived.insert(customer)
                line = line + [customer]
            }
            @Fair @Action mutating func serve(customer: Customer) throws {
                try #when(line.contains(customer))
                line = line.filter { $0 != customer }
                fed.insert(customer)
            }
            \(claim)
        }
        """
    }

    /// An id that ever shows up is later present with its Bool true: `(<>present) => <>(present /\ P)` for each id.
    @Test func eventuallyOverIdsFromStateIsOncePresent() throws {
        let claim = "@Eventually var everyoneEats: [Customer: Bool] { "
            + "Dictionary(uniqueKeysWithValues: arrived.map { customer in (customer, fed.contains(customer)) }) }"
        let result = Gate.check(source: Self.line(claim), file: "Line.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let temporal = try #require(model.temporals.first)
        guard case .eventuallyIfEver = temporal.shape else { Issue.record("\(temporal.shape)"); return }
        let module = try model.exported()
        #expect(module.tla.contains("everyoneEats == \\A customer \\in {ann, bo} : "
            + "<>(customer \\in arrived) => <>(customer \\in arrived /\\ customer \\in fed)"), "\(module.tla)")
    }

    /// Without keys the map has one entry for each case of the key type, and the closure may leave its parameter unnamed.
    @Test(arguments: ["TotalMap { customer in fed.contains(customer) }", "TotalMap { fed.contains($0) }",
                      "SwiftTLA.TotalMap<Customer, Bool> { customer in return fed.contains(customer) }",
                      "TotalMap(keys: Customer.allCases) { customer in fed.contains(customer) }",
                      "TotalMap(keys: Customer.allCases, { customer in fed.contains(customer) })"])
    func theIdsMayBeEveryCase(map: String) throws {
        let result = Gate.check(source: Self.line("@Eventually var everyoneEats: TotalMap<Customer, Bool> { \(map) }"), file: "Line.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let module = try #require(result.models.first).exported()
        #expect(module.tla.contains(": <>("), "\(module.tla)")
        #expect(!module.tla.contains("=> <>"), "\(module.tla)")
    }

    @Test(arguments: [
        "@AlwaysEventually var everyoneEats: [Customer: Bool] { "
            + "Dictionary(uniqueKeysWithValues: arrived.map { customer in (customer, fed.contains(customer)) }) }",
        "@EventuallyAlways var everyoneEats: [Customer: Bool] { "
            + "Dictionary(uniqueKeysWithValues: arrived.map { customer in (customer, fed.contains(customer)) }) }",
        "@Eventually var everyoneEats: TotalMap<Customer, Bool> { TotalMap(keys: arrived) { customer in fed.contains(customer) } }",
        "@Eventually var everyoneEats: [Customer: Bool] { "
            + "Dictionary(uniqueKeysWithValues: Customer.allCases.map { customer in (customer, fed.contains(customer)) }) }",
    ])
    func fixedIdsAreATotalMapAndIdsFromStateADictionary(claim: String) {
        let result = Gate.check(source: Self.line(claim), file: "Line.swift")
        #expect(result.diagnostics.map(\.message).contains(Gate.PerIdClaim.fixedForm), "\(result.diagnostics.map(\.message))")
    }

    @Test(arguments: [(intIdsFromState, finiteKeys), (literal, Gate.PerIdClaim.form), (leadsTo, leadsToForm)])
    func perIdClaimsOutsideTheFormAreRefused(claim: String, message: String) {
        let result = Gate.check(source: Self.source(claim), file: "Deli.swift")
        #expect(result.diagnostics.map(\.message).contains(message), "\(result.diagnostics.map(\.message))")
    }
}
