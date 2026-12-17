import Foundation
import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftTLACompilerSupport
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
        mutating func \(name)() {
            written = true
            value = value \(operation) 1
        }
        """
    }
    let turns = actions.map { "await \($0)()" }.joined(separator: "\n")
    return """
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel
        struct Counter {
            var value: Int = anyOf(Set([0, 9_223_372_036_854_775_807]))
            var written: Bool = false

            @Process("counter") static func run() async throws {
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
                    try sent.send(action)
                    let successors = edges[before] ?? []
                    precondition(successors.count == 1, "Expected exactly one enabled action at each prefix")
                    precondition(successors[0].action == action && successors[0].target == sent.snapshot)
                    precondition(sent.state.value == (index + 1) * delta && sent.state.written)
                }
                var ran = initial
                let completed = try ran.runToCompletion(maximumSteps: actions.count)
                precondition(completed == actions.count && ran.snapshot == sent.snapshot)

                if delta == 1 {
                    var attempted = try Counter.Machine.makeMachine(.init(value: Int.max, written: false))
                    let before = attempted.snapshot
                    try expectOverflow { try attempted.send(actions[0]) }
                    precondition(attempted.snapshot == before, "send must leave the preceding write uncommitted")
                    try expectOverflow { _ = try attempted.runToCompletion(maximumSteps: actions.count) }
                    precondition(attempted.snapshot == before, "A failed action must leave the preceding write uncommitted")
                }

                let steps = 65_536
                let runs = steps / actions.count
                for sample in 1...3 {
                    try measure("send", sample: sample, initial: initial, runs: runs, steps: steps, delta: delta) { machine in
                        for action in actions { try machine.send(action) }
                    }
                    try measure("run", sample: sample, initial: initial, runs: runs, steps: steps, delta: delta) { machine in
                        _ = try machine.runToCompletion(maximumSteps: actions.count)
                    }
                }
            }

            private static func expectOverflow(_ body: () throws -> Void) throws {
                do {
                    try body()
                    preconditionFailure("Expected overflow after the first write")
                } catch let error as NativeMachineEvaluationError {
                    precondition(error == .integerOverflow(.addition, operands: [Int.max, 1]))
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

    /// The action ordinals that have a step body.
    var stepOrdinals: [Int] {
        functions.keys.compactMap { $0.hasPrefix("_step") ? Int($0.dropFirst("_step".count)) : nil }.sorted()
    }

    /// The names of the functions declared inside `function`, at any depth.
    static func nestedFunctions(in function: FunctionDeclSyntax) -> [String] {
        final class Collector: SyntaxVisitor {
            var names: [String] = []
            override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
                names.append(node.name.text)
                return .visitChildren
            }
        }
        let collector = Collector(viewMode: .sourceAccurate)
        if let body = function.body { collector.walk(body) }
        return collector.names
    }

    /// Whether the body calls the given function, optionally with a particular first argument.
    static func calls(_ function: FunctionDeclSyntax, _ callee: String, on receiver: String? = "Self",
                      firstArgument: [String] = []) -> Bool {
        guard let body = function.body else { return false }
        let tokens = body.tokens(viewMode: .sourceAccurate).map(\.text)
        let prefix = (receiver.map { [$0, "."] } ?? []) + [callee, "("] + firstArgument
        return tokens.indices.contains { index in
            if receiver == nil, index > 0, tokens[index - 1] == "." { return false }
            return tokens[index...].starts(with: prefix)
        }
    }

    /// Every way a second copy of a step's update text could come back. Empty when each step body is the only one.
    func secondCopies() -> [String] {
        var problems: [String] = []
        for ordinal in stepOrdinals {
            let step = "_step\(ordinal)"
            // The emitter's earlier copies of the same step.
            for copy in ["_commit\(ordinal)", "_visitUpdates\(ordinal)"] where functions[copy] != nil {
                problems.append("\(copy) beside \(step)")
            }
            if let body = functions[step] {
                // Planned field steps evaluate their typed operations directly. The original shared
                // step representation keeps the one evaluation in a local `evaluate` function.
                let typed = body.signature.parameterClause.parameters.first?.type
                    .tokens(viewMode: .sourceAccurate).map(\.text) == ["inout", "State"]
                let nested = Self.nestedFunctions(in: body).filter { $0 == "evaluate" }.count
                let expected = typed ? 0 : 1
                if nested != expected { problems.append("\(step) declares \(nested) evaluations, expected \(expected)") }
            }
            let prepare = "_prepareTurn\(ordinal)"
            let entry: String
            if functions[prepare] != nil {
                let callers = functions.compactMap { Self.calls($0.value, step) ? $0.key : nil }
                if callers != [prepare] { problems.append("\(step) callers: \(callers.sorted())") }
                entry = prepare
            } else {
                entry = step
            }
            if let visitor = functions["_visitSuccessors\(ordinal)"], !Self.calls(visitor, entry) {
                problems.append("_visitSuccessors\(ordinal) does not call \(entry)")
            }
            if let commit = functions["_commitSelected"], !Self.calls(commit, entry) {
                problems.append("_commitSelected does not call \(entry)")
            }
        }
        // No commit outside the step bodies, and no update text written out in any other function.
        for (name, function) in functions where !name.hasPrefix("_step") {
            if name.hasPrefix("_commit"), name != "_commitSelected" { problems.append("\(name) is a commit") }
            if Self.nestedFunctions(in: function).contains("evaluate") { problems.append("\(name) evaluates a step itself") }
        }
        return problems
    }
}

