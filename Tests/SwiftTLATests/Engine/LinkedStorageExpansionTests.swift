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

    @Test("An escaped member name gives plain storage, accessor and role names", arguments: [
        ("@Linked var `class` = Chime()", ["private var _class: SwiftTLA.LinkedDoor<Chime>",
            "var $class: SwiftTLA.LinkedDoor<Chime> { _class }"], "_class = SwiftTLA.LinkedDoor(initialValue, role: \"class\")"),
        ("@Owned private(set) var `class` = Bell()", ["private var _class: Bell"], "_swiftTLATakeOutputs_class()")
    ])
    func escapedMemberName(source: String, peers: [String], accessor: String) throws {
        let variable = try #require(Parser.parse(source: source).statements.first?.item.as(VariableDeclSyntax.self))
        let mark = try #require(variable.attributes.first?.as(AttributeSyntax.self))
        let context = BasicMacroExpansionContext()
        let linked = mark.attributeName.trimmedDescription == "Linked"
        let declarations = try linked
            ? MacroExpansionHost.LinkedMacro.expansion(of: mark, providingPeersOf: variable, in: context)
            : MacroExpansionHost.OwnedMacro.expansion(of: mark, providingPeersOf: variable, in: context)
        let accessors = try linked
            ? MacroExpansionHost.LinkedMacro.expansion(of: mark, providingAccessorsOf: variable, in: context)
            : MacroExpansionHost.OwnedMacro.expansion(of: mark, providingAccessorsOf: variable, in: context)
        #expect(context.diagnostics.isEmpty)
        #expect(declarations.map(\.trimmedDescription) == peers)
        #expect(accessors.contains { $0.trimmedDescription.contains(accessor) }, "\(accessors.map(\.trimmedDescription))")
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

/// Generated members that Swift must accept for the kinds of member a model with settings holds.
extension LinkedStorageExpansionTests {
    private func loader(_ label: String, in source: String) throws -> InitializerDeclSyntax {
        let owner = try #require(Parser.parse(source: source).statements.first?.item.as(StructDeclSyntax.self))
        let extensions = try MacroExpansionHost.ModelMacro.expansion(
            of: AttributeSyntax("@TLAModel"), attachedTo: owner, providingExtensionsOf: TypeSyntax("Owner"),
            conformingTo: ["SystemMemberModel"], in: BasicMacroExpansionContext())
        let loaders = extensions.flatMap(\.memberBlock.members).compactMap { $0.decl.as(InitializerDeclSyntax.self) }
        return try #require(loaders.first { $0.signature.parameterClause.parameters.first?.firstName.text == label })
    }

    /// Swift requires an initializer to set every stored property. A member built in the author's
    /// init has no starting value of its own.
    @Test("A process turn's loader sets each member that the authored constructor builds")
    func processLoaderSetsBuiltMembers() throws {
        let loader = try loader("_swiftTLALoading", in: """
            @TLAModel
            struct Owner {
                let limit: Int
                @Owned private(set) var button: Button
                @Linked var journal: Journal
                private(set) var receipt = 0

                init(limit: Int) {
                    self.limit = limit
                    button = Button(limit: limit)
                    journal = Journal(depth: limit)
                }

                @Process private mutating func write() async throws {
                    receipt = try await journal.append(symbol: 1)
                }
            }
            """)
        let body = try #require(loader.body).statements.map(\.trimmedDescription)
        #expect(body.contains { $0.hasPrefix("self.`_journal` =") })
        #expect(body.contains { $0.hasPrefix("self.`_button` =") }, "Swift rejects this loader:\n\(loader)")
    }

    @Test("A configured model's loader takes a dictionary for its owned copies")
    func configuredLoaderTakesOwnedCopies() throws {
        let loader = try loader("_swiftTLASystemLoading", in: """
            @TLAModel
            struct Owner {
                let limit: Int
                @Owned private(set) var lamps: [MemberID<Lamp>: Lamp] = [:]
                private(set) var paired = 0

                init(limit: Int) { self.limit = limit }

                @Action mutating func pair(_ id: MemberID<Lamp>) throws {
                    try #when(paired < limit && lamps[id] == nil)
                    lamps[id] = Lamp()
                    paired += 1
                }
            }
            """)
        let parameter = try #require(loader.signature.parameterClause.parameters.first { $0.firstName.text == "lamps" })
        #expect(parameter.type.trimmedDescription.filter { !$0.isWhitespace } == "[MemberID<Lamp>:Lamp]")
    }

    /// Swift requires a switch over the own machine's actions to cover its process turns too.
    @Test("An own input beside a process leaves no own action out of the generated switches")
    func ownSwitchesCoverProcessTurns() throws {
        let owner = try expand("""
            @TLAModel
            struct Owner {
                @Linked var journal = Journal()
                private(set) var pokes = 0
                private(set) var receipt = 0

                @Action mutating func poke() throws {
                    try #when(pokes < 1)
                    pokes += 1
                }

                @Process private mutating func write() async throws {
                    receipt = try await journal.append()
                }
            }
            """)
        let enums = owner.memberBlock.members.compactMap { $0.decl.as(EnumDeclSyntax.self) }
        let specification = try #require(enums.first { $0.name.text == "_SwiftTLASystem" })
        let functions = specification.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
        for name in ["perform"] {
            let function = try #require(functions.first { $0.name.text == name })
            let labels = function.body?.tokens(viewMode: .sourceAccurate).filter { $0.tokenKind == .keyword(.default) } ?? []
            #expect(!labels.isEmpty || function.trimmedDescription.contains("appendOfJournal"),
                    "Swift rejects this switch:\n\(function)")
        }
    }

    /// A step that refuses after a write runs in place with an undo, on a model and on a holder, and a step that refuses
    /// only before its writes runs in place with none.
    @Test func aLateRefusalRunsInPlaceWithAnUndo() throws {
        let source = """
            @TLAModel
            struct LateCounter {
                private(set) var count = 0
                @Action mutating func bump() throws {
                    count += 1
                    try #when(count <= 2)
                }
                @Action mutating func reset() throws {
                    try #when(count > 0)
                    count = 0
                }
            }

            @TLAModel
            struct LatePresses {
                @Owned private(set) var counter = LateCounter()
                private(set) var presses = 0
                @Action mutating func press() throws {
                    presses += 1
                    try counter.bump()
                }
            }
            """
        let context = BasicMacroExpansionContext()
        let expanded = try MacroExpansionHost.expandEngineSource(Parser.parse(source: source), in: context)
        try #require(context.diagnostics.isEmpty, "\(context.diagnostics.map(\.message))")
        let compact = expanded.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        #expect(compact.contains("try SwiftTLA._undoing(&_model) { _model in try SwiftTLA._authoredStep(_model.`bump`()) }"))
        #expect(compact.contains("try SwiftTLA._authoredStep(_model.`reset`())"))
        #expect(!compact.contains("_model in try SwiftTLA._authoredStep(_model.`reset`())"))
        #expect(compact.contains("try SwiftTLA._undoing(&self) { _undo in try _SwiftTLASystem.perform(_own, on: &_undo) }"))
    }

}
