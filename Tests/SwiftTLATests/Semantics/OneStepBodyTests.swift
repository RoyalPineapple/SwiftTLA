import Foundation
import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftTLACompilerSupport
import SwiftTLAGateCore
import Testing
@testable import SwiftTLA
import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

private var stepGrowthBenchmarkRequested: Bool {
    ProcessInfo.processInfo.environment["SWIFTTLA_STEP_GROWTH_BENCHMARK"] == "1"
}

private func stagedCounterSource(actions: [String], operation: String) -> String {
    let steps = actions.map { name in
        """
        @Step private mutating func \(name)() {
            written = true
            value = value \(operation) 1
        }
        """
    }
    let turns = actions.map { "try await \($0)()" }.joined(separator: "\n")
    return """
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel
        struct Counter {
            private(set) var value: Int = #anyOf(Set([0, 9_223_372_036_854_775_807]))
            private(set) var written: Bool = false

            @TLAName("counter") @Process private static func run() async throws {
                \(turns)
            }

            \(steps.joined(separator: "\n"))
        }
        """
}

private func stepGrowthClient(actions: [String], delta: Int) -> String {
    let actionCases = actions.map { ".\($0)" }.joined(separator: ", ")
    return #"""
        import SwiftTLA

        @main struct StepGrowthClient {
            static func main() throws {
                try exercise(delta: \#(delta))
            }

            private static func exercise(delta: Int) throws {
                let actions: [Counter.Action] = [\#(actionCases)]
                let initial = try Counter.Machine.makeMachine(.init(value: 0, written: false))
                let graph = try ReachabilityGraph(initialMachines: [initial], maximumStates: actions.count + 2)
                let edges = graph.transitions
                precondition(edges.count == actions.count + 1, "The complete graph must reach every prefix")
                precondition(graph.initialStates == [initial.snapshot])

                var sent = initial
                for (index, action) in actions.enumerated() {
                    let before = sent.snapshot
                    try sent.step(action)
                    let successors = edges[before] ?? []
                    precondition(successors.count == 1, "Expected exactly one enabled action at each prefix")
                    precondition(successors[0].action == action && successors[0].target == sent.snapshot)
                    precondition(sent.state.value == (index + 1) * delta && sent.state.written)
                }
                var ran = initial
                let completed = try ran.runToCompletion(maximumSteps: actions.count)
                precondition(completed == actions.count && ran.snapshot == sent.snapshot)

                let steps = 65_536
                let runs = steps / actions.count
                for sample in 1...3 {
                    try measure("send", sample: sample, initial: initial, runs: runs, steps: steps, delta: delta) { machine in
                        for action in actions { try machine.step(action) }
                    }
                    try measure("run", sample: sample, initial: initial, runs: runs, steps: steps, delta: delta) { machine in
                        _ = try machine.runToCompletion(maximumSteps: actions.count)
                    }
                }
            }

            private static func measure(_ path: String, sample: Int, initial: Counter.Machine, runs: Int,
                                        steps: Int, delta: Int, body: (inout Counter.Machine) throws -> Void) rethrows {
                let start = ContinuousClock.now
                var total = 0
                for _ in 0..<runs {
                    var machine = initial
                    try body(&machine)
                    total += machine.state.value
                }
                let elapsed = ContinuousClock.now - start
                precondition(total == steps * delta)
                print("machine-growth-runtime actions=\(steps / runs) delta=\(delta) path=\(path)"
                    + " sample=\(sample) runs=\(runs) steps=\(steps) wall=\(elapsed)")
            }
        }
        """#
}

/// Parse generated declarations with the same stack as the command-line generator. A Swift Testing
/// worker on macOS has only 512 KB. Keep the assertions on the original test task.
func onGeneratorStack<Value: Sendable>(_ work: @escaping @Sendable () -> Value) async -> Value {
    await withCheckedContinuation { continuation in
        let thread = Thread { continuation.resume(returning: work()) }
        thread.stackSize = 8 << 20
        thread.start()
    }
}

/// The functions a generated machine declares, read from its syntax.
private struct MachineFunctions {
    /// Each member function by name.
    let functions: [String: FunctionDeclSyntax]

    init(_ members: [DeclSyntax]) {
        var functions: [String: FunctionDeclSyntax] = [:]
        for member in members {
            if let function = member.as(FunctionDeclSyntax.self) { functions[function.name.text] = function }
        }
        self.functions = functions
    }

    /// The machine struct nested in the model struct of a generated file.
    ///
    /// SwiftSyntax's parser recurses once per nesting level, and a debug build of it overflows a Swift Testing worker
    /// thread (512 KB on macOS) on the engine machines' nested expressions. The compiler parses them on its own large
    /// stack, so the file is parsed here on a thread with the 8 MB a main thread has.
    init(file: String) async throws {
        let source = try await onGeneratorStack { Result { try MacroExpansionHost.parseEngineSource(file) } }.get()
        let model = try #require(source.statements.compactMap { $0.item.as(StructDeclSyntax.self) }.first)
        let machine = try #require(model.memberBlock.members.compactMap { $0.decl.as(StructDeclSyntax.self) }
            .first { $0.name.text == "Machine" })
        self.init(machine.memberBlock.members.map(\.decl))
    }

    /// Whether the body calls the given function, optionally with a particular first argument.
    static func calls(_ function: FunctionDeclSyntax, _ callee: String, on receiver: String? = "Self",
                      firstArgument: [String] = []) -> Bool {
        count(function, callee, on: receiver, firstArgument: firstArgument) > 0
    }

    /// How many times the body calls the given function.
    static func count(_ function: FunctionDeclSyntax, _ callee: String, on receiver: String? = "Self",
                      firstArgument: [String] = []) -> Int {
        guard let body = function.body else { return 0 }
        let tokens = body.tokens(viewMode: .sourceAccurate).map(\.text)
        let name = (receiver.map { [$0, "."] } ?? []) + [callee]
        let prefix = name + ["("] + firstArgument
        let trailingClosure = name + ["{"]
        return tokens.indices.filter { index in
            if receiver == nil, index > 0, tokens[index - 1] == "." { return false }
            let call = tokens[index...]
            return call.starts(with: prefix) || (firstArgument.isEmpty && call.starts(with: trailingClosure))
        }.count
    }

    /// The functions that run an author's step method, with the number of times each runs one. A machine that steps
    /// through the author's methods runs each step in one place, the action's successor function, which `step`, `send`
    /// and the checker all reach.
    var authoredStepRunners: [String: Int] {
        functions.compactMapValues { function in
            let count = Self.count(function, "_forEachAuthoredSuccessor", on: "SwiftTLA")
            return count == 0 ? nil : count
        }
    }
}

/// Each step has one body in the generated machine, the author's own method, which one function runs and which the
/// checker, `step` and `send` all reach; no other function holds its update.
struct OneStepBodyTests {
    @Test("An async service model takes its input and its continuation on the authored value")
    func heldAsyncGateway() async throws {
        let source = """
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            struct Checkout {
                protocol Payments: Sendable { func charge() async -> Bool }
                @Service @Fair var payments: any Payments
                private(set) var paying = false
                private(set) var paid = false

                @Action mutating func pay() throws {
                    try #when(!paying)
                    paying = true
                }

                @Process private mutating func settle() async throws {
                    try await started()
                    let receipt = await payments.charge()
                    try await finish(receipt)
                }

                @Step private func started() throws { try #when(paying) }
                @Step private mutating func finish(_ receipt: Bool) {
                    paid = receipt
                    paying = false
                }
            }
            """
        let expanded = try await onGeneratorStack {
            Result {
                let file = Parser.parse(source: source)
                let context = BasicMacroExpansionContext(
                    sourceFiles: [file: .init(moduleName: "GeneratedConsumer", fullFilePath: "Checkout.swift")])
                return try MacroExpansionHost.expandEngineModel(file, in: context)
            }
        }.get()
        let machine = try await MachineFunctions(file: expanded)
        let apply = try #require(machine.functions["_heldApply"])
        let turn = try #require(machine.functions["_authoredTurn"])
        #expect(MachineFunctions.count(apply, "_stepInput", on: "Checkout") == 1)
        #expect(MachineFunctions.count(turn, "_pickInPlace", on: "SwiftTLA") > 0)
        #expect(MachineFunctions.count(turn, "_systemInsideSteps", on: nil) == 0)
        #expect(machine.functions["_heldStep"] == nil)
    }

    @Test("A held guard asks the machine about the input and runs the process method once")
    func heldEnabledness() async throws {
        let source = """
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            struct WaitsForOpening {
                private(set) var ready = false
                private(set) var count = 0

                @Action mutating func open() throws {
                    try #when(!ready)
                    ready = true
                }

                @Process private static func run() async throws {
                    while true { try await move() }
                }

                @Step private mutating func move() throws {
                    try #when(!isEnabled(.action(.open)) && count < 2)
                    count += 1
                }
            }
            """
        let expanded = try await onGeneratorStack {
            Result {
                let file = Parser.parse(source: source)
                let context = BasicMacroExpansionContext(
                    sourceFiles: [file: .init(moduleName: "GeneratedConsumer", fullFilePath: "WaitsForOpening.swift")])
                return try MacroExpansionHost.expandEngineModel(file, in: context)
            }
        }.get()
        let machine = try await MachineFunctions(file: expanded)
        let take = try #require(machine.functions["_heldTake"])
        let turn = try #require(machine.functions["_authoredTurn"])
        let apply = try #require(machine.functions["_heldApply"])
        #expect(MachineFunctions.count(take, "_authoredTurn", on: nil) == 1)
        #expect(MachineFunctions.count(turn, "_withAuthoredEnablednessInPlace", on: "SwiftTLA") == 1)
        #expect(MachineFunctions.count(turn, "_heldMachine", on: nil) == 1)
        #expect(MachineFunctions.count(turn, "`move`", on: "_model") == 1)
        #expect(MachineFunctions.count(turn, "`open`", on: "_model") == 0)
        #expect(MachineFunctions.count(apply, "_stepInput", on: "WaitsForOpening") == 1)
        #expect(machine.functions["_heldStep"] == nil)
    }

    @Test("A single held process resumes its saved result in place with or without a procedure frame",
          arguments: [false, true])
    func heldContinuation(framed: Bool) async throws {
        let source = """
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel struct Reader {
                private(set) var picked = 0

                @Process private static func run() async throws {
                    let saved = try await sample()
                    \(framed ? "try await replace(9)" : "")
                    try await record(saved)
                }

                \(framed ? "private mutating func replace(_ n: Int) async { await write(n) }" : "")
                \(framed ? "@Step private mutating func write(_ n: Int) { picked = n }" : "")
                @Step private func sample() -> Progress<Int> { .completed(1) }
                @Step private mutating func record(_ saved: Int) { picked = saved }
            }
            """
        let expanded = try await onGeneratorStack {
            Result {
                let file = Parser.parse(source: source)
                let context = BasicMacroExpansionContext(
                    sourceFiles: [file: .init(moduleName: "GeneratedConsumer", fullFilePath: "Reader.swift")])
                return try MacroExpansionHost.expandEngineModel(file, in: context)
            }
        }.get()
        let machine = try await MachineFunctions(file: expanded)
        let take = try #require(machine.functions["_heldTake"])
        let turn = try #require(machine.functions["_authoredTurn"])
        #expect(MachineFunctions.count(take, "_authoredTurn", on: nil) == 1)
        #expect(MachineFunctions.count(turn, "`sample`", on: "_model") == 1)
        #expect(MachineFunctions.count(turn, "`record`", on: "_model") == 1)
        #expect(MachineFunctions.count(turn, "`write`", on: "_model") == (framed ? 1 : 0))
        #expect(machine.functions["_heldStep"] == nil)
    }

    @Test("An imported helper resolves before a held input can publish and then refuse")
    func heldInputWriteOrder() async throws {
        let rules = "@TLALibrary enum Rules { static func permits(_ n: Int) -> Bool { n == 1 } }"
        func source(_ body: String) -> String {
            """
            import Limits
            @TLAModel struct Selection {
                @Outputs enum Output: Hashable, Sendable { case selected(value: Int) }
                private(set) var value = 0

                @Action mutating func clear() throws {
                    try #when(value > 0)
                    value = 0
                }

                @Action mutating func select() throws {
                    let picked = try #oneOf(1...2)
                    let permitted = Rules.permits(picked)
                    let clearing = isEnabled(.action(.clear))
                    \(body)
                    value = picked
                }
            }
            """
        }
        let guardLine = "try #when(permitted && !clearing)"
        let output = "outputs.selected(value: picked)"
        let early = source("\(guardLine); \(output)")
        let late = source("\(output); \(guardLine)")
        for input in [early, late] {
            let declaration = try #require(Parser.parse(source: input).statements.compactMap {
                $0.item.as(StructDeclSyntax.self)
            }.first)
            // A local with inferred type needs the actual result type of Rules.permits.
            let isolated = Gate.check(declaration: declaration)
            #expect(isolated.model == nil)
            #expect(isolated.choosingInputs == nil)
        }
        func check(_ input: String) -> Gate.Result {
            Gate.check(sources: [("Selection.swift", input)], libraries: ["Limits": [("Rules.swift", rules)]])
        }
        let accepted = check(early)
        try #require(accepted.diagnostics.isEmpty, "\(accepted.diagnostics)")
        #expect(accepted.models.count == 1)
        let rejected = check(late)
        let reason = "`try #when` comes before the first assignment"
        #expect(rejected.models.isEmpty)
        #expect(rejected.diagnostics.contains { $0.message.hasPrefix(reason) })

        let library = Parser.parse(source: rules)
        func expand(_ input: String, in context: BasicMacroExpansionContext) throws -> String {
            let model = Parser.parse(source: input)
            return try MacroExpansionHost.expandEngineSource(model, target: [library, model], in: context)
        }

        let valid = BasicMacroExpansionContext()
        let expanded = try expand(early, in: valid)
        try #require(valid.diagnostics.isEmpty, "\(valid.diagnostics.map(\.message))")
        let machine = try await MachineFunctions(file: expanded)
        #expect(machine.functions["_heldApply"] != nil)

        let invalid = BasicMacroExpansionContext()
        let refused = try? expand(late, in: invalid)
        #expect(invalid.diagnostics.contains { $0.message.contains(reason) })
        #expect(refused?.contains("func _heldApply(") != true)
    }

    @Test("A claim using a linked helper preserves in-place turns and rejects a refusal after a write")
    func linkedInvariantChecksTheStep() async throws {
        // The generator was built with EngineGraphs.firstEdge. The target replaces it with hasLoop.
        let library = Parser.parse(source: """
            @TLAShared
            struct NumberedGraph: Hashable, Sendable {
                let count: Int
                let offsets: [Int]
                let targets: [Int]
            }
            @TLALibrary
            enum EngineGraphs {
                static func hasLoop(_ graph: NumberedGraph) -> Bool {
                    graph.count == 1 && graph.targets == [1]
                }
            }
            """)
        func expand(_ step: String, claim: String, in context: BasicMacroExpansionContext) throws -> String {
            let model = Parser.parse(source: """
                @TLAModel
                struct Walk {
                    @Outputs enum Output: Hashable, Sendable { case stepped }
                    private(set) var started: Int = 0
                    private(set) var graph = NumberedGraph(count: 1, offsets: [0, 1], targets: [1])
                    @Action mutating func begin(graph: NumberedGraph) { self.graph = graph }
                    @Process private static func run() async throws {
                        while true { try await advance() }
                    }
                    @Step private mutating func advance() throws { \(step) }
                    @Invariant var returnsToStart: Bool { \(claim) }
                }
                """)
            return try MacroExpansionHost.expandEngineSource(model, target: [library, model], in: context)
        }

        let early = "try #when(started == 0); started += 1"
        let claim = "EngineGraphs.hasLoop(graph)"
        let context = BasicMacroExpansionContext()
        let expanded = try expand(early, claim: claim, in: context)
        try #require(context.diagnostics.isEmpty, "\(context.diagnostics.map(\.message))")
        let machine = try await MachineFunctions(file: expanded)
        let turn = try #require(machine.functions["_authoredTurn"])
        #expect(MachineFunctions.count(turn, "`advance`", on: "_model") == 1)

        let late = BasicMacroExpansionContext()
        _ = try? expand("started += 1; try #when(started == 0)", claim: claim, in: late)
        #expect(late.diagnostics.contains { $0.message.contains("`try #when` comes before the first assignment") })

        let stale = BasicMacroExpansionContext()
        _ = try? expand(early, claim: "EngineGraphs.firstEdge(of: 1, in: graph) == 1", in: stale)
        #expect(stale.diagnostics.contains { $0.message.contains("unsupported invariant expression") })
    }

    @Test("Adding sequential actions preserves the shared execution path and nesting", arguments: [false, true])
    func sharedBodiesAsActionsGrow(adds: Bool) throws {
        var depths: [Int] = []
        for count in [1, 4, 16] {
            let names = (0..<count).map { "advance\($0)" }
            let operation = adds ? "+" : "-"
            // Keep the single-write control separate from the benchmark with a preceding Boolean write.
            let steps = names.map { "@Step private mutating func \($0)() { value = value \(operation) 1 }" }
            let turns = names.map { "try await \($0)()" }.joined(separator: "\n")
            let source = """
                @TLAModel
                struct Counter {
                    private(set) var value: Int = 0
                    private(set) var marker: String = ""

                    @TLAName("counter") @Process private static func run() async throws {
                        \(turns)
                    }

                    \(steps.joined(separator: "\n"))
                }
                """
            let model = try CompiledModel(source: source, declarationNamed: "Counter")
            let members = try model.nativeMembers()
            let declaration = try #require(members.compactMap { $0.as(StructDeclSyntax.self) }.first { $0.name.text == "Machine" })
            let machine = MachineFunctions(declaration.memberBlock.members.map(\.decl))
            let actions = model.program.behavior.actions.filter { !$0.isTermination }
            try #require(actions.count == count)
            for (index, action) in actions.enumerated() {
                guard case .authoredTurn(let turn) = action.body else {
                    Issue.record("Expected a reference to the authored turn for \(names[index])")
                    return
                }
                #expect(action.declaration.name == names[index])
                #expect(turn.index == index)
                #expect(turn.method == names[index])
            }
            // `_step`, which `step` runs with a picker, reaches the successor functions through the one action
            // router, as the checker does.
            let step = try #require(machine.functions["_step"])
            let apply = try #require(machine.functions["_applySelected"])
            let outcome = try #require(machine.functions["_sendOutcome"])
            #expect(MachineFunctions.calls(step, "_applySelected", on: nil, firstArgument: ["action"]))
            #expect(MachineFunctions.calls(apply, "_sendOutcome", on: nil, firstArgument: ["for", ":", "action"]))
            #expect(MachineFunctions.calls(outcome, "_visitOutcomes", on: nil, firstArgument: ["for", ":", "action"]))
            let routers = declaration.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }.filter {
                $0.name.text == "_visitOutcomes" && $0.signature.parameterClause.parameters.first?.firstName.text == "for"
            }
            try #require(routers.count == 1)
            let walk = try #require(machine.functions["visitOutcomes"])
            #expect(MachineFunctions.count(walk, "_visitOutcomes", on: nil, firstArgument: ["for", ":", "action"]) == 1)
            // A finished process's Terminating step calls a method the expansion writes, so it has a runner too.
            let stepped = model.program.behavior.actions
            let runners = machine.authoredStepRunners
            #expect(Set(runners.keys) == Set(stepped.map { "_visitSuccessors\($0.id.ordinal)" }), "\(runners)")
            for action in stepped {
                let ordinal = action.id.ordinal
                #expect(runners["_visitSuccessors\(ordinal)"] == 1, "\(action.declaration.name)")
                #expect(MachineFunctions.calls(routers[0], "_visitSuccessors\(ordinal)"), "\(action.declaration.name)")
            }
            var depth = 0, maximum = 0
            for token in declaration.tokens(viewMode: .sourceAccurate) {
                if token.tokenKind == .leftBrace { depth += 1 }
                if token.tokenKind == .rightBrace { depth -= 1 }
                maximum = max(maximum, depth)
            }
            depths.append(maximum)
            let text = declaration.trimmedDescription
            print("machine-growth op=\(operation) route=inline actions=\(count) bytes=\(text.utf8.count) lines=\(text.split(separator: "\n").count) braces=\(maximum)")
        }
        #expect(depths[2] == depths[1])
    }

    @Test("The same method and process position cannot bind a changed step body")
    func rejectsDifferentBodyAtSameTurn() throws {
        func counter(_ operation: String) throws -> MacroCompilation {
            let source = stagedCounterSource(actions: ["advance"], operation: operation)
            let file = Parser.parse(source: source)
            let declaration = try #require(file.statements.compactMap { $0.item.as(StructDeclSyntax.self) }.first)
            return try ModelSourceCompiler.parseForExpansion(declaration).model
        }

        let increment = try counter("+")
        let decrement = try counter("-")
        for model in [increment, decrement] {
            let action = try #require(model.program.behavior.actions.first { $0.declaration.name == "advance" })
            guard case .authoredTurn(let turn) = action.body else {
                Issue.record("Expected an authored turn for advance")
                return
            }
            #expect(turn.index == 0)
            #expect(turn.method == "advance")
        }
        do {
            _ = try MacroCompilation(program: increment.program, surface: decrement.surface)
            Issue.record("A turn checked as an increment bound a decrement")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .unsupportedAuthoredStep)
            #expect(diagnostic.path == "actions.advance")
        }
    }

    @Test("Turns with choices, assertions, outputs or an unresolved sibling bind to the author's method", arguments: [
        ("let picked = #oneOf([1, 2]); if picked == 1 { value = picked } else { value = 3 }", 0, 2),
        ("value = 1; assert(value == 1)", 1, 0),
        ("outputs.written(value: value); value = 1", 0, 0),
        ("value = Sibling.next(value)", 0, 0)
    ] as [(String, Int, Int)])
    func everyTurnBindsToItsMethod(body: String, assertions: Int, arms: Int) throws {
        let source = """
            @TLAModel
            struct Counter {
                @Outputs enum CounterOutput: Hashable, Sendable { case written(value: Int) }
                private(set) var value: Int = 0

                @TLAName("counter") @Process private static func run() async throws { try await advance() }

                @Step private mutating func advance() { \(body) }
            }
            """
        let model = try CompiledModel(source: source, declarationNamed: "Counter")
        let action = try #require(model.program.behavior.actions.first { $0.declaration.name == "advance" })
        guard case .authoredTurn(let turn) = action.body else {
            Issue.record("Expected an authored turn for advance")
            return
        }
        #expect(turn.method == "advance")

        let declaration = try #require(Parser.parse(source: source).statements.compactMap {
            $0.item.as(StructDeclSyntax.self)
        }.first)
        let plan = try #require(Gate.check(declaration: declaration).processes.first?.plan)
        #expect(plan.assertionSites.count == assertions)
        #expect(plan.turns.flatMap(\.choiceArms).count == arms)

        // The machine calls the author's method once per turn. A turn that asserts runs under the check's record of
        // its asserts, so a false assertion removes only the path it is on; the invariant asks the same method.
        let generated = try model.nativeMembers().map(\.description).joined().filter { !$0.isWhitespace }
        #expect(generated.components(separatedBy: "trySwiftTLA._authoredStep($0.`advance`())").count == 2 + assertions)
        #expect(generated.contains("_forEachAuthoredSuccessor(of:_model,sites:") == (assertions > 0))
        #expect(!generated.contains("_swiftTLAAsserting"))
        #expect(generated.contains("_assertionHolds") == (assertions > 0))
    }

    @Test("Compile and execute matched generated action families at increasing sizes",
          .enabled(if: stepGrowthBenchmarkRequested))
    func compiledActionGrowth() async throws {
        for (operation, delta) in [("-", -1), ("+", 1)] {
            for count in [1, 4, 16] {
                let actions = (0..<count).map { "advance\($0)" }
                let source = stagedCounterSource(actions: actions, operation: operation)
                let (expansion, diagnostics, expansionTime) = await onGeneratorStack {
                    let start = ContinuousClock.now
                    let file = Parser.parse(source: source)
                    let context = BasicMacroExpansionContext(
                        sourceFiles: [file: .init(moduleName: "GeneratedConsumer", fullFilePath: "Counter.swift")])
                    let expanded = Result { try MacroExpansionHost.expandEngineModel(file, in: context) }
                    return (expanded, context.diagnostics.map(\.message), ContinuousClock.now - start)
                }
                try #require(diagnostics.isEmpty, Comment(rawValue: diagnostics.joined(separator: "\n")))
                let expanded = try expansion.get()
                let files = [("Counter.swift", expanded), ("Client.swift", stepGrowthClient(actions: actions, delta: delta))]
                var build: ExternalConsumerBuildMeasurement?
                let result = try runExternalGeneratedConsumer(files: files, recordBuild: { build = $0 })
                try #require(result.status == 0, Comment(rawValue: result.output))
                let measurement = try #require(build)
                print("machine-growth-build op=\(operation) actions=\(count) authoredBytes=\(source.utf8.count)"
                    + " expandedBytes=\(expanded.utf8.count) expandedLines=\(expanded.split(separator: "\n").count)"
                    + " expansionWall=\(expansionTime)"
                    + " compileLinkWall=\(measurement.wallTime) executableBytes=\(measurement.executableBytes)")
                print(result.output, terminator: "")
            }
        }
    }

    @Test("every action of a fixture machine runs the author's method in exactly one function, and nothing else holds its update")
    func fixtureMachines() throws {
        func check<Model>(_ model: Model.Type, in file: String) throws {
            let compiled = try compiledFixture(model, in: file)
            let generated = try #require(try compiled.nativeMembers().compactMap { $0.as(StructDeclSyntax.self) }
                .first { $0.name.text == "Machine" })
            let machine = MachineFunctions(generated.memberBlock.members.map(\.decl))
            let runners = machine.authoredStepRunners
            // A finished process's Terminating step calls a method the expansion writes, so it has a runner too.
            let actions = compiled.program.behavior.actions
            #expect(Set(runners.keys) == Set(actions.map { "_visitSuccessors\($0.id.ordinal)" }), "\(model) \(runners)")
            for action in actions {
                #expect(runners["_visitSuccessors\(action.id.ordinal)"] == 1, "\(model) \(action.declaration.name)")
            }
        }
        let sequential = "SequentialRunToCompletionFixtures.swift", inPlace = "InPlaceCollectionStepFixtures.swift"
        try check(SequentialInputSum.self, in: sequential)
        try check(ConditionalCollectionWrites.self, in: sequential)
        try check(SequentialSendBetweenInlineSteps.self, in: sequential)
        try check(SequentialTwoArmStep.self, in: sequential)
        try check(InPlaceSetSteps.self, in: inPlace)
        try check(InPlaceDictionarySteps.self, in: inPlace)
        try check(InPlaceArraySteps.self, in: inPlace)
        try check(InPlacePayloadSteps.self, in: inPlace)
        try check(ConditionalScalarScan.self, in: "ConditionalScalarStepFixtures.swift")
    }
}
