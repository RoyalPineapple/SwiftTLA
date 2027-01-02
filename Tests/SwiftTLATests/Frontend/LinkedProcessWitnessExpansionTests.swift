import Foundation
import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftTLA
import SwiftTLACheckedModel
import SwiftTLAGateCore
import Testing
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

struct LinkedProcessWitnessExpansionTests {
    /// A linked model whose one action answers whether it reserved. `configured` gives it a `depth` setting, and its
    /// action answers with how much it reserved.
    static func inventory(configured: Bool) -> String {
        configured ? """
            @TLAModel
            struct Inventory {
                let depth: Int
                private(set) var available = true
                @Action mutating func reserve() -> Int {
                    available = false
                    return depth
                }
            }
            """ : """
            @TLAModel
            struct Inventory {
                private(set) var available = true
                @Action mutating func reserve() -> Bool {
                    let accepted = available
                    available = false
                    return accepted
                }
            }
            """
    }

    /// The holder as the SwiftTLAGate plugin reads it, with `Inventory` declared in a sibling file: the declaration in
    /// that target's tree and the gate's answer for it. The attached macro leaves this holder to the plugin.
    static func targetRead(
        _ holder: String, named name: String, configured: Bool = false
    ) throws -> (StructDeclSyntax, Gate.DeclarationResult) {
        let target = Gate.check(sources: [("Holder.swift", holder), ("Inventory.swift", inventory(configured: configured))],
            attachedImports: ModelSourceCompiler.standardImports)
        try #require(target.diagnostics.isEmpty, "\(target.diagnostics.map(\.message))")
        let imported = try #require(target.importedModels.first { $0.record.name == name })
        return (imported.declaration, imported.owner)
    }

    @Test func returningProcedureWitnessPreservesItsResultType() throws {
        let source = Parser.parse(source: """
            @_TLAProcessWitness private mutating func fetch() async throws -> Bool {
                return try await inventory.reserve()
            }
            """)
        let procedure = try #require(source.statements.first?.item.as(FunctionDeclSyntax.self))
        let attribute = try #require(procedure.attributes.first?.as(AttributeSyntax.self))
        let context = BasicMacroExpansionContext()
        let items = try MacroExpansionHost.ProcessWitnessMacro.expansion(of: attribute, providingBodyFor: procedure, in: context)
        let witness = try #require(items.compactMap { $0.item.as(FunctionDeclSyntax.self) }.first)
        #expect(witness.signature.returnClause?.type.trimmedDescription == "Bool")
        #expect(witness.signature.parameterClause.parameters.map(\.type.trimmedDescription) == ["any Self._SwiftTLAService_inventory"])
        #expect(witness.body?.statements.first?.item.as(ReturnStmtSyntax.self)?.expression != nil)
        #expect(items.last?.trimmedDescription == "SwiftTLA._unavailableProcessCall()")
        #expect(context.diagnostics.isEmpty)
    }

