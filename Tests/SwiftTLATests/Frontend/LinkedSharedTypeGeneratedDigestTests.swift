import Foundation
import SharedTypeFixtures
import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
@testable import SwiftTLA
@testable import SwiftTLACompiler
import SwiftTLAModelExpansion
import Testing

struct LinkedSharedTypeGeneratedDigestTests {
    private struct Host<Phase: TLALinked, Ticket: TLALinked>: ModelExpansion {
        static var linked: [any TLALinked.Type] { TLAStandardLibrary.linked + [Phase.self, Ticket.self] }
    }

    private enum ChangedPhase: TLALinked {
        static var tlaSwiftName: String { SharedPhase.tlaSwiftName }
        static var tlaLinkage: TLALinkage {
            .source(SharedPhase._tlaSource.replacingOccurrences(of: "\"Busy\"", with: "\"Working\""))
        }
    }

    private enum ChangedTicket: TLALinked {
        static var tlaSwiftName: String { SharedTicket.tlaSwiftName }
        static var tlaLinkage: TLALinkage {
            .source(SharedTicket._tlaSource.replacingOccurrences(of: "let count: Int", with: "let amount: Int"))
        }
    }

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

    private func generatedDigest<Expansion: ModelExpansion>(_ host: Expansion.Type, source: String) throws -> String {
        let model = try #require(Parser.parse(source: source).statements.first?.item.as(StructDeclSyntax.self))
        let mark = try #require(model.attributes.first?.as(AttributeSyntax.self))
        let context = BasicMacroExpansionContext()
        let members = try host.expansion(of: mark, providingMembersOf: model, conformingTo: [], in: context)
        try #require(context.diagnostics.isEmpty, "\(context.diagnostics)")
        let witness = try #require(members.compactMap { $0.as(VariableDeclSyntax.self) }.first {
            $0.bindings.first?.pattern.trimmedDescription == "_swiftTLAGeneratedSwift"
        })
        let getter = try #require(witness.bindings.first?.accessorBlock?.getterBody)
        let returned = try #require(getter.last?.item.as(ReturnStmtSyntax.self)?.expression?.as(TupleExprSyntax.self))
        return try #require(returned.elements.first?.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue)
    }

    @Test func changesToUsedSharedTypesAffectOnlyConsumers() throws {
        let original = try generatedDigest(Host<SharedPhase, SharedTicket>.self, source: Self.phaseModel)
        let changedPhase = try generatedDigest(Host<ChangedPhase, SharedTicket>.self, source: Self.phaseModel)
        let changedUnusedTicket = try generatedDigest(Host<SharedPhase, ChangedTicket>.self, source: Self.phaseModel)
        #expect(original != changedPhase)
        #expect(original == changedUnusedTicket)
    }

    @Test func changesToTransitivelyUsedSharedTypesAffectConsumers() throws {
        // SharedTicket refers to SharedPhase even though TicketProbe does not name it.
        let original = try generatedDigest(Host<SharedPhase, SharedTicket>.self, source: Self.ticketModel)
        let changed = try generatedDigest(Host<ChangedPhase, SharedTicket>.self, source: Self.ticketModel)
        #expect(original != changed)
    }
}
