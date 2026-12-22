import SwiftTLAExport
import SwiftTLAGateCore
import Testing

/// A temporal mark on a `[Id: Bool]` property makes one claim per id: `@Eventually var everyoneEats: [Int: Bool]` over a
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
        ("@Eventually var everyoneEats: [Int: Bool] { "
            + "Dictionary(uniqueKeysWithValues: Self.customers.map { customer in (customer, served.contains(customer)) }) }",
         "@Temporal func everyoneEats(@In(\\Self.customers) customer: Int) -> TemporalProperty { "
            + ".eventually(served.contains(customer)) }",
         "everyoneEats == \\A customer \\in customers : <>(customer \\in served)"),
        ("@AlwaysEventually var everyoneEats: [Int: Bool] { "
            + "Dictionary(uniqueKeysWithValues: Self.customers.map { customer in (customer, served.contains(customer)) }) }",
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

    private static let fixedForm: String = "A claim per id gives one Bool for each id of a fixed set: "
        + "`Dictionary(uniqueKeysWithValues: customers.map { customer in (customer, condition) })`. The ids come from "
        + "settings, constants or a type's cases, so every state has the same ones."
    private static let fromState: String = "@Eventually var everyoneEats: [Int: Bool] { "
        + "Dictionary(uniqueKeysWithValues: served.map { customer in (customer, customer > 1) }) }"
    private static let literal: String = "@Eventually var everyoneEats: [Int: Bool] { [1: served.contains(1)] }"
    private static let leadsTo: String = "@LeadsTo(from: \\Self.waiting) var everyoneEats: [Int: Bool] { "
        + "Dictionary(uniqueKeysWithValues: Self.customers.map { customer in (customer, served.contains(customer)) }) }\n"
        + "var waiting: Bool { served.isEmpty }"
    private static let leadsToForm: String = "@LeadsTo requires the Bool it starts from and an instance "
        + "`var name: Bool { ... }` with only a getter: `@LeadsTo(from: \\Self.waiting) var served: Bool { ... }`."

    @Test(arguments: [(fromState, fixedForm), (literal, fixedForm), (leadsTo, leadsToForm)])
    func idsThatCouldChangeAreRefused(claim: String, message: String) {
        let result = Gate.check(source: Self.source(claim), file: "Deli.swift")
        #expect(result.diagnostics.map(\.message).contains(message), "\(result.diagnostics.map(\.message))")
    }
}
