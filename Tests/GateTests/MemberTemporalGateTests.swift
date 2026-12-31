import SwiftTLAGateCore
import Testing

struct MemberTemporalGateTests {
    static let kitchen = """
        @TLAModel struct Kitchen {
            @Outputs enum Call: Sendable { case ready(buzzer: Int) }
            private(set) var tickets: [Int] = START
            @Action mutating func accept(@In(1...2) buzzer: Int) { tickets.append(buzzer) }
            @Process private mutating func cook() async throws {
                while true { try await serve() }
            }
            @Step private mutating func serve() throws {
                try #when(!tickets.isEmpty)
                outputs.ready(buzzer: tickets[0])
                tickets.remove(at: 0)
            }
            @AlwaysEventually var railClears: Bool { tickets.isEmpty }
        }
        @TLAModel struct Till {
            @Linked var kitchen = Kitchen()
            private(set) var called = 0
            @Action mutating func order(@In(1...2) buzzer: Int) throws { try $kitchen.send(.accept(buzzer: buzzer)) }
            @Outputs(of: \\Self.$kitchen)
            private mutating func receive(_ call: Kitchen.Call) {
                switch call {
                case .ready(let buzzer): called = buzzer
                }
            }
        }
        """

    @Test func aLinkedMembersTemporalClaimIsTheHoldersPropertyNamedAfterTheMember() throws {
        let result = Gate.check(source: Self.kitchen.replacingOccurrences(of: "START", with: "[]"), file: "Till.swift")
        let till = try #require(result.models.first { $0.name.swift == "Till" }, "\(result.diagnostics.map(\.message))")
        #expect(till.temporals.map(\.name.swift) == ["kitchen.railClears"])
        #expect(till.temporals.map(\.name.tla) == ["kitchen_railClears"])
    }

    @Test func fixedLinkedReceiverBindsItsStartBeforeLiftingItsClaim() throws {
        let result = Gate.check(source: Self.kitchen.replacingOccurrences(of: "START", with: "#anyOf([[], [1]])"), file: "Till.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let till = try #require(result.models.first { $0.name.swift == "Till" })
        let field = try #require(till.fields.first { $0.name.swift == "$kitchen" })
        #expect(field.name.tla == "kitchen")
        guard case .anyOf = field.start else {
            Issue.record("The receiver lost its initial choice of tickets")
            return
        }
        #expect(till.temporals.map(\.name.swift) == ["kitchen.railClears"])
    }
}
