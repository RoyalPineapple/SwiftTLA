import Foundation
import SwiftParser
import struct SwiftTLA.SourceParseDiagnostic
@testable import SwiftTLACompiler
import SwiftSyntax
import SwiftTLAExport
import Testing
import enum SwiftTLAGateCore.Gate

struct DeclarationGateTests {
    private func read(_ source: String) throws -> Gate.DeclarationResult {
        let file = Parser.parse(source: source)
        let model = try #require(file.statements.last?.item.as(StructDeclSyntax.self))
        return Gate.check(declaration: model)
    }

    @Test func declarationAndModuleFoldOperatorsTheSameWay() throws {
        let source = """
            @TLAModel struct Counter {
                private(set) var count = 0
                @Action mutating func jump() { count = count + 2 * 3 }
            }
            """
        let declaration = try read(source)
        let model = try #require(declaration.model)
        let module = try #require(Gate.check(source: source, file: "Counter").models.first)
        #expect(try model.exported() == module.exported())
    }

    @Test func aSiblingIsResolvedByTheModuleAtTheOriginalLocation() throws {
        let source = """
            // cafés 🚲
            enum Color: String, CaseIterable { case red, blue }
            @TLAModel struct Signal {
                private(set) var color: Color = .red
                @Action mutating func go() { color = .blue }
            }
            """
        let result = try read(source)
        #expect(result.model == nil)
        #expect(result.diagnostics.isEmpty)
        let first = try #require(result.unresolved.first)
        #expect(first.node.trimmedDescription == "Color")
        #expect(first.position.utf8Offset == source.utf8.count - "Color = .red\n    @Action mutating func go() { color = .blue }\n}".utf8.count)
        #expect(Gate.check(source: source, file: "Signal.swift").models.count == 1)
    }

    @Test func anInputIDPoolDoesNotDefineAProcessPopulation() throws {
        let source = """
            @TLAModel struct Family {
                private(set) var count = 0
                @Process private static func run(_ id: MemberID<Worker>) async throws {
                    try await record(id)
                }
                @Step private mutating func record(_ id: MemberID<Worker>) { count += 1 }
            }
            """
        let declaration = try #require(Parser.parse(source: source).statements.first?.item.as(StructDeclSyntax.self))
        let checked = Gate.check(declaration: declaration)
        let message = "A process family needs a fixed population. Give it a domain with `@In(...)`."
        #expect(checked.processes.isEmpty)
        #expect(checked.unresolved.first?.message == message)
        let module = Gate.check(source: source, file: "Family.swift")
        #expect(module.models.isEmpty)
        #expect(module.diagnostics.first?.message == message)
        do {
            _ = try ModelSourceCompiler.parseForExpansion(declaration, checked: checked)
            Issue.record("The native compiler accepted a family with no population")
        } catch let error as SourceParseDiagnostic {
            #expect(error.message == message)
        }
    }

    @Test func anUnknownSiblingDoesNotHideAnInvalidProcessSignature() throws {
        let source = """
            @TLAModel struct Transfer {
                private(set) var pair: Pair = .empty
                @Process private static func run(_ first: Bool, _ second: Bool) async throws {
                    try await advance()
                }
                @Step private func advance() {}
            }
            """
        let declaration = try read(source)
        let issue = try #require(declaration.diagnostics.first)
        #expect(issue.message == "A process has at most one parameter: the member of its family.")
        #expect(issue.node.trimmedDescription == "(_ first: Bool, _ second: Bool) async throws")
        let module = Gate.check(source: source, file: "Transfer.swift")
        #expect(module.models.isEmpty)
        #expect(module.diagnostics.map(\.message) == [issue.message])
    }

