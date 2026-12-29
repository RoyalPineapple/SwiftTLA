import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import Testing
@testable import SwiftTLAModelExpansion

struct InvariantQueryCollisionTests {
    private func model(_ members: String) throws -> StructDeclSyntax {
        let file = Parser.parse(source: """
            @TLAModel struct Ticket {
                private(set) var booked = false
                \(members)
            }
            """)
        return try #require(file.statements.first?.item.as(StructDeclSyntax.self))
    }

    private func expansion(_ members: String) throws -> BasicMacroExpansionContext {
        let declaration = try model(members)
        let attribute = try #require(declaration.attributes.first?.as(AttributeSyntax.self))
        let context = BasicMacroExpansionContext()
        let generated = try MacroExpansionHost.ModelMacro.expansion(of: attribute, providingMembersOf: declaration,
            conformingTo: [], in: context)
        #expect(generated.isEmpty == !context.diagnostics.isEmpty)
        return context
    }

    @Test(arguments: [
        ("Invariant", "typealias Invariant = Int", "@Invariant var available: Bool { !booked }"),
        ("satisfiesAll", "private(set) var satisfiesAll = true", "@Invariant var available: Bool { !booked }"),
        ("CheckedInvariant", "typealias CheckedInvariant = Int", """
            @Process private static func run() async throws { try await sell() }
            @Step private mutating func sell() { booked = true }
            @Invariant var consistent: Bool { (position == .finished) == booked }
            """),
        ("CheckedInvariant", "typealias CheckedInvariant = Int", """
            @Action mutating func sell() throws { try #when(!booked); booked = true }
            @Invariant var canSell: Bool { isEnabled(.action(.sell)) }
            """)
    ])
    func pointsToTheAuthoredName(name: String, conflict: String, body: String) throws {
        let context = try expansion(conflict + "\n" + body)
        let diagnostic = try #require(context.diagnostics.first)
        #expect(diagnostic.node.trimmedDescription == name)
        #expect(diagnostic.message == "Rename '\(name)'. SwiftTLA generates this name for invariant queries.")
    }

    @Test func onlyGeneratedSelectorsReserveNames() throws {
        let context = try expansion("""
            typealias Invariant = Int
            typealias SnapshotInvariant = Int
            typealias MachineInvariant = Int
            @Action mutating func sell() throws { try #when(!booked); booked = true }
            @Invariant var canSell: Bool { isEnabled(.action(.sell)) }
            """)
        #expect(context.diagnostics.isEmpty)
    }

    @Test func onlyTheGeneratedOverloadConflicts() throws {
        let receiver = try model("public func satisfies(_ invariant: Invariant) -> Bool { true }")
        let method = try #require(receiver.memberBlock.members.last?.decl)
        let unrelated = try model("""
            func satisfies(_ n: Int) -> Bool { n > 0 }
            func satisfies(_ value: CheckedInvariant) throws -> Bool { true }
            func satisfies(value: Invariant) -> Bool { true }
            static func satisfies(_ value: Invariant) -> Bool { true }
            """)
        #expect(InvariantQueryCollision.first(in: unrelated, generated: [method]) == nil)
        let duplicate = try model("func satisfies(_ value: Ticket.Invariant) -> Swift.Bool { false }")
        #expect(InvariantQueryCollision.first(in: duplicate, generated: [method])?.text == "satisfies")
    }
}