    @Test("Expansion retains the original awaited endpoint and unresolved sibling")
    func linkedReceiverSurvivesOwnSurfaceProjection() throws {
        let source = Parser.parse(source: """
            @TLAModel
            struct StockObserver {
                @Linked var stock = Inventory()
                private(set) var finished = false
                @Action mutating func clear() { finished = false }

                @Process private mutating func inspect() async throws {
                    let available = try await stock.reserve()
                    guard available else { return }
                    try await commit()
                }

                @Step private mutating func commit() { finished = true }
            }
            """)
        let alone = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        let checked = Gate.check(declaration: alone)
        let continuation = try #require(checked.processes.first?.plan)
        // Read alone, the sibling is unresolved, so the macro leaves the holder's machine to the plugin.
        #expect(checked.unresolved.contains { $0.message.contains("Inventory") })
        #expect(checked.needsTargetNames)
        let (holder, owner) = try Self.targetRead(source.description, named: "StockObserver")
        let system = try #require(try WiredSystemSyntax.read(holder, checked: owner))
        let own = try #require(system.own)
        let compiled = try ModelSourceCompiler.parseForExpansion(holder, own: own)
        let plan = try #require(compiled.authored.processes.first?.plan)
        // The expansion keeps the plan the plugin's read gives the holder. The read alone already names the same
        // awaited endpoint.
        #expect(plan == owner.processes.first?.plan)
        #expect(plan.turns.compactMap { $0.call?.role } == ["stock"])
        #expect(continuation.turns.compactMap { $0.call?.role } == ["stock"])
        let native = compiled.model
        #expect {
            _ = try SwiftBackend.members(for: native)
        } throws: { error in
            guard let diagnostic = error as? CompilationDiagnostic else { return false }
            return diagnostic.code == .unsupportedAuthoredStep && diagnostic.path == "model.StockObserver"
        }
        // With its sibling resolved, the holder's own steps run in place, as the gate's read of the holder says.
        let facts = try #require(native.surface.authoredStruct)
        #expect(!facts.inPlaceSteps.isEmpty)
        // The gate also lists each link's doors (`$stock.receive`), which the expansion does not write as steps.
        #expect(facts.inPlaceSteps == own.checked.inPlaceSteps.filter { !$0.hasPrefix("$") })
        #expect(facts.pickingSteps == own.checked.pickingSteps)
        #expect(facts.stillSteps == own.checked.stillSteps)
        #expect(facts.writtenFields == own.checked.writtenFields)