    @Test func anUnresolvedRefinementDoesNotDiscardTheCheckedProcess() throws {
        let source = """
            @TLAModel struct Source {
                private(set) var value = 2
                @Process private static func run() async throws {
                    let saved = try await read()
                    try await write(saved)
                }
                @Step private func read() -> Int { value }
                @Step private mutating func write(_ n: Int) { value = n + 1 }
                @Refinement var simpler: Target { Target(value: value) }
            }
            """
        let declaration = try read(source)
        #expect(declaration.model == nil)
        #expect(!declaration.unresolved.isEmpty)
        let plan = try #require(declaration.processes.first?.plan)
        #expect(plan.locals.map(\.name) == ["saved"])
        #expect(plan.turns.count == 2)
        #expect(Gate.check(source: source, file: "Source.swift").models.isEmpty)
    }

    @Test func aMissingLibraryPreservesThePlanWithoutAcceptingTheModel() throws {
        let source = """
            @TLAModel struct Transfer {
                private(set) var value = 2
                @Process private static func run() async throws {
                    let saved = try await sample()
                    try await consume(saved)
                }
                @Step private func sample() throws -> Int {
                    try #when(Limits.allowed(value))
                    return value
                }
                @Step private mutating func consume(_ n: Int) { value = n + 1 }
            }
            """
        let declaration = try read(source)
        #expect(declaration.model == nil)
        #expect(!declaration.unresolved.isEmpty)
        let plan = try #require(declaration.processes.first?.plan)
        #expect(plan.locals.map(\.name) == ["saved"])
        #expect(plan.turns.count == 2)
        #expect(declaration.stepResults["sample"]?.payload?.trimmedDescription == "Int")
        #expect(declaration.stepResults["consume"]?.kind == .unit)
        #expect(Gate.check(source: source, file: "Transfer.swift").models.isEmpty)
        let library = "@TLALibrary enum Limits { static func allowed(_ n: Int) -> Bool { n > 0 } }"
        let linked = Gate.check(sources: [("Transfer.swift", source), ("Limits.swift", library)])
        try #require(linked.diagnostics.isEmpty, "\(linked.diagnostics)")
        #expect(linked.models.count == 1)

        let invalid = source.replacingOccurrences(of: "await consume(saved)", with: "await consume(true)")
        #expect(try read(invalid).processes.isEmpty)
    }

    @Test func aProgressStepWithAnImplicitCompletionKeepsItsQualifiedSignature() throws {
        let declaration = try read("""
            @TLAModel struct Transfer {
                private(set) var value = 2
                @Process private static func run() async throws {
                    try await begin()
                    try await finish()
                }
                @Step private func begin() -> SwiftTLA.Progress<Void> { .completed() }
                @Step private mutating func finish() { value = 0 }
            }
            """)
        try #require(declaration.model != nil, "\(declaration.unresolved)")
        let result = try #require(declaration.stepResults["begin"])
        #expect(result.kind == .progressUnit)
        #expect(result.qualified)
        #expect(result.payload?.trimmedDescription == "Void")
    }

    @Test func aProcedureCannotRequestAnOutputBetweenTurns() throws {
        let declaration = try read("""
            @TLAModel struct Reporter {
                @Outputs enum Output { case done }
                private(set) var count = 0
                @Process private static func run() async throws { try await report() }
                private func report() async throws {
                    try await step()
                    outputs.done()
                }
                @Step private mutating func step() { count += 1 }
            }
            """)
        let issue = try #require(declaration.diagnostics.first)
        #expect(issue.message == "Request an output inside a step. Code between steps is only order.")
        #expect(issue.node.trimmedDescription == "outputs.done()")
    }

