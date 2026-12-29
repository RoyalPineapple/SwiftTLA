import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftTLAGateCore
import Testing
@testable import SwiftTLAModelExpansion

@Suite("Linked doors in generated Swift")
struct LinkedStorageExpansionTests {
    @Test("The target binding exposes a parseable async interface for result-bearing inputs")
    func boundReplyInterface() throws {
        let helpers = "@TLALibrary enum Math { static func twice(_ n: Int) -> Int { n * 2 } }"
        let model = """
            @TLAModel struct Meter {
                private(set) var number = 0
                @Action mutating func set(@In(0...2) to amount: Int) -> Int {
                    number = Math.twice(amount)
                    return number
                }
                @Action mutating func reset() { number = 0 }
            }
            """
        let checked = Gate.check(sources: [("Math.swift", helpers), ("Meter.swift", model)])
        try #require(checked.diagnostics.isEmpty, "\(checked.diagnostics)")
        let source = try MacroExpansionHost.importedMembers(checked.importedModels, module: "Fixtures",
            libraries: [:], siblings: [Parser.parse(source: helpers), Parser.parse(source: model)])
        let file = Parser.parse(source: source)
        try #require(!file.hasError)
        let interfaces = file.statements.compactMap { $0.item.as(ExtensionDeclSyntax.self) }
            .flatMap { $0.memberBlock.members }.compactMap { $0.decl.as(ProtocolDeclSyntax.self) }
        let operations = try #require(interfaces.first { $0.name.text == "_LinkedOperations" })
        let methods = operations.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
        try #require(methods.map(\.name.text) == ["set"])
        let signature = methods[0].signature
        #expect(signature.parameterClause.parameters.map(\.firstName.text) == ["to"])
        #expect(signature.effectSpecifiers?.asyncSpecifier != nil)
        #expect(signature.effectSpecifiers?.throwsClause != nil)
        #expect(signature.returnClause?.type.trimmedDescription == "Int")
    }