        // The complete declaration is still where the closed-world rule applies.
        let invalid = Parser.parse(source: holder.trimmedDescription.replacingOccurrences(
            of: "finished = true", with: "finished = undeclared()"))
        let missing = try #require(invalid.statements.first?.item.as(StructDeclSyntax.self))
        let refusal = try #require(throws: SourceParseDiagnostic.self) {
            _ = try WiredSystemSyntax.read(missing, checked: Gate.check(declaration: missing))
        }
        #expect(refusal.message.contains("'undeclared' is not declared in 'StockObserver'"))
    }

    @Test("A holder input keeps its parameter domain")
    func ownedInputIdentity() throws {
        let source = Parser.parse(source: """
            @TLAModel struct Recorder {
                @TLAModel struct Counter {
                    private(set) var value = 0
                    @Action mutating func record(@In(1...2) digit: Int) { value = digit }
                }
                @Owned private(set) var counter = Counter()
                @Action mutating func write(@In(1...2) key: Int) {
                    if key == 1 { counter.record(digit: 1) }
                }
            }
            """)
        let holder = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        let checked = Gate.check(declaration: holder)
        let system = try #require(try WiredSystemSyntax.read(holder, checked: checked))
        let own = try #require(system.own)
        let parsed = try ModelSourceCompiler.parseForExpansion(holder, own: own)
        #expect(parsed.authored.model.trimmedDescription == holder.trimmedDescription)
        let model = try #require(own.checked.model ?? checked.model)
        let input = try #require(model.actions.first { $0.name.swift == "write" })
        try #require(input.parameters.count == 1)
        #expect(input.parameters[0].name.swift == "key")
        #expect(input.parameters[0].type == .int)
        guard case .members = input.parameters[0].domain else {
            Issue.record("Expected the holder input to keep its @In domain")
            return
        }
    }

    @Test("A Boolean member step preserves the source location of the following action")
    func locationAfterOwnedTurn() throws {
        let source = Parser.parse(source: """
            @TLAModel struct Clock {
                @TLAModel struct Lamp {
                    private(set) var on = false
                    @Action mutating func toggle() { on = !on }
                }
                @Owned private(set) var lamp = Lamp()
                private(set) var ticks = 0
                @Process private static func run() async throws {
                    while try await tick() {}
                }
                @Step private mutating func tick() -> Bool {
                    if ticks == 2 { return false }
                    ticks += 1
                    lamp.toggle()
                    return true
                }
                @Action mutating func reset(@In(0...1) to value: Int) { ticks = value }
            }
            """)
        let holder = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        let reset = try #require(holder.memberBlock.members.last?.decl.as(FunctionDeclSyntax.self))
        let system = try #require(try WiredSystemSyntax.read(holder, checked: Gate.check(declaration: holder)))
        let own = try #require(system.own)
        let native = try ModelSourceCompiler.parseForExpansion(holder,
            armLocation: { first, _ in String(first.positionAfterSkippingLeadingTrivia.utf8Offset) }, own: own).model
        #expect(native.surface.actionLocations["reset"] == String(reset.positionAfterSkippingLeadingTrivia.utf8Offset))
    }

    @Test("An awaited link supplied by the holder keeps its stored continuation without certifying the action")
    func requiredEndpoint() throws {
        let source = Parser.parse(source: """
            @Fair @TLAModel struct Caller {
                @Linked var stock: Inventory
                private(set) var supplied = false
                private(set) var finished = false
                @Process private mutating func inspect() async throws {
                    supplied = try await stock.reserve()
                    finished = true
                }
            }
            """)
        let holder = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        let system = try #require(try WiredSystemSyntax.read(holder, checked: Gate.check(declaration: holder)))
        let own = try #require(system.own)
        #expect(system.requirements.map(\.handle) == ["stock"])
        #expect(own.checked.loadsFromStruct)
        #expect(own.checked.model == nil)
        #expect(own.checked.inPlaceSteps.isEmpty)
        #expect(own.checked.processes.first?.plan?.turns.compactMap { $0.call?.role } == ["stock"])
    }

    @Test func configuredEndpointsBelongToTheHolderInitializer() throws {
        let source = Parser.parse(source: """
            @TLAModel struct ConfiguredObserver {
                let depth: Int
                @Linked var near: Inventory
                @Linked var far: Inventory
                private(set) var supplied = 0

                init(depth: Int) {
                    self.depth = depth
                    near = Inventory(depth: depth)
                    far = Inventory(depth: 2)
                }

                @Process private mutating func inspect() async throws {
                    supplied = try await far.reserve()
                    supplied = try await near.reserve()
                }
            }
            """)
        let alone = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        #expect(Gate.check(declaration: alone).needsTargetNames)
        let (holder, owner) = try Self.targetRead(source.description, named: "ConfiguredObserver", configured: true)
        let system = try #require(try WiredSystemSyntax.read(holder, checked: owner))
        let own = try #require(system.own)
        let compiled = try ModelSourceCompiler.parseForExpansion(holder, own: own)
        let facts = try #require(compiled.model.surface.authoredStruct)
        #expect(own.checked.header?.isSystem == true)
        // With its sibling resolved, the holder has a checked model, and the expansion runs the steps the gate says.
        #expect(own.checked.model != nil)
        #expect(facts.inPlaceSteps == own.checked.inPlaceSteps.filter { !$0.hasPrefix("$") })
        #expect(facts.startParameters == ["depth"])
        #expect(compiled.authored.processes.first?.plan.turns.compactMap { $0.call?.role } == ["far", "near"])

        let missing = Parser.parse(source: holder.trimmedDescription.replacingOccurrences(
            of: "self.depth = depth", with: ""))
        let invalid = try #require(missing.statements.first?.item.as(StructDeclSyntax.self))
        let rejected = Gate.check(declaration: invalid)
        #expect(rejected.header == nil)
        #expect(rejected.diagnostics.contains { $0.message.contains("Store the setting") })
    }

    // Swift diagnoses statements following return. Keep the original program
    // here to test the lexical witness and the reachable plan independently.
    @Test func unreachableAwaitIsCheckedWithoutAllocatingAReplyWire() throws {
        let source = Parser.parse(source: """
            @TLAModel
            struct UnreachableLinkedWitnessStore {
                @Linked(capacity: 1) var inventory = Inventory()
                @Linked(capacity: 1) var spare = Inventory()
                private(set) var reserved = false
                private(set) var answered = false

                @Process private mutating func buy() async throws {
                    reserved = try await inventory.reserve()
                    answered = true
                    return;
                    reserved = try await spare.reserve()
                }

                @Invariant var atomicCompletion: Bool { !reserved || answered }
                @Reachable var complete: Bool { answered && reserved }
            }
            """)
        let model = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        let checked = Gate.check(declaration: model)
        #expect(checked.witnessServices == ["inventory", "spare"])
        let plan = try #require(checked.processes.first?.plan)
        #expect(plan.turns.compactMap { $0.call?.role } == ["inventory"])

        // The macro sees the holder alone. Its turn capacity comes from the
        // target gate's named receipt, keyed by the declaring module and file.
        let context = BasicMacroExpansionContext(
            sourceFiles: [source: .init(moduleName: "Fixtures", fullFilePath: "WitnessStore.swift")])
        let buy = try #require(model.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }.first)
        let process = try #require(buy.attributes.first?.as(AttributeSyntax.self))
        let items = try MacroExpansionHost.ProcessMacro.expansion(of: process, providingBodyFor: buy, in: context)
        let witness = try #require(items.compactMap { $0.item.as(FunctionDeclSyntax.self) }.first)
        let parameters = witness.signature.parameterClause.parameters
        #expect(parameters.map(\.type.trimmedDescription) == ["any Self._SwiftTLAService_inventory", "any Self._SwiftTLAService_spare"])
        let spare = try #require(parameters.last)
        #expect(witness.body?.statements.last?.trimmedDescription == "reserved = try await \(spare.firstName.text).reserve()")

        let attribute = try #require(model.attributes.first?.as(AttributeSyntax.self))
        let members = try MacroExpansionHost.ModelMacro.expansion(of: attribute, providingMembersOf: model, conformingTo: [], in: context)
        let expansion = members.map(\.trimmedDescription).joined(separator: "\n")
        #expect(context.diagnostics.isEmpty)
        #expect(expansion.contains("_SwiftTLAService_spare"))
        // The holder's machine, with its reply wires, is what the gate plugin binds for the whole target: only the
        // reachable await of `inventory` has one.
        let inventory = """
            @TLAModel
            struct Inventory {
                private(set) var available = true
                @Action mutating func reserve() -> Bool {
                    let accepted = available
                    available = false
                    return accepted
                }
            }
            """
        let target = try gateBindings(files: [("WitnessStore.swift", "import SwiftTLA\n" + source.description),
                                              ("Inventory.swift", "import SwiftTLA\n" + inventory)], module: "Fixtures")
        try #require(target.status == 0, "\(target.output)")
        let bindings = target.bindings
        let record = Gate.Record(model, file: "Fixtures/WitnessStore.swift", enclosing: [])
        // The room each turn needs on a link: the process's first turn awaits `inventory` once; `spare` is never reached.
        func demand(_ link: String) throws -> Substring {
            let name = record.demandName(module: "Fixtures", operation: nil, link: link)
            let start = try #require(bindings.range(of: "func \(name)(_ _site: Swift.Int)"))
            let end = try #require(bindings[start.upperBound...].range(of: "\n}"))
            return bindings[start.upperBound..<end.lowerBound]
        }
        #expect(try demand("inventory").contains("if _site == 1 { return 1 }"))
        #expect(try !demand("spare").contains("return 1"))
        #expect(bindings.contains("_awaits_inventory"))
        #expect(!bindings.contains("_awaits_spare"))
        #expect(bindings.components(separatedBy: "returningFrom:").count == 2)
    }

    @Test func onlyProceduresAwaitedByTheProcessMayReachLinkedServices() throws {
        func model(awaitingHelper: Bool) throws -> StructDeclSyntax {
            let source = Parser.parse(source: """
                @TLAModel struct WitnessStore {
                    @Linked var inventory = Inventory()
                    @Linked var spare = Inventory()
                    private(set) var reserved = false
                    private(set) var spareReserved = false

                    @Process private mutating func buy() async throws {
                        reserved = try await inventory.reserve()
                        \(awaitingHelper ? "try await fetchSpare()" : "")
                    }

                    private mutating func fetchSpare() async throws {
                        spareReserved = try await spare.reserve()
                    }
                }
                """)
            return try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        }

        let unrelated = try model(awaitingHelper: false)
        let checked = Gate.check(declaration: unrelated)
        #expect(checked.diagnostics.isEmpty)
        #expect(checked.witnessServices == ["inventory"])
        let diagnostic = try #require(throws: SourceParseDiagnostic.self) {
            _ = try WiredSystemSyntax.read(unrelated, checked: Gate.check(declaration: unrelated))
        }
        #expect(diagnostic.message == "'spare' is @Linked: the model does not own it, so its own code "
            + "cannot call it or read it. Send it an action with $spare.send(_:), and take its outputs in an "
            + "@Outputs method. Mark it @Owned to own it.")
        #expect(diagnostic.source == "spare")

        let awaited = try model(awaitingHelper: true)
        let allowed = Gate.check(declaration: awaited)
        #expect(allowed.diagnostics.isEmpty)
        #expect(allowed.witnessServices == ["inventory", "spare"])
        let read = try WiredSystemSyntax.read(awaited, checked: Gate.check(declaration: awaited))
        let system = try #require(read)
        #expect(system.members.map(\.handle) == ["inventory", "spare"])
    }

    @Test func onlyAProcedureTheProcessReachesReceivesAWitness() throws {
        let source = Parser.parse(source: """
            @TLAModel struct UnusedLinkedProcedure {
                @Linked var chime = Chime()
                private(set) var rung = false

                @Process private mutating func run() async throws {
                    try await ring()
                }

                private mutating func ring() async throws {
                    rung = try await chime.ring()
                }

                private func unused() async throws {
                    try await chime.ring()
                }
            }
            """)
        let model = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        let mark = try #require(model.attributes.first?.as(AttributeSyntax.self))
        func attributes(of name: String) throws -> [String] {
            let method = try #require(model.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
                .first { $0.name.text == name })
            let context = BasicMacroExpansionContext()
            let attributes = try MacroExpansionHost.ModelMacro.expansion(of: mark, attachedTo: model,
                providingAttributesFor: method, in: context)
            #expect(context.diagnostics.isEmpty)
            return attributes.map(\.trimmedDescription)
        }
        #expect(try attributes(of: "ring") == ["@_TLAProcessWitness"])
        // Gate reports the unreached call. A witness would name a service the model does not declare.
        #expect(try attributes(of: "unused") == [])
    }

    @Test func aWitnessedProcedureKeepsTheModelWordPlacementRule() throws {
        let words = MacroExpansionHost.macros.filter { ["when", "oneOf", "anyOf", "choose", "_TLAProcessWitness"].contains($0.key) }
        func messages(_ procedure: String) -> [String] {
            let file = Parser.parse(source: """
                struct WitnessedWords {
                    @Linked var chime = Chime()
                    private(set) var n = 0
                \(procedure)
                }
                """)
            let context = BasicMacroExpansionContext()
            _ = file.expand(macroSpecs: words, contextGenerator: { node in
                BasicMacroExpansionContext(sharingWith: context, lexicalContext: node.allMacroLexicalContexts())
            }, indentationWidth: .spaces(4))
            return context.diagnostics.map(\.message)
        }
        let refusal = "A static process or an async procedure orders its steps. "
            + "Write `#when` in an instance @Process or a step it awaits."
        #expect(messages("""
            private mutating func ring() async throws {
                try #when(n == 0)
            }
            """) == [refusal])
        #expect(messages("""
            @_TLAProcessWitness private mutating func ring() async throws {
                try #when(n == 0)
                try await chime.ring()
            }
            """) == [refusal])
        #expect(messages("""
            @_TLAProcessWitness @Process private mutating func run() async throws {
                try await chime.ring(#choose(from: [1, 2], { $0 > 1 }))
            }
            """) == ["Write the test as a trailing closure: `#choose(from: members) { $0 > 1 }`."])
    }
}
