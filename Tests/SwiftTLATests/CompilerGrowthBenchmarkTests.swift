import Foundation
import SwiftParser
import SwiftSyntaxMacroExpansion
import Testing
@testable import SwiftTLA
import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler

private enum GrowthAxis: String, Sendable {
    case actions, writes, forks, depth

    var sampleSizes: [Int] {
        switch self {
        case .actions: [1, 4, 16, 64]
        case .writes: [1, 4, 16, 64, 256]
        case .forks: Array(1...12)
        case .depth: [1, 4, 16, 64, 128]
        }
    }
}

private struct GrowthSample: Sendable {
    let axis: GrowthAxis
    let size: Int

    var label: String { "axis=\(axis.rawValue) size=\(size)" }
    private var actions: [String] { (0..<(axis == .actions ? size : 1)).map { "advance\($0)" } }
    private var flags: [String] { (0..<(axis == .forks ? size : 0)).map { "branch\($0)" } }

    var source: String {
        let add = "Assign(state.value, to: state.value + 1)"
        let body: [String]
        switch axis {
        case .actions: body = [add]
        case .writes: body = Array(repeating: add, count: size)
        case .depth:
            let expression = "state.value" + String(repeating: " + 1", count: size)
            body = ["Assign(state.value, to: \(expression))"]
        case .forks:
            body = flags.map { flag in
                """
                If(state.\(flag)) {
                    \(add)
                } else: {
                    Assign(state.value, to: state.value + 2)
                }
                """
            } + [add]
        }
        let branches = flags.map { "var \($0): Bool" }.joined(separator: "\n")
        let starts = flags.map { ", \($0): .oneOf(SetExpr<Bool>.literal(false, true))" }.joined()
        let statements = body.joined(separator: "\n")
        let steps = actions.map { "Do(Action.\($0), when: state.ready == true) {\n\(statements)\n}" }.joined(separator: "\n")
        let behavior = axis == .actions ? "Algorithm(\"growth\") {\n\(steps)\n}" : steps
        return """
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            enum GrowthMachine {
                struct State {
                    var value: Int
                    var ready: Bool
                    \(branches)
                }
                enum Action: String, CaseIterable, Sendable { case \(actions.joined(separator: ", ")) }
                static let spec: TLASpec = #spec(State.self, actions: Action.self) { (scope: SpecificationScope) in
                    let state = State.initially(in: scope,
                        value: .oneOf(SetExpr<Int>.literal(0, 1, 2, 3, 9223372036854775807)),
                        ready: .oneOf(SetExpr<Bool>.literal(false, true))\(starts))
                    \(behavior)
                }
            }
            """
    }