/// A step with one outcome at most has one body in the generated machine, which the checker, `send` and the run
/// call; no other function holds its update text.
struct OneStepBodyTests {
    @Test("Adding sequential actions preserves the shared execution path and nesting", arguments: [false, true], [false, true])
    func sharedBodiesAsActionsGrow(adds: Bool, preparesTurns: Bool) throws {
        var depths: [Int] = []
        for count in [1, 4, 16] {
            let names = (0..<count).map { "advance\($0)" }
            let operation = adds ? "+" : "-"
            // A String field is outside the typed Unit process slice. Both variants run the same scalar steps.
            let extraField = preparesTurns ? "" : "var marker: String = \"\""
            // Keep the single-write control separate from the benchmark with a preceding Boolean write.
            let steps = names.map { "mutating func \($0)() { value = value \(operation) 1 }" }
            let turns = names.map { "await \($0)()" }.joined(separator: "\n")
            let source = """
                @TLAModel
                struct Counter {
                    var value: Int = 0
                    \(extraField)

                    @Process("counter") mutating func run() async {
                        \(turns)
                    }

                    \(steps.joined(separator: "\n"))
                }
                """
            let model = try CompiledModel(source: source, declarationNamed: "Counter")
            let members = try model.nativeMembers()
            let declaration = try #require(members.compactMap { $0.as(StructDeclSyntax.self) }.first { $0.name.text == "Machine" })
            let machine = MachineFunctions(declaration.memberBlock.members.map(\.decl))
            let send = try #require(machine.functions["send"])
            let run = try #require(machine.functions["runToCompletion"])
            #expect(machine.secondCopies().isEmpty)
            let actions = model.program.behavior.actions.filter { !$0.isTermination }
            try #require(actions.count == count)
            let report = model.executionReport
            let commit = try #require(machine.functions["_commitSelected"])
            #expect(MachineFunctions.calls(send, "_commitSelected", on: nil, firstArgument: ["action"]))
            if preparesTurns {
                let runStep = try #require(machine.functions["_runStep"])
                #expect(MachineFunctions.calls(runStep, "send", on: nil, firstArgument: ["action"]))
                #expect(send.trimmedDescription.contains("_processFreshness = SwiftTLA._NativeProcessFreshness()"))
            }
            for action in actions {
                let ordinal = action.id.ordinal
                let step = "_step\(ordinal)"
                let body = try #require(machine.functions[step])
                let visitor = try #require(machine.functions["_visitSuccessors\(ordinal)"])
                let route = try #require(report.actions.first { $0.name == action.declaration.name })
                #expect(route.path == .straightLine(commitsInPlace: true))
                #expect(body.attributes.map(\.trimmedDescription).contains("@inline(__always)"))
                #expect(MachineFunctions.calls(body, "_nativeWriteHistoryCheckpoint", on: "SwiftTLA", firstArgument: ["context"]))
                #expect(body.trimmedDescription.contains("defer { SwiftTLA._nativeRewindWriteHistory(&context, to: _writeCheckpoint) }"))
                #expect(MachineFunctions.calls(body, "_nativeRecordReachedWriteFailure", on: "SwiftTLA"))
                let prepare = "_prepareTurn\(ordinal)"
                if preparesTurns {
                    let preparation = try #require(machine.functions[prepare])
                    #expect(route.run == .send)
                    #expect(MachineFunctions.calls(preparation, step))
                    #expect(MachineFunctions.calls(visitor, prepare))
                    #expect(MachineFunctions.calls(visitor, "successor", on: "turn"))
                    #expect(visitor.trimmedDescription.contains("return [failure]"))
                    #expect(!MachineFunctions.calls(run, prepare))
                    #expect(MachineFunctions.calls(commit, prepare))
                    #expect(MachineFunctions.calls(commit, "successor", on: "turn"))
                    #expect(MachineFunctions.calls(run, "_runStep", on: nil, firstArgument: [".", action.declaration.name]))
                    #expect(![visitor, commit, run].contains { MachineFunctions.calls($0, step) })
                } else {
                    #expect(machine.functions[prepare] == nil)
                    #expect(route.run == .inline(changesInPlace: false))
                    #expect(MachineFunctions.calls(visitor, step))
                    #expect(MachineFunctions.calls(commit, step))
                    #expect(MachineFunctions.calls(run, step))
                }
            }
            var depth = 0, maximum = 0
            for token in declaration.tokens(viewMode: .sourceAccurate) {
                if token.tokenKind == .leftBrace { depth += 1 }
                if token.tokenKind == .rightBrace { depth -= 1 }
                maximum = max(maximum, depth)
            }
            depths.append(maximum)
            let text = declaration.trimmedDescription
            let route = preparesTurns ? "prepared" : "inline"
            print("machine-growth op=\(operation) route=\(route) actions=\(count) bytes=\(text.utf8.count) lines=\(text.split(separator: "\n").count) braces=\(maximum)")
        }
        #expect(depths[2] == depths[1])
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

    @Test("each committed engine machine has one body for each step with one outcome, and no second copy")
    func engineMachines() async throws {
        let directory = packageRoot().appendingPathComponent("Sources/SwiftTLA/Engine")
        // The engine folder also holds shared declarations generated beside the machines (EngineGraphs);
        // a machine is a file whose source in SwiftTLAEngineModels is a @TLAModel.
        let models = packageRoot().appendingPathComponent("Sources/SwiftTLAEngineModels")
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.hasSuffix(".swift") }.sorted()
            .filter { try String(contentsOf: models.appendingPathComponent($0), encoding: .utf8).contains("\n@TLAModel\n") }
        #expect(files.count == 11)
        for file in files {
            let machine = try await MachineFunctions(file: String(contentsOf: directory.appendingPathComponent(file), encoding: .utf8))
            #expect(!machine.stepOrdinals.isEmpty, "\(file)")
            #expect(machine.secondCopies() == [], "\(file)")
            // Every step of the run is a body call or a send.
            let run = machine.functions["runToCompletion"]
            if let run {
                let called = machine.stepOrdinals.filter { MachineFunctions.calls(run, "_step\($0)") }
                #expect(!called.isEmpty, "\(file)")
            }
        }
    }