    @Test func explicitOptionalResultsSurviveABranch() throws {
        let source = """
            @TLAModel struct Choice {
                private(set) var flag = true
                private(set) var seen: [Bool] = []
                @Process private static func run() async throws {
                    while let left = try await choose() {
                        if left { try await clear() } else { try await set() }
                        try await record(left)
                    }
                }
                @Step private func choose() -> Bool? {
                    guard seen.count < 2 else { return .none }
                    return .some(flag)
                }
                @Step private mutating func clear() { flag = false }
                @Step private mutating func set() { flag = true }
                @Step private mutating func record(_ left: Bool) { seen.append(left) }
            }
            """
        let declaration = try read(source)
        #expect(declaration.unresolved.isEmpty)
        let plan = try #require(declaration.processes.first?.plan)
        #expect(plan.locals.map(\.name) == ["left"])
        #expect(plan.turns.count == 4)
        let model = try #require(declaration.model)
        let module = try #require(Gate.check(source: source, file: "Choice.swift").models.first)
        #expect(try model.exported() == module.exported())
    }

    @Test func authoringFixUsesTheOriginalToken() throws {
        let result = try read("""
            // Another declaration precedes the model
            struct Other {}
            @TLAModel struct Mutable { var value = 0 }
            """)
        let first = try #require(result.diagnostics.first)
        #expect(result.unresolved.isEmpty)
        #expect(first.node.trimmedDescription == "value")
        #expect(!first.fixIts.isEmpty)
    }
}

extension DeclarationGateTests {
    @Test func anOldSpellingGetsTheSameMessageInBothHosts() throws {
        let source = """
            @TLAModel struct Counter {
                private(set) var value = 0
                @Action mutating func reset() throws { try require(value > 0); value = 0 }
            }
            """
        let declaration = try read(source)
        let module = Gate.check(source: source, file: "Counter.swift")
        #expect(declaration.diagnostics.map(\.message) == ["`require` is now `#when`: write `try #when(condition)`."])
        #expect(declaration.diagnostics.map(\.message) == module.diagnostics.map(\.message))
    }
}

extension DeclarationGateTests {
    @Test(arguments: ["@TLAName(\"bad-name\")", "@TLAName(name)", "@TLAName(\"One\") @TLAName(\"Two\")"])
    func invalidNamesFailEvenWhenAFieldTypeIsUnknown(_ attribute: String) throws {
        let source = "\(attribute) @TLAModel struct Signal { private(set) var color: Color = .red }"
        let declaration = try read(source)
        let issue = try #require(declaration.diagnostics.first)
        #expect(issue.message.contains("Give the model one TLA+ module name"))
        #expect(declaration.unresolved.isEmpty)
        #expect(Gate.check(source: source, file: "Signal.swift").diagnostics.map(\.message) == [issue.message])
    }
}

extension DeclarationGateTests {
    @Test(arguments: [
        ("@TLAModel(outputs: Log.self)", "",
         "Move the @Outputs enum inside the @TLAModel struct and remove outputs:."),
        ("@TLAModel(outputs: nil)", "",
         "Move the @Outputs enum inside the @TLAModel struct and remove outputs:."),
        ("@TLAModel", "@Outputs enum Log { case one }\n    @Outputs enum Other { case two }",
         "A model declares one @Outputs enum; `Log` already holds the outputs of `Recorder`.")
    ])
    func outputDeclarationIsCheckedBeforeTheBody(attribute: String, outputs: String, message: String) throws {
        let source = """
            struct Earlier {}
            \(attribute) struct Recorder {
                \(outputs)
                private(set) var value = 0
                @Action mutating func record() { value = 1 }
            }
            """
        let result = try read(source)
        #expect(result.diagnostics.map(\.message) == [message])
        #expect(result.unresolved.isEmpty)
        let module = Gate.check(source: source, file: "Recorder.swift")
        #expect(module.diagnostics.map(\.message) == [message])
        #expect(module.models.isEmpty)
    }