    private func expand(_ source: String, with children: [String] = []) throws -> StructDeclSyntax {
        let context = BasicMacroExpansionContext()
        let model = Parser.parse(source: source)
        let expanded: String
        if children.isEmpty {
            expanded = try MacroExpansionHost.expandEngineSource(model, in: context)
        } else {
            let inputs = children.enumerated().map { ("Child\($0.offset).swift", Parser.parse(source: $0.element)) }
            let checked = Gate.engineDeclarations(in: inputs + [("Model.swift", model)])
            try #require(checked.diagnostics.isEmpty, "\(checked.diagnostics)")
            let owner = try #require(checked.declarations["Model.swift"])
            expanded = try MacroExpansionHost.expandEngineModel(model, in: context, prepared: owner)
        }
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
            "var $class: SwiftTLA.LinkedDoor<Chime> { _class }"], "Use the linked door $class"),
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
        let source = """
            @TLAModel
            struct Client {
                @Linked var inventory: Inventory

                @Action mutating func refresh() throws {
                    try $inventory.send(.refresh)
                }
            }
            """
        let inventory = "@TLAModel struct Inventory { private(set) var count = 0; @Action mutating func refresh() { count += 1 } }"
        // A client with a required link is checked inside its holder. It is registered as a
        // member, but has no standalone engine root. Its own door comes from the attached expansion.
        let checked = Gate.check(sources: [
            ("Inventory.swift", inventory), ("Client.swift", source),
            ("Store.swift", """
            @TLAModel struct Store {
                @Linked var stock = Inventory()
                @Owned private(set) var client = Client(inventory: \\Self.$stock)
                @Action mutating func refresh() throws { try client.refresh() }
            }
            """),
        ])
        try #require(checked.diagnostics.isEmpty, "\(checked.diagnostics)")
        #expect(checked.models.contains { $0.name.swift == "Store" })
        let record = try #require(checked.memberRecords.first { $0.name == "Client" })
        let demand = record.demandName(module: "Fixtures", operation: "refresh", link: "inventory")
        #expect(checked.demandDeclarations(module: "Fixtures").contains("var \(demand): Swift.Int { 1 }"))
        let file = Parser.parse(source: source)
        let context = BasicMacroExpansionContext(sourceFiles: [
            file: .init(moduleName: "Fixtures", fullFilePath: "Client.swift")
        ])
        let expanded = try MacroExpansionHost.expandEngineSource(file, in: context)
        try #require(context.diagnostics.isEmpty, "\(context.diagnostics.map(\.message))")
        #expect(expanded.contains(demand))
        let generated = Parser.parse(source: expanded)
        try #require(!generated.hasError)
        let client = try #require(generated.statements.first?.item.as(StructDeclSyntax.self))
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
                private(set) var note: String = ""

                @Action mutating func ring() throws {
                    note = "$silent"
                    try $chime.send(.ring)
                }
            }
            """, with: [
                "@TLAModel struct Chime { private(set) var count = 0; @Action mutating func ring() { count += 1 } }",
            ])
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
    @Test("A configured process receives its real roles at their authored assignments")
    func processStartsWithSuppliedMembers() throws {
        let owner = try expand("""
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
            """, with: [
                "@TLAModel struct Journal { let depth: Int; private(set) var count = 0; @Action mutating func append(@In(0...1) symbol: Int) -> Int { count += symbol; return count } }",
                "@TLAModel struct Button { let limit: Int; private(set) var count = 0; @Action mutating func tap() { count += 1 } }",
            ])
        let roots = try #require(owner.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
            .first { $0.name.text == "_networkRoots" })
        let body = try #require(roots.body).trimmedDescription
        #expect(body.contains("_button: try _parts.model(0, as: Button._checkerSubject)"))
        #expect(body.contains("_journal: try _parts.model(1, as: Journal._checkerSubject)"))
        #expect(body.contains("try _parts._configuration(as: Configuration.self)"))
        for role in ["button", "journal"] {
            let start = try field("_swiftTLAStart_" + role, in: owner.memberBlock)
            #expect(getter(start)?.trimmedDescription.hasSuffix("?._" + role) == true)
        }
    }

    @Test("A configured holder receives its owned copies by identity")
    func configuredStartTakesOwnedCopies() throws {
        let owner = try expand("""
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
        let roles = try #require(owner.memberBlock.members.compactMap { $0.decl.as(StructDeclSyntax.self) }
            .first { $0.name.text == "_SwiftTLAInitialMembers" })
        let lamps = try field("_lamps", in: roles.memberBlock)
        #expect(lamps.typeAnnotation?.type.trimmedDescription.filter { !$0.isWhitespace } == "[MemberID<Lamp>:Lamp]")
        let roots = try #require(owner.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
            .first { $0.name.text == "_networkRoots" })
        #expect(roots.trimmedDescription.contains("_lamps: try _parts.copies(0, as: Lamp._checkerSubject)"))
    }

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
            """, with: [
                "@TLAModel struct Journal { private(set) var count = 0; @Action mutating func append() -> Int { count += 1; return count } }",
            ])
        let enums = owner.memberBlock.members.compactMap { $0.decl.as(EnumDeclSyntax.self) }
        let specification = try #require(enums.first { $0.name.text == "_SwiftTLASystem" })
        let functions = specification.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
        let entry = try #require(functions.first { $0.name.text == "perform" })
        let body = try #require(entry.body)
        let tokens = body.tokens(viewMode: .sourceAccurate).map(\.text).joined()
        #expect(tokens.contains("guardlet_request=Owner._stepInput(_action)else{throwSwiftTLA.SystemMachineError.memberMismatch}"))
        #expect(tokens.contains("try_model._performStep(_request)"))
        let inputs = try #require(functions.first { $0.name.text == "_visitOwnerInputs" })
        let offered = inputs.tokens(viewMode: .sourceAccurate).map(\.text).joined()
        #expect(offered.contains("ifcase.poke=_own{try_visit(.`_input_poke`(_own))}"))
        let take = try #require(owner.memberBlock.members.compactMap {
            $0.decl.as(FunctionDeclSyntax.self)
        }.first { $0.name.text == "_take" })
        #expect(take.trimmedDescription.contains("Self._heldTake("))
    }

    @Test("An input that writes before it picks still runs with a choice script")
    func choiceAfterWrite() throws {
        let model = try expand("""
            @TLAModel
            struct LateChoice {
                private(set) var value = 0

                @Action mutating func roll() throws {
                    value += 1
                    let next = try #oneOf(1...3)
                    value += next
                }
            }
            """)
        let method = try #require(model.memberBlock.members.compactMap {
            $0.decl.as(FunctionDeclSyntax.self)
        }.first { $0.name.text == "step" })
        #expect(method.trimmedDescription.contains("_performStep(input)"))
        let dispatch = try #require(model.memberBlock.members.compactMap {
            $0.decl.as(FunctionDeclSyntax.self)
        }.first { $0.name.text == "_performStep" })
        #expect(dispatch.trimmedDescription.contains("_pickInPlace"))
    }
}