    var client: String {
        let actionCases = actions.map { ".\($0)" }.joined(separator: ", ")
        let branchValues = flags.map { ", \($0): branch" }.joined()
        let delta: String
        switch axis {
        case .actions: delta = "1"
        case .writes, .depth: delta = String(size)
        case .forks: delta = "branch ? \(size + 1) : \(2 * size + 1)"
        }
        let terminalCheck = axis == .actions ? #"""
        let done = machine.snapshot
        let terminating = try machine.isEnabled(.Terminating)
        let enabledAfterLast = try actions.filter { try machine.isEnabled($0) }
        precondition(terminating && enabledAfterLast.isEmpty)
        try machine.send(.Terminating)
        precondition(machine.snapshot == done)
        var ran = entry
        let completed = try ran.runToCompletion(maximumSteps: actions.count)
        precondition(completed == actions.count && ran.snapshot == done)
        """# : ""
        return #"""
            import SwiftTLA

            @main struct Client {
                static func main() throws {
                    let actions: [GrowthMachine.Action] = [\#(actionCases)]
                    for branch in \#(axis == .forks ? "[true, false]" : "[true]") {
                        try compare(actions, branch: branch)
                    }
                    try time(actions)
                }

                static func start(_ value: Int, ready: Bool, branch: Bool) throws -> GrowthMachine.Machine {
                    try GrowthMachine.Machine.makeMachine(.init(value: value, ready: ready\#(branchValues)))
                }

                static func delta(branch: Bool) -> Int { \#(delta) }

                static func compare(_ actions: [GrowthMachine.Action], branch: Bool) throws {
                    let first = actions[0]
                    let entry = try start(0, ready: true, branch: branch)
                    var machine = entry
                    for (index, action) in actions.enumerated() {
                        let before = machine
                        let enabled = try actions.filter { try before.isEnabled($0) }
                        precondition(enabled == [action])
                        var context = CheckingContext(registers: try before.initialCheckingRegisters())
                        var edges: [(GrowthMachine.Action, GrowthMachine.Machine.Snapshot)] = []
                        let found = try before.visitSuccessors(checking: &context) { label, next in
                            edges.append((label, next.snapshot))
                            return true
                        }
                        try machine.send(action)
                        precondition(found && edges.count == 1 && edges[0].0 == action && edges[0].1 == machine.snapshot)
                        precondition(machine.state.value == (index + 1) * delta(branch: branch) && machine.state.ready)
                    }
                    \#(terminalCheck)

                    var failed = try start(Int.max, ready: true, branch: branch)
                    let beforeFailure = failed.snapshot
                    let increment = \#(axis == .forks ? "branch ? 1 : 2" : "1")
                    do {
                        try failed.send(first)
                        preconditionFailure("overflow must refuse the transition")
                    } catch let error as NativeMachineEvaluationError {
                        precondition(error == .integerOverflow(.addition, operands: [Int.max, increment]))
                    }
                    precondition(failed.snapshot == beforeFailure)
                    var disabled = try start(Int.max, ready: false, branch: branch)
                    let beforeDisabled = disabled.snapshot
                    let enabled = try disabled.isEnabled(first)
                    precondition(!enabled)
                    do {
                        try disabled.send(first)
                        preconditionFailure("the disabled guard must suppress overflow")
                    } catch GeneratedMachineError.noMatchingSuccessor {}
                    precondition(disabled.snapshot == beforeDisabled)
                }

                static func time(_ actions: [GrowthMachine.Action]) throws {
                    let seed = benchmarkSeed()
                    let runs = 1024 / actions.count
                    let inputs = (0..<runs).map { run in
                        let number = seed + run
                        return (value: number % 4, branch: number.isMultiple(of: 2))
                    }
                    var machines = try inputs.map { try start($0.value, ready: true, branch: $0.branch) }
                    let started = ContinuousClock.now
                    try sendGrowthActions(actions, through: &machines)
                    let elapsed = ContinuousClock.now - started
                    let results = machines.map(\.state.value)
                    let expected = inputs.map { $0.value + actions.count * delta(branch: $0.branch) }
                    precondition(results == expected)
                    print("compiler-growth-runtime sends=\(runs * actions.count) wall=\(elapsed)"
                        + " inputSeed=\(seed) checksum=\(results.reduce(0, +))")
                }
            }
            """#
    }
}

private let growthWorkload = #"""
import SwiftTLA

@inline(never)
func sendGrowthActions(_ actions: [GrowthMachine.Action], through machines: inout [GrowthMachine.Machine]) throws {
    for index in machines.indices {
        var machine = machines[index]
        for action in actions { try machine.send(action) }
        machines[index] = machine
    }
}
"""#

private struct LoweredGrowth: Sendable {
    var actionNodes = 0
    var expressionNodes = 0
    var definitions = 0
    var conditionals = 0

    init(_ actions: [CompiledAction]) {
        var pendingActions = actions.map(\.body)
        var pendingExpressions: [CompiledExpression] = []
        while let action = pendingActions.popLast() {
            actionNodes += 1
            switch action {
            case .assign(_, let value), .guard_(let value):
                pendingExpressions.append(value)
            case .unchanged: break
            case .define(_, let value, let child):
                definitions += 1
                pendingExpressions.append(value)
                pendingActions.append(child)
            case .ifElse(let condition, let yes, let no):
                conditionals += 1
                pendingExpressions.append(condition)
                pendingActions.append(contentsOf: [yes, no])
            case .existsAction(_, let domain, let child):
                pendingExpressions.append(domain)
                pendingActions.append(child)
            case .and(let left, let right), .or(let left, let right):
                pendingActions.append(contentsOf: [left, right])
            }
        }
        while let expression = pendingExpressions.popLast() {
            expressionNodes += 1
            pendingExpressions.append(contentsOf: expression.children)
        }
    }
}

struct CompilerGrowthBenchmarkTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SWIFTTLA_COMPILER_GROWTH_AXIS"] != nil))
    func sample() async throws {
        let env = ProcessInfo.processInfo.environment
        try #require(env["SWIFTTLA_VALIDATION_SCRATCH_PATH"] != nil, "Run this benchmark through scripts/local-validation.sh")
        let axis = try #require(env["SWIFTTLA_COMPILER_GROWTH_AXIS"].flatMap(GrowthAxis.init(rawValue:)))
        let size = try #require(env["SWIFTTLA_COMPILER_GROWTH_SIZE"].flatMap(Int.init))
        try #require(axis.sampleSizes.contains(size), "Allowed sizes for \(axis.rawValue): \(axis.sampleSizes)")
        let stage = env["SWIFTTLA_COMPILER_GROWTH_STAGE"] ?? "client"
        try #require(["lowered", "expansion", "client"].contains(stage))
        let sample = GrowthSample(axis: axis, size: size)
        print("compiler-growth-start \(sample.label) stage=\(stage)")
        let source = sample.source
        let (measuredLowering, lowerWall) = await onGeneratorStack {
            let start = ContinuousClock.now
            let result = Result {
                try LoweredGrowth(CompiledModel(source: source, declarationNamed: "GrowthMachine")
                    .specification.semantics.behavior.actions)
            }
            return (result, ContinuousClock.now - start)
        }
        let lowered = try measuredLowering.get()
        print("compiler-growth-lowered \(sample.label) actionNodes=\(lowered.actionNodes)"
            + " expressionNodes=\(lowered.expressionNodes) definitions=\(lowered.definitions)"
            + " conditionals=\(lowered.conditionals) compileModelWall=\(lowerWall)")
        guard stage != "lowered" else { return }

        let (expansion, diagnostics, expansionTime) = await onGeneratorStack {
            let start = ContinuousClock.now
            let file = Parser.parse(source: source)
            let context = BasicMacroExpansionContext(
                sourceFiles: [file: .init(moduleName: "GeneratedConsumer", fullFilePath: "GrowthMachine.swift")])
            let expanded = Result { try MacroExpansionHost.expandEngineModel(file, in: context) }
            return (expanded, context.diagnostics.map(\.message), ContinuousClock.now - start)
        }
        try #require(diagnostics.isEmpty, Comment(rawValue: diagnostics.joined(separator: "\n")))
        let expanded = try expansion.get()
        print("compiler-growth-expanded \(sample.label) authoredBytes=\(source.utf8.count)"
            + " expandedBytes=\(expanded.utf8.count) expansionWall=\(expansionTime)")
        guard stage == "client" else { return }

        let benchmark = ExternalConsumerBenchmark(optimized: true, executableOutput: nil, silOutput: nil)
        let files = [
            ("GrowthMachine.swift", expanded), ("Client.swift", sample.client),
            ("Workload.swift", growthWorkload), ("Input.swift", externalBenchmarkInput)
        ]
        let result = try runExternalGeneratedConsumer(files: files, benchmark: benchmark, recordBuild: { build in
            print("compiler-growth-build \(sample.label) compileLinkWall=\(build.wallTime)"
                + " executableBytes=\(build.executableBytes) peakRSSBytes=\(build.maximumResidentBytes.map(String.init) ?? "unavailable")")
        })
        try #require(result.status == 0, Comment(rawValue: result.output))
        print(result.output, terminator: "")
    }
}