    @Test(arguments: [
        "@Outputs enum Log { case one }\n@TLAModel struct Recorder { private(set) var value = 0 }",
        "@TLAModel struct Recorder { private(set) var value = 0 }\nenum Space { @Outputs enum Log { case one } }",
        "@TLAModel struct Recorder {\n    struct Inner { @Outputs enum Log { case one } }\n    private(set) var value = 0\n}",
    ])
    func anOutputsEnumOutsideAModelIsRefused(source: String) {
        let module = Gate.check(source: source, file: "Recorder.swift")
        #expect(module.diagnostics.map(\.message)
            == ["Declare the @Outputs enum 'Log' inside its @TLAModel struct: a model's outputs belong to the model."])
        #expect(module.models.isEmpty)
    }

    @Test func aModelWithoutAnOutputsEnumHasNoOutputQueue() throws {
        let source = """
            @TLAModel struct Recorder {
                private(set) var value = 0
                @Action mutating func record() { value = 1 }
            }
            """
        let declaration = try #require(try read(source).model)
        #expect(declaration.fields.map { $0.name.swift } == ["value"])
        let module = try #require(Gate.check(source: source, file: "Recorder.swift").models.first)
        #expect(try declaration.exported() == module.exported())
    }

    @Test func aNestedOutputEnumIsReadWithTheModel() throws {
        func source(_ cases: String) -> String {
            """
            @TLAModel
            struct Visit {
                @Outputs enum Output: Hashable, Sendable { case \(cases) }
                private(set) var visits = 0
                @Process private static func run() async throws {
                    try await arrive()
                    try await depart()
                }
                @Step private mutating func arrive() {
                    visits += 1
                    outputs.arrived()
                }
                @Step private mutating func depart() { visits += 1 }
            }
            """
        }
        // The attached macro sees the nested enum: the declaration resolves on its own.
        let declaration = try read(source("arrived"))
        try #require(declaration.diagnostics.isEmpty, "\(declaration.diagnostics)")
        #expect(declaration.unresolved.isEmpty)
        let plan = try #require(declaration.processes.first?.plan)
        #expect(plan.turns.count == 2)
        let complete = Gate.check(source: source("arrived"), file: "Visit.swift")
        try #require(complete.diagnostics.isEmpty, "\(complete.diagnostics)")
        let resolved = try #require(complete.models.first?.processes.first?.plan)
        #expect(resolved.turns.map(\.sourceLabel) == plan.turns.map(\.sourceLabel))
        #expect(resolved.entry == plan.entry)
        // An output the enum does not declare is refused by both readers.
        #expect(try read(source("departed")).model == nil)
        let changed = Gate.check(source: source("departed"), file: "Visit.swift")
        #expect(changed.models.isEmpty)
        #expect(!changed.diagnostics.isEmpty)
    }
}

extension DeclarationGateTests {
    @Test func processDispatchUsesTheCheckedTurnsAndRunsEveryTurnInPlace() throws {
        let fixture = try fixtureDeclaration(of: "SequentialLateRefusal", in: "SequentialRunToCompletionFixtures.swift")
        let declaration = try #require(fixture.as(StructDeclSyntax.self))
        let checked = Gate.check(declaration: declaration)
        let model = try #require(checked.model, "\(checked.unresolved)")
        let expansion = try ModelSourceCompiler.parseForExpansion(declaration, checked: checked)
        let authored = try #require(expansion.model.surface.authoredStruct)
        #expect(authored.processes == model.processes)
        #expect(authored.actions.isEmpty)
        // Every refusal comes before its turn's first write, so no turn needs a copy.
        #expect(authored.inPlaceSteps.isSuperset(of: ["prepare", "stall"]))
    }

    @Test func actionLabelsComeFromTheSameDeclarationAsTheDispatchCase() throws {
        let source = """
            @TLAModel struct Switchboard {
                private(set) var port = 0
                @TLAName("Connect") @Action mutating func `switch`(@In(1...2) to destination: Int) {
                    port = destination
                }
            }
            """
        let declaration = try #require(Parser.parse(source: source).statements.first?.item.as(StructDeclSyntax.self))
        let checked = Gate.check(declaration: declaration)
        let model = try #require(checked.model, "\(checked.unresolved)")
        #expect(model.actions.map(\.name.tla) == ["Connect"])
        let expansion = try ModelSourceCompiler.parseForExpansion(declaration, checked: checked)
        let surface = expansion.model.surface
        #expect(surface.actionCases == ["Connect": .init(identifier: "`switch`", labels: ["to"])])
        #expect(surface.actionCases["Connect"]?.name == "switch")
        #expect(surface.authoredStruct?.actions["switch"]?.labels == ["to"])
    }
}

