import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftTLAGateCore
import Testing
@testable import SwiftTLAModelExpansion
import SwiftTLACompiler

private func field(_ name: String, in block: MemberBlockSyntax) throws -> PatternBindingSyntax {
    let matches = block.members.compactMap { $0.decl.as(VariableDeclSyntax.self) }.flatMap(\.bindings)
        .filter { $0.pattern.trimmedDescription == name }
    try #require(matches.count == 1, "Expected exactly one \(name)")
    return try #require(matches.first)
}

@discardableResult
func expectMember(_ name: String, type: String, in model: StructDeclSyntax, linked: Bool = false) throws -> PatternBindingSyntax {
    let member = try field(name, in: model.memberBlock)
    #expect(member.typeAnnotation?.type.trimmedDescription.filter { !$0.isWhitespace } == type)
    let storage = linked ? "SwiftTLA.LinkedDoor<\(type)>" : type
    let backing = try field("_" + name, in: model.memberBlock)
    #expect(backing.accessorBlock == nil)
    #expect(backing.typeAnnotation?.type.trimmedDescription.filter { !$0.isWhitespace } == storage)
    let readable = linked ? try field("$" + name, in: model.memberBlock) : member
    if linked { #expect(readable.typeAnnotation?.type.trimmedDescription == storage) }
    guard case .accessors(let methods)? = readable.accessorBlock?.accessors else {
        Issue.record("Missing accessors for \(name)")
        return backing
    }
    let read = try #require(methods.first { $0.accessorSpecifier.text == "get" }?.body)
    try #require(read.statements.count == 1)
    #expect(read.statements.first?.item.as(DeclReferenceExprSyntax.self)?.baseName.text == "_" + name)
    #expect(methods.contains { $0.accessorSpecifier.text == "_modify" })
    return backing
}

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

    private func getter(_ field: PatternBindingSyntax) -> ExprSyntax? {
        guard case .getter(let body)? = field.accessorBlock?.accessors, body.count == 1,
              case .expr(let expression)? = body.first?.item else { return nil }
        return expression
    }

    @Test("An escaped member name gives plain storage, accessor and role names", arguments: [
        ("@Linked var `class` = Chime()", ["_class", "$class"], "Use the linked door $class"),
        ("@Owned private(set) var `class` = Bell()", ["_class"], "_swiftTLATakeOutputs_class")
    ])
    func escapedMemberName(source: String, peers: [String], accessor: String) throws {
        let file = Parser.parse(source: "struct Owner { \(source) }")
        let owner = try #require(file.statements.first?.item.as(StructDeclSyntax.self))
        let variable = try #require(owner.memberBlock.members.first?.decl.as(VariableDeclSyntax.self))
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
        let fields = declarations.compactMap { $0.as(VariableDeclSyntax.self) }.flatMap(\.bindings)
        #expect(fields.map { $0.pattern.trimmedDescription } == peers)
        #expect(fields.compactMap { $0.typeAnnotation?.type.trimmedDescription } ==
            peers.map { _ in linked ? "SwiftTLA.LinkedDoor<Chime>" : "Bell" })
        if linked {
            let read = try #require(accessors.first { $0.accessorSpecifier.text == "get" })
            #expect(read.attributes.trimmedDescription.contains(accessor))
            return
        }

        // Follow the lending subscript used by the property through to its output handler.
        let modify = try #require(accessors.first { $0.accessorSpecifier.text == "_modify" })
        let yielded = try #require(modify.body?.statements.first?.item.as(YieldStmtSyntax.self))
        guard case .single(let value) = yielded.yieldedExpressions else {
            Issue.record("Expected one owned member")
            return
        }
        let loan = try #require(value.as(InOutExprSyntax.self)?.expression.as(SubscriptCallExprSyntax.self))
        let children = try MacroExpansionHost.OwnedMacro.childAccess(in: owner)
        let child = try #require(children.first?.as(SubscriptDeclSyntax.self))
        let parameters = child.parameterClause.parameters
        #expect(loan.arguments.compactMap { $0.label?.text } == parameters.map(\.firstName.text))
        guard case .accessors(let methods)? = child.accessorBlock?.accessors else {
            Issue.record("Missing owned member accessors")
            return
        }
        let write = try #require(methods.first { $0.accessorSpecifier.text == "_modify" })
        let collect = try #require(write.body?.statements.last?.item.as(FunctionCallExprSyntax.self))
        #expect(collect.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text == accessor)
        #expect(collect.arguments.compactMap { $0.label?.text } == ["choices", "assertions"])
        #expect(collect.arguments.map { $0.expression.trimmedDescription } == parameters.compactMap { $0.secondName?.text })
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
            // A file is named by its module, as the macro's file ID names it, so both give the client one identity.
            ("Fixtures/Inventory.swift", inventory), ("Fixtures/Client.swift", source),
            ("Fixtures/Store.swift", """
            @TLAModel struct Store {
                @Linked var stock = Inventory()
                @Owned private(set) var client = Client(inventory: \\Self.$stock)
                @Action mutating func refresh() throws { try client.refresh() }
            }
            """),
        ], attachedImports: ModelSourceCompiler.standardImports)
        try #require(checked.diagnostics.isEmpty, "\(checked.diagnostics)")
        #expect(checked.models.contains { $0.name.swift == "Store" })
        let record = try #require(checked.memberRecords.first { $0.name == "Client" })
        let demand = record.demandName(module: "Fixtures", operation: "refresh", link: "inventory")
        #expect(checked.demandDeclarations(module: "Fixtures").contains("var \(demand): Swift.Int { 1 }"))
        // The client names `Inventory`, which only the whole target declares, so its machine comes from the
        // target read, as the build plugin writes it.
        let imported = try #require(checked.importedModels.first { $0.record.name == "Client" })
        let file = try #require(imported.declaration.root.as(SourceFileSyntax.self))
        let context = BasicMacroExpansionContext(sourceFiles: [
            file: .init(moduleName: "Fixtures", fullFilePath: "Client.swift")
        ])
        let expanded = try MacroExpansionHost.expandEngineModel(file, in: context, prepared: imported.owner)
        try #require(context.diagnostics.isEmpty, "\(context.diagnostics.map(\.message))")
        // With the target's effects in hand, the client's input carries the same room as the target's demand
        // declaration, one slot on `inventory`, written as a number instead of the demand's name.
        #expect(expanded.contains("return SwiftTLA.LinkSlots([0, 1])"), "\(expanded)")
        let generated = Parser.parse(source: expanded)
        try #require(!generated.hasError)
        let client = try #require(generated.statements.first?.item.as(StructDeclSyntax.self))
        let backing = try expectMember("inventory", type: "Inventory", in: client, linked: true)
        let call = try #require(backing.initializer?.value.as(FunctionCallExprSyntax.self))
        #expect(call.calledExpression.trimmedDescription == ".init")
        #expect(call.arguments.count == 1)
        #expect(call.arguments.first?.label?.text == "_requiring")
        let role = try #require(call.arguments.first?.expression.as(MemberAccessExprSyntax.self))
        #expect(role.base?.trimmedDescription == "Self")
        let target = try field(role.declName.baseName.text, in: client.memberBlock)
        #expect(target.typeAnnotation?.type.trimmedDescription == "SwiftTLA._LinkTarget")
        let requirement = try #require(getter(target)?.as(FunctionCallExprSyntax.self))
        #expect(requirement.calledExpression.trimmedDescription == ".requirement")
        try #require(requirement.arguments.count == 2)
        #expect(requirement.arguments.first?.expression.as(IntegerLiteralExprSyntax.self)?.literal.text == "0")
        #expect(requirement.arguments.last?.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue == "inventory")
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
            """, with: [
                "@TLAModel struct MeterService { let factor: Int; private(set) var value = 0; @Action mutating func add() { value += factor } }"
            ])
        let backing = try expectMember("service", type: "MeterService", in: owner, linked: true)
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
            let backing = try expectMember(role, type: "Chime", in: owner, linked: true)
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
    @Test("A configured process exposes the owned button and the linked journal through their own storage")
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
        try expectMember("button", type: "Button", in: owner)
        try expectMember("journal", type: "Journal", in: owner, linked: true)
    }

    @Test("A configured holder stores and reads owned copies keyed by their member IDs")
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
            """, with: ["@TLAModel struct Lamp { private(set) var on = false; @Action mutating func flip() { on = !on } }"])
        try expectMember("lamps", type: "[MemberID<Lamp>:Lamp]", in: owner)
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
        #expect(tokens.contains("guardcase._input(let_request)=_actionelse{throw"))
        #expect(tokens.contains("try_model._performStep(_request,choices:_choices,assertions:_assertions)"))
        let inputs = try #require(functions.first { $0.name.text == "_visitOwnerInputs" })
        let offered = inputs.tokens(viewMode: .sourceAccurate).map(\.text).joined()
        #expect(offered.contains("tryModel._visitActionCandidates(model:model,pools:pools){try_visit(._input($0))}"))
        let take = try #require(owner.memberBlock.members.compactMap {
            $0.decl.as(FunctionDeclSyntax.self)
        }.first { $0.name.text == "_take" })
        #expect(take.trimmedDescription.contains("Self._heldTake("))
    }
}
