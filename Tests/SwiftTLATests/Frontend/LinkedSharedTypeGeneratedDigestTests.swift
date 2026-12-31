import Testing

struct LinkedSharedTypeGeneratedDigestTests {
    private static let phaseModel = """
        @TLAModel struct PhaseProbe {
            private(set) var phase: SharedPhase = SharedPhase.idle

            @Action mutating func start() throws {
                try #when(phase == SharedPhase.idle)
                phase = SharedPhase.busy
            }
        }
        """

    private static let ticketModel = """
        @TLAModel struct TicketProbe {
            let ticket: SharedTicket
            private(set) var count = 0

            @Action mutating func record() { count = ticket.count }
        }
        """

    private static func digest(
        of source: String, busy: String = "Busy", field: String = "count"
    ) throws -> DependencyIdentity {
        let phase = """
            @TLAShared public enum SharedPhase: String, CaseIterable, Sendable, FormalCollectionElement {
                case idle, busy = "\(busy)"
            }
            """
        let ticket = """
            @TLAShared public struct SharedTicket: Hashable, Sendable, FormalCollectionElement {
                public let owner: SharedPhase
                public let \(field): Int
            }
            """
        return try DependencyIdentity(source, libraries: [phase, ticket])
    }

    @Test func changesToUsedSharedTypesAffectOnlyConsumers() throws {
        let original = try Self.digest(of: Self.phaseModel)
        let changedPhase = try Self.digest(of: Self.phaseModel, busy: "Working")
        let changedUnusedTicket = try Self.digest(of: Self.phaseModel, field: "amount")
        #expect(original.checked != changedPhase.checked)
        #expect(original.generated != changedPhase.generated)
        #expect(original == changedUnusedTicket)
    }

    @Test func changesToTransitivelyUsedSharedTypesAffectConsumers() throws {
        // SharedTicket refers to SharedPhase even though TicketProbe does not name it.
        let original = try Self.digest(of: Self.ticketModel)
        let changed = try Self.digest(of: Self.ticketModel, busy: "Working")
        #expect(original.checked != changed.checked)
        #expect(original.generated != changed.generated)
    }
}