extension DeclarationGateTests {
    @Test(arguments: [
        ("init() { count = 0 }", "Give `init` a parameter named `limit` for this setting."),
        ("init(limit: Int) { count = 0 }", "Store the setting with `self.limit = limit`."),
        ("init(limit: Int) { self.limit = limit; self.limit = limit; count = 0 }", "Set `limit` once in `init`."),
        ("init(limit: Int) { self.limit = limit; count = 1; self.count = 2 }", "Set `count` once in `init`."),
        ("init(limit: Int) { self.limit = limit + 1; count = 0 }", "`limit` takes the parameter of the same name, unchanged.")
    ])
    func initializerStoresAreCheckedEvenWithAnUnresolvedSibling(initializer: String, message: String) throws {
        let source = """
            @TLAModel struct Counter {
                let limit: Int
                private(set) var count: Int
                private(set) var color: Color = .red
                \(initializer)
            }
            """
        let declaration = try read(source)
        #expect(declaration.diagnostics.first?.message == message)
        let module = Gate.check(source: "enum Color: String, CaseIterable { case red }\n" + source, file: "Counter.swift")
        #expect(module.diagnostics.first?.message == message)
        #expect(module.models.isEmpty)
    }

    @Test func initializerKeepsEscapedNamesAndOperatorOrder() throws {
        let source = """
            @TLAModel struct Counter {
                let `repeat`: Int
                private(set) var `switch`: Int
                init(`repeat`: Int) { self.`repeat` = `repeat`; self.`switch` = `repeat` + 2 * 3 }
            }
            """
        let model = try #require(Parser.parse(source: source).statements.first?.item.as(StructDeclSyntax.self))
        let checked = Gate.check(declaration: model)
        let plan = try #require(checked.header?.initializer)
        let initializer = try #require(model.memberBlock.members.last?.decl.as(InitializerDeclSyntax.self))
        let starts = try plan.stateStarts(in: initializer)
        #expect(starts.map(\.name) == ["`switch`"])
        #expect(starts.map(\.value.trimmedDescription) == ["`repeat` + 2 * 3"])
        let declaration = try #require(checked.model)
        let module = try #require(Gate.check(source: source, file: "Counter.swift").models.first)
        #expect(try declaration.exported() == module.exported())
    }
}

extension DeclarationGateTests {
    @Test func rawTernaryUsesSwiftPrecedenceAndAssociativity() throws {
        let source = Parser.parse(source: "let choice = ready && allowed ? 1 + 2 * 3 : retry ? 4 : 5")
        let value = try #require(source.statements.first?.item.as(VariableDeclSyntax.self)?.bindings.first?.initializer?.value)
        let conditional = try #require(Gate.swiftConditional(value))
        let condition = try #require(conditional.condition.as(InfixOperatorExprSyntax.self))
        #expect(condition.operator.as(BinaryOperatorExprSyntax.self)?.operator.text == "&&")
        let sum = try #require(conditional.then.as(InfixOperatorExprSyntax.self))
        #expect(sum.operator.as(BinaryOperatorExprSyntax.self)?.operator.text == "+")
        #expect(sum.rightOperand.as(InfixOperatorExprSyntax.self)?.operator.as(BinaryOperatorExprSyntax.self)?.operator.text == "*")
        let retry = try #require(Gate.swiftConditional(conditional.else))
        #expect(retry.condition.trimmedDescription == "retry")
        #expect(retry.then.trimmedDescription == "4")
        #expect(retry.else.trimmedDescription == "5")
    }
}


