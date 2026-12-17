import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
@testable import SwiftTLAModelExpansion

/// A client names the model macro of its own plugin. SwiftTLA's markers and source compiler see only that spelling.
struct ClientModelMacroTests {
    private struct ClientPlugin: ModelExpansion {
        static var linked: [any TLALinked.Type] { standardLinkedDeclarations }
    }

    /// Expands the markers as the built-in plugin does, without the client's model macro.
    private static func markerDiagnostics(_ source: String) -> [String] {
        let file = Parser.parse(source: source)
        let context = BasicMacroExpansionContext()
        let markers = MacroExpansionHost.macros.filter { ["Action", "Invariant", "TLAName", "TLADomain"].contains($0.key) }
        _ = file.expand(macroSpecs: markers, contextGenerator: { node in
            BasicMacroExpansionContext(sharingWith: context, lexicalContext: node.allMacroLexicalContexts())
        }, indentationWidth: .spaces(4))
        return context.diagnostics.map(\.message)
    }

    private static func office(_ attributes: String) -> String {
        """
        \(attributes) struct TicketOffice {
            var sold: Int = 0
            @Action("sell") mutating func sell(@In(1...2) seats: Int) {
                require(sold == 0)
                sold = seats
            }
            @Invariant("seatLimit") var seatLimit: Bool { sold <= 2 }
        }
        """
    }

    @Test("Markers accept a model macro declared by a client", arguments: [
        "@TicketModel", #"@TicketModel(named: "BoxOffice")"#, "@TicketBooking.TicketModel", "@MainActor @TicketModel"
    ])
    func markersAcceptClientModel(attributes: String) {
        let members = """
            @TLADomain(1...3) let limit: Int
            @TLAName("Open") var open: Bool = true
            enum Phase: String { @TLAName("Waiting") case waiting }
            """
        let source = Self.office(attributes).replacingOccurrences(of: "var sold: Int = 0", with: "var sold: Int = 0\n" + members)
        let diagnostics = Self.markerDiagnostics(source)
        #expect(diagnostics.isEmpty, "\(diagnostics)")
    }

    @Test("Markers outside a possible model struct are rejected", arguments: [
        "struct Office", "@MainActor struct Office", "@available(macOS 14, *) struct Office", "@frozen public struct Office",
        "@_TLARecordValue struct Office", "@SwiftTLADeclarations.TLAShared struct Office",
        "@TicketModel enum Office", "@TicketModel final class Office", "extension Office"
    ])
    func markersRejectOtherOwners(owner: String) {
        let action = Self.markerDiagnostics("\(owner) { @Action(\"sell\") mutating func sell() {} }")
        #expect(action.count == 1)
        #expect(action.first?.contains("Put @Action on a mutating method of a @TLAModel struct.") == true)
        let invariant = Self.markerDiagnostics("\(owner) { @Invariant(\"open\") var open: Bool { true } }")
        #expect(invariant.count == 1)
        #expect(invariant.first?.contains("Put @Invariant on a Bool property of a @TLAModel struct.") == true)
    }

    @Test("A marker with no enclosing declaration is rejected")
    func markerRejectsFileScope() {
        let diagnostics = Self.markerDiagnostics("@Action(\"sell\") func sell() {}")
        #expect(diagnostics.count == 1)
        #expect(diagnostics.first?.contains("Put @Action on a mutating method of a @TLAModel struct.") == true)
    }

    @Test("The source compiler reads a client model's formal name", arguments: ["", "@MainActor ", "@Observable "])
    func sourceCompilerReadsClientArguments(otherAttribute: String) throws {
        let source = Self.office(otherAttribute + #"@TicketModel(named: "BoxOffice")"#)
        let rendered = try CompiledModel(source: source, declarationNamed: "TicketOffice").render()
        #expect(rendered.tlaBundle.root.name == "BoxOffice")
        #expect(rendered.invariantNames.contains("seatLimit"))
    }

    @Test("A client's plugin reads its model arguments")
    func pluginReadsClientArguments() throws {
        let (members, messages) = try Self.pluginMembers(Self.office("@TicketModel(refinementTarget: true)"))
        #expect(messages.isEmpty, "\(messages)")
        #expect(members.contains("SwiftTLA.ParameterlessGeneratedModel"))
    }

    @Test("A client's plugin rejects a model that is not a struct")
    func pluginRejectsReferenceModel() throws {
        let (members, messages) = try Self.pluginMembers("@TicketModel final class TicketOffice {}")
        #expect(members.isEmpty)
        #expect(messages.count == 1)
        #expect(messages.first?.contains("@TLAModel requires a struct.") == true)
    }

    private static func pluginMembers(_ source: String) throws -> (members: String, messages: [String]) {
        let item = try #require(Parser.parse(source: source).statements.first?.item)
        let declaration = try #require(item.asProtocol(DeclGroupSyntax.self))
        let attribute = try #require(declaration.attributes.first?.as(AttributeSyntax.self))
        let context = BasicMacroExpansionContext()
        let members = try ClientPlugin.expansion(of: attribute, providingMembersOf: declaration, conformingTo: [], in: context)
        return (members.map(\.description).joined(separator: "\n"), context.diagnostics.map(\.message))
    }
}
