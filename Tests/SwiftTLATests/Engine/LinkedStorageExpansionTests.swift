import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import Testing
@testable import SwiftTLAModelExpansion

@Suite("Linked doors in generated Swift")
struct LinkedStorageExpansionTests {
    private func expand(_ source: String) throws -> StructDeclSyntax {
        let context = BasicMacroExpansionContext()
        let expanded = try MacroExpansionHost.expandEngineSource(Parser.parse(source: source), in: context)
        try #require(context.diagnostics.isEmpty, "\(context.diagnostics.map(\.message))")
        let file = Parser.parse(source: expanded)
        try #require(!file.hasError)
        return try #require(file.statements.first?.item.as(StructDeclSyntax.self))
    }

    private func field(_ name: String, in block: MemberBlockSyntax) throws -> PatternBindingSyntax {
        let matches = block.members.compactMap { $0.decl.as(VariableDeclSyntax.self) }.flatMap(\.bindings)
            .filter { $0.pattern.trimmedDescription == name }
        try #require(matches.count == 1, "Expected exactly one \(name)")
        return try #require(matches.first)
    }

    private func getter(_ field: PatternBindingSyntax) -> ExprSyntax? {
        guard case .getter(let body)? = field.accessorBlock?.accessors, body.count == 1,
              case .expr(let expression)? = body.first?.item else { return nil }
        return expression
    }

    private func storage(_ name: String, type: String, in model: StructDeclSyntax) throws -> PatternBindingSyntax {
        let backing = try field("_" + name, in: model.memberBlock)
        let door = try field("$" + name, in: model.memberBlock)
        #expect(backing.accessorBlock == nil)
        #expect(backing.typeAnnotation?.type.trimmedDescription == "SwiftTLA.LinkedDoor<\(type)>")
        #expect(getter(door)?.as(DeclReferenceExprSyntax.self)?.baseName.text == "_" + name)
        return backing
    }

    @Test("An injected link starts with its required role")
    func requiredDoor() throws {
        let client = try expand("""
            @TLAModel
            struct Client {
                @Linked var inventory: Inventory

                @Action mutating func refresh() throws {
                    try $inventory.send(.refresh)
                }
            }
            """)
        let backing = try storage("inventory", type: "Inventory", in: client)
        let call = try #require(backing.initializer?.value.as(FunctionCallExprSyntax.self))
        #expect(call.calledExpression.trimmedDescription == ".init")
        #expect(call.arguments.count == 1)
        #expect(call.arguments.first?.label?.text == "_requiring")
        #expect(call.arguments.first?.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue == "inventory")
    }

    @Test("A link built in init leaves its backing storage for the authored constructor")
    func configuredDoor() throws {
        let owner = try expand("""
            @TLAModel
            struct MeterOwner {
                let factor: Int
                @Linked(capacity: 3) var service: MeterService

                init(factor: Int) {
                    self.factor = factor
                    service = MeterService(factor: factor)
                }
            }
            """)
        let backing = try storage("service", type: "MeterService", in: owner)
        #expect(backing.initializer == nil)
    }

    @Test("Inline links report only real sends, even when a string names another door")
    func inlineDoors() throws {
        let owner = try expand("""
            @TLAModel
            struct BellOwner {
                @Linked var chime = Chime()
                @Linked var silent = Chime()

                @Action mutating func ring() throws {
                    _ = "$silent"
                    try $chime.send(.ring)
                }
            }
            """)
        for role in ["chime", "silent"] {
            let backing = try storage(role, type: "Chime", in: owner)
            #expect(backing.initializer == nil)
        }
        let enums = owner.memberBlock.members.compactMap { $0.decl.as(EnumDeclSyntax.self) }
        let specification = try #require(enums.first { $0.name.text == "_SwiftTLASystem" })
        let links = try field("_links", in: specification.memberBlock)
        let array = try #require(getter(links)?.as(ArrayExprSyntax.self))
        var producers: [String: [String]] = [:]
        for element in array.elements {
            let call = try #require(element.expression.as(FunctionCallExprSyntax.self))
            let role = try #require(call.arguments.first { $0.label?.text == "role" })
            let name = try #require(role.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue)
            let sources = try #require(call.arguments.first { $0.label?.text == "producers" })
            let values = try #require(sources.expression.as(ArrayExprSyntax.self))
            producers[name] = try values.elements.map { value in
                try #require(value.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue)
            }
        }
        #expect(array.elements.count == 2)
        #expect(producers == ["chime": ["self.ring"], "silent": []])
    }
}