extension DeclarationGateTests {
    @Test(arguments: [false, true])
    func sourceDriverRetainsCheckedClaimsWithoutAProcess(throwingAction: Bool) throws {
        let action = throwingAction ? """
            @Action mutating func bump() throws {
                try #when(count < 2)
                count += 1
            }
            """ : ""
        let source = """
            @TLAModel struct Counter {
                private(set) var count = 1
                private var doubled: Int { count * 2 }
                \(action)
                @TLAName("DirectBound") @Invariant var directBound: Bool { count > 0 }
                @TLAName("DerivedBound") @Invariant var derivedBound: Bool { doubled >= 2 }
            }
            """
        let declaration = try #require(Parser.parse(source: source).statements.first?.item.as(StructDeclSyntax.self))
        let checked = Gate.check(declaration: declaration)
        try #require(checked.diagnostics.isEmpty && checked.unresolved.isEmpty)
        let model = try #require(checked.model)
        #expect(model.actions.count == (throwingAction ? 1 : 0))
        #expect(model.claims.map(\.name.tla) == ["DirectBound", "DerivedBound"])
        let sourceDriver = try ModelSourceCompiler.parseForExpansion(declaration)
        let explicit = try ModelSourceCompiler.parseForExpansion(declaration, checked: checked)
        for expansion in [sourceDriver, explicit] {
            #expect(expansion.authored.checkedModel == model)
            #expect(expansion.authored.properties.map(\.claimIndex) == [0, 1])
            let surface = try #require(expansion.model.surface.authoredStruct)
            #expect(surface.invariants.mapValues(\.query?.context) == ["DirectBound": .value, "DerivedBound": .value])
        }
        // Both expansion hosts must emit the same authored receiver for both claims.
        let inferred = try sourceDriver.model.stateQueries().map(\.trimmedDescription)
        let supplied = try explicit.model.stateQueries().map(\.trimmedDescription)
        #expect(!supplied.isEmpty)
        #expect(inferred == supplied)
    }
}

extension DeclarationGateTests {
    @Test func inPlaceEligibilityFollowsTheResolvedCalleeAndBranchOrdering() throws {
        let checked = try read("""
            @TLAModel struct Transfer {
                private(set) var value = 0

                private mutating func add(_ n: Int) throws {
                    try #when(n > 0)
                    value += n
                }

                @Action mutating func begin() throws { try add(1) }
                @Action mutating func fork() throws {
                    let n = try #oneOf([1, 2])
                    value = n
                }
            }
            """)
        try #require(checked.model != nil, "\(checked.unresolved)")
        #expect(checked.inPlaceSteps == ["begin"])
    }
}

extension DeclarationGateTests {
    @Test("An in-place-only input model can dispatch or refuse without a machine step")
    func completeHeldInputs() throws {
        let source = """
            @TLAModel struct Window {
                private(set) var value = 0
                @Action mutating func clear() { value = 0 }
                @Action mutating func write(@In(1...2) slot: Int) throws {
                    try #when(value == 0)
                    value = slot
                }
            }
            """
        let declaration = try #require(Parser.parse(source: source).statements.first?.item.as(StructDeclSyntax.self))
        let compilation = try ModelSourceCompiler.parseForExpansion(declaration).model
        // Engine sources with linked helpers lack the isolated value-step surface.
        var surface = compilation.surface
        surface.emitsValueStep = false
        let machine = try MacroCompilation(program: compilation.program, surface: surface)
        var emitter = SwiftEmitter(model: machine)
        let methods = try emitter.machineMembers().compactMap { $0.as(FunctionDeclSyntax.self) }.map { $0.name.text }
        try #require(methods.contains("_heldApply"))
        #expect(!methods.contains("_heldStep"))
    }
}