    @Test("every action the report gives one outcome at most has exactly one step body, and nothing else holds its update")
    func fixtureMachines() throws {
        func check<Model>(_ model: Model.Type, in file: String) throws {
            let compiled = try compiledFixture(model, in: file)
            let generated = try #require(try compiled.nativeMembers().compactMap { $0.as(StructDeclSyntax.self) }
                .first { $0.name.text == "Machine" })
            let machine = MachineFunctions(generated.memberBlock.members.map(\.decl))
            #expect(machine.secondCopies() == [], "\(model)")
            for action in compiled.program.behavior.actions {
                let name = action.declaration.name
                let route = try #require(compiled.executionReport.actions.first { $0.name == name })
                let hasBody = machine.functions["_step\(action.id.ordinal)"] != nil
                #expect(hasBody == (route.path == .inPlace || route.path == .straightLine(commitsInPlace: true)),
                    "\(model) \(action.id.ordinal)")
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

    @Test("an operand evaluated before an arm leaves the step evaluation only in that arm's pending write")
    func stagesCapturedOperandOnce() throws {
        let program = try compiledFixture(ConditionalCapturedCollection.self, in: "SequentialRunToCompletionFixtures.swift").program
        let surface = GeneratedSurface(typeName: "ConditionalCapturedCollection")
        var emitter = SwiftEmitter(model: try MacroCompilation(program: program, surface: surface))
        let machine = MachineFunctions(try emitter.machineMembers())
        let action = try #require(program.behavior.actions.first { $0.renderedName == "advance" })
        let step = "_step\(action.id.ordinal)"
        let body = try #require(machine.functions[step])
        let evaluate = try #require(body.body?.statements.compactMap { $0.item.as(FunctionDeclSyntax.self) }
            .first { $0.name.text == "evaluate" })
        let returned = try #require(evaluate.body?.statements.last?.item.as(ReturnStmtSyntax.self))
        let staged = returned.tokens(viewMode: .sourceAccurate).map(\.text)
        #expect(staged.filter { $0 == "_pending0" }.count == 1)
        #expect(!staged.contains("_element0"))
        #expect(machine.secondCopies() == [])
        let visitor = try #require(machine.functions["_visitSuccessors\(action.id.ordinal)"])
        let send = try #require(machine.functions["_commitSelected"])
        #expect(MachineFunctions.calls(visitor, step))
        #expect(MachineFunctions.calls(send, step))
    }
}
