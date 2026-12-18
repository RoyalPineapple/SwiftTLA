import SwiftTLACompilerSupport
import Foundation
@testable import SwiftTLA
import SwiftTLAMacros
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler
import SwiftParser
import SwiftSyntax
import Testing
import UpstreamParity

@Suite("Choice evaluation failures")
struct ChoiceEvaluationFailureTests {
    @Test("A superseded write keeps its captured target in the failure history")
    func checkOverwrittenBranchCapture() throws {
        let compiled = try BranchwiseConjunctionFailureFixture.compile(beforeFirstArm: [
            .set(target: .root("selected"), value: .int(4))
        ])
        let action = try #require(compiled.program.behavior.actions.first)
        guard case .or(let left, let right) = action.body else {
            Issue.record("The compiler lost the authored alternative")
            return
        }
        let leftWrites = scheduledWrites(in: left)
        let rightWrites = scheduledWrites(in: right)
        let selected = try #require(compiled.program.layout.testVariableID(named: "selected"))
        let result = try #require(compiled.program.layout.testVariableID(named: "result"))
        try #require(leftWrites.map(\.target) == [selected, selected, result])
        try #require(rightWrites.map(\.target) == [selected, result])
        let earlier = leftWrites.map(\.binder)

        // Both variants publish the same final frame. Only the first capture's target differs.
        let otherCompiled = try BranchwiseConjunctionFailureFixture.compile(beforeFirstArm: [
            .set(target: .root("result"), value: .int(4))
        ])
        #expect(otherCompiled.program.identity != compiled.program.identity)

        let first = earlier[0]
        let second = earlier[1]
        let site = earlier[2].ordinal
        let firstName = try #require(compiled.program.binderNames[first])
        let secondName = try #require(compiled.program.binderNames[second])
        let firstLocal = "_\(firstName)_\(first.ordinal)"
        let secondLocal = "_\(secondName)_\(second.ordinal)"
        var emitter = SwiftEmitter(model: compiled)
        let visitor = try #require(try emitter.machineMembers().first {
            $0.as(FunctionDeclSyntax.self)?.name.text == "_visitUpdates\(action.id.ordinal)"
        })
        let native = IdentityStepSites(viewMode: .sourceAccurate)
        native.walk(visitor)
        #expect(native.initializers[firstLocal]?.trimmedDescription == "4")
        #expect(native.initializers[secondLocal]?.trimmedDescription == "0")
        for (binding, local) in [(first, firstLocal), (second, secondLocal)] {
            let records = native.calls["_nativeRecordReachedWrite", default: []].filter {
                argument("binding", in: $0) == String(binding.ordinal)
            }
            let record = try #require(records.first)
            #expect(records.count == 1)
            #expect(argument("target", in: record) == String(selected.ordinal))
            #expect(argument("value", in: record) == "SwiftTLA._nativeFormalInt(\(local))")
        }
        let failures = native.calls["_nativeRecordReachedWriteFailure", default: []].filter {
            argument("site", in: $0) == String(site)
        }
        let failure = try #require(failures.first)
        #expect(failures.count == 1)
        #expect(argument("branch", in: failure) == "0")
        #expect(argument("target", in: failure) == String(result.ordinal))

        let module = try compiled.program.renderModule()
        let otherModule = try otherCompiled.program.renderModule()
        let relation = try #require(module.renderedModuleSource.split(separator: "\n").first { $0.hasPrefix("pick == ") })
        #expect(otherModule.renderedModuleSource.split(separator: "\n").first { $0.hasPrefix("pick == ") } == relation)
        let history = try #require(module.renderedModuleSource.split(separator: "\n").first {
            $0.hasPrefix("__SwiftTLAActionFailureHistory\(action.id.ordinal) == ")
        })
        let divisionReceipt = "branch |-> 0, site |-> \(site), target |-> \(result.ordinal), "
            + "payload |-> <<\"divisionByZero\">>, before |-> "
            + "<<[binding |-> \(first.ordinal), target |-> \(selected.ordinal), value |-> \(firstName)], "
            + "[binding |-> \(second.ordinal), target |-> \(selected.ordinal), value |-> \(secondName)]>>"
        let record = try #require(history.range(of: divisionReceipt))
        let scope = history[..<record.lowerBound]
        #expect(scope.contains("LET \(firstName) == 4 IN"))
        #expect(scope.contains("LET \(secondName) == 0 IN"))
    }

    @Test("Both reached alternatives retain one shared captured prefix")
    func checkSharedPrefixBranchCapture() throws {
        let compilation = try BranchwiseConjunctionFailureFixture.compile(beforeChoice: [
            .set(target: .root("selected"), value: .int(4))
        ])
        let program = compilation.program
        let rendered = try program.renderModule()
        let action = try #require(program.behavior.actions.first { $0.declaration.name == "pick" })
        guard case .define(.write(let prefix, _, _), let value, let continuation) = action.body,
              case .value(.integer(4)) = value.operation, case .or(let left, let right) = continuation else {
            Issue.record("The compiler lost the single shared assignment before the alternative")
            return
        }
        let selected = try #require(program.layout.variables.first { $0.declaration.name == "selected" }).id
        let result = try #require(program.layout.variables.first { $0.declaration.name == "result" }).id

        let arms = [left, right].map { [(binder: prefix, target: selected)] + scheduledWrites(in: $0) }
        try #require(arms.map { $0.map(\.target) } == [[selected, selected, result], [selected, selected, result]])
        #expect(arms.allSatisfy { $0.filter { $0.binder == prefix }.count == 1 })

        var emitter = SwiftEmitter(model: compilation)
        let visitor = try #require(try emitter.machineMembers().first {
            $0.as(FunctionDeclSyntax.self)?.name.text == "_visitUpdates\(action.id.ordinal)"
        })
        let name = try #require(program.binderNames[prefix])
        let local = "_\(name)_\(prefix.ordinal)"
        let native = IdentityStepSites(viewMode: .sourceAccurate)
        native.walk(visitor)
        #expect(native.initializers[local]?.trimmedDescription == "4")
        let sharedWrites = native.calls["_nativeRecordReachedWrite", default: []].filter {
            argument("binding", in: $0) == String(prefix.ordinal)
        }
        let sharedWrite = try #require(sharedWrites.first)
        #expect(sharedWrites.count == 1)
        #expect(argument("target", in: sharedWrite) == String(selected.ordinal))
        #expect(argument("value", in: sharedWrite) == "SwiftTLA._nativeFormalInt(\(local))")

        let history = try #require(rendered.renderedModuleSource.split(separator: "\n").first {
            $0.hasPrefix("__SwiftTLAActionFailureHistory\(action.id.ordinal) == ")
        })
        let prefixDefinition = try #require(history.range(of: "LET \(name) == 4 IN"))
        let events = String(history[prefixDefinition.upperBound...]).components(separatedBy: "[source |-> ").dropFirst()
        let sites = [(arm: 0, offset: 2), (arm: 1, offset: 1), (arm: 1, offset: 2)]
        var matched = 0
        for (arm, offset) in sites {
            let bindings = arms[arm]
            let site = bindings[offset]
            let route = "branch |-> \(arm), site |-> \(site.binder.ordinal), target |-> \(site.target.ordinal),"
            let actual = events.filter { $0.contains(route) }
            try #require(!actual.isEmpty)
            let before = try bindings.prefix(offset).map { binding in
                let lexical = try #require(program.binderNames[binding.binder])
                return "[binding |-> \(binding.binder.ordinal), target |-> \(binding.target.ordinal), value |-> \(lexical)]"
            }.joined(separator: ", ")
            #expect(actual.allSatisfy { $0.contains("before |-> <<\(before)>>") })
            matched += actual.count
        }
        #expect(matched == events.count)

        let site = arms[1][1].binder.ordinal
        let failedWrite = try #require(native.calls["_nativeRecordReachedWriteFailure", default: []].first {
            argument("site", in: $0) == String(site)
        })
        #expect(argument("branch", in: failedWrite) == "1")
        #expect(argument("target", in: failedWrite) == String(selected.ordinal))
        let generated = try BranchwiseConjunctionFailureFixture.generatedSource(compilation)
        let run = try runExternalGeneratedConsumer(generated + #"""

        @main struct ObserveBranchwisePrefix {
            static func main() throws {
                let initial = try BranchwiseConjunctionFailureOrderModel.Machine.initialMachines()
                for modulus in [0, 2] {
                    guard let machine = initial.first(where: { $0.state.divisor == 0 && $0.state.modulus == modulus })
                    else { fatalError("Missing authored initial state") }
                    let outcome = try MachineValidator.run(initialMachines: [machine], maximumStates: 1,
                        checking: .init(properties: [], checkDeadlock: false), stopOnViolation: false) { _ in }
                    guard let history = outcome.orderedActionFailureHistory, outcome.edges == 0,
                          outcome.completion == .evaluationFailure(.divisionByZero)
                    else { fatalError("The actual generated machine did not report the reached failures") }
                    for event in history {
                        let failure = event.failure
                        guard failure.reason == .divisionByZero, case .arm(let branch) = failure.location
                        else { fatalError("Unexpected failure reason or location") }
                        let captures = failure.before.map { "\($0.binding):\($0.target):\($0.value)" }.joined(separator: ",")
                        print("modulus=\(modulus) source=\(event.source) action=\(failure.action) branch=\(branch) "
                            + "site=\(failure.site) target=\(failure.target) before=\(captures)")
                    }
                }
            }
        }
        """#, packageInternal: true)
        try #require(run.status == 0, Comment(rawValue: run.output))
        #expect(run.output.split(separator: "\n").map(String.init) == [
            "modulus=0 source=0 action=0 branch=0 site=2 target=3 before=0:2:4,1:2:0",
            "modulus=0 source=0 action=0 branch=1 site=3 target=2 before=0:2:4",
            "modulus=2 source=0 action=0 branch=0 site=2 target=3 before=0:2:4,1:2:0",
            "modulus=2 source=0 action=0 branch=1 site=4 target=3 before=0:2:4,3:2:1",
        ])
    }

    private func scheduledWrites(in action: IRAction) -> [(binder: BinderID, target: VariableID)] {
        var tail = action
        var writes: [(BinderID, VariableID)] = []
        while case .define(.write(let binder, let target, _), _, let body) = tail {
            writes.append((binder, target))
            tail = body
        }
        return writes
    }

    private func argument(_ label: String, in call: FunctionCallExprSyntax) -> String? {
        call.arguments.first { $0.label?.text == label }?.expression.trimmedDescription
    }

    @Test("A failing candidate retains another candidate's successor in both outputs")
    func candidateChoiceFailure() throws {
        let machine = try CandidateChoiceFailureModel.Machine.makeMachine()
        var live = machine
        #expect(throws: NativeMachineEvaluationError.noSatisfyingChoice) { try live.send(.pick) }
        #expect(live.snapshot == machine.snapshot)
        var states: [Int: Int] = [:]
        var edges: [(Int, Int)] = []
        var failures: [(Int, NativeMachineEvaluationError)] = []
        let outcome = try MachineValidator.run(initialMachines: [machine], maximumStates: 2,
            checking: .init(properties: [], checkDeadlock: false), stopOnViolation: false) { event in
            switch event {
            case .state(let id, let snapshot, _, _, _): states[id] = snapshot.state.result
            case .edge(let source, let action, let target):
                #expect(action == .pick)
                edges.append((source, target))
            case .evaluationFailure(let source, let action, let reason):
                #expect(action == .pick)
                failures.append((source, reason))
            default: break
            }
        }
        #expect(states == [0: 0, 1: 1])
        #expect(edges.count == 2 && edges[0] == (0, 1) && edges[1] == (1, 1))
        #expect(failures.count == 2 && failures[0].0 == 0 && failures[1].0 == 1)
        #expect(failures.allSatisfy { $0.1 == .noSatisfyingChoice })
        #expect(outcome.completion == .evaluationFailure(.noSatisfyingChoice))
        let history = try #require(outcome.orderedActionFailureHistory)
        #expect(history.map(\.source) == [0, 1])
        for event in history {
            let failure = event.failure
            #expect(failure.action == 0 && failure.location == .arm(0))
            #expect(failure.site == 1 && failure.target == 0)
            #expect(failure.before.isEmpty)
            #expect(failure.reason == .noSatisfyingChoice)
        }

        let rendered = try compiledFixture(CandidateChoiceFailureModel.self, in: "ChoiceEvaluationFailureFixtures.swift").render()
        #expect(rendered.tlaBundle.root.tla.contains("\n__SwiftTLAChoiceFailure0 == "))

        let fixture = testSourceFile("ChoiceEvaluationFailureFixtures.swift")
        let source = Parser.parse(source: try String(contentsOf: fixture, encoding: .utf8))
        let declaration = try #require(source.statements.compactMap {
            $0.item.as(EnumDeclSyntax.self)
        }.first { $0.name.text == "CandidateChoiceFailureModel" })
        let compiled = try ModelSourceCompiler.parseAndVerify(declaration)
        var emitter = SwiftEmitter(model: compiled)
        let update = try #require(try emitter.machineMembers().first {
            $0.as(FunctionDeclSyntax.self)?.name.text == "_visitUpdates0"
        })
        let actualTokens = update.tokens(viewMode: .sourceAccurate).map(\.text)
        let binder = #/^___binder(_[0-9]+)+_[esm]0_2$/#
        let candidates = Set(actualTokens.filter { $0.wholeMatch(of: binder) != nil })
        try #require(candidates.count == 1)
    }

    @Test("Pinned TLC retains a scheduled CHOOSE failure and the successful sibling candidate",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredCandidateChoiceFailureHistory() throws {
        let rendered = try compiledFixture(CandidateChoiceFailureModel.self, in: "ChoiceEvaluationFailureFixtures.swift").render()
        let bundle = rendered.tlaBundle
        let root = bundle.root.tla
        let pick = try #require(rendered.actions.first { $0.sourceName == "pick" }).emittedBaseName
        let name = "CandidateChoiceFailureHistoryProbe"
        let probe = #"""
            ---- MODULE \#(name) ----
            EXTENDS \#(bundle.root.name), TLC
            ExpectedChoiceHistory ==
                /\ __SwiftTLAChoiceFailure0
                /\ __SwiftTLAActionFailureHistory0 =
                    <<[source |-> <<result>>, action |-> 0, branch |-> 0,
                       site |-> 1, target |-> 0, payload |-> <<"noSatisfyingChoice">>, before |-> <<>>]>>
            ExpectedSibling ==
                /\ ENABLED (\#(pick) /\ result' = 1)
                /\ ~ENABLED (\#(pick) /\ result' # 1)
            ExpectedTotal == TLCGet("stats").distinct = 2
            ====
            """#
        let config = """
            INIT Init
            NEXT \(pick)
            CHECK_DEADLOCK FALSE
            INVARIANTS ExpectedChoiceHistory ExpectedSibling
            POSTCONDITION ExpectedTotal
            """
        let runner = ExecutableFieldIdentityTests()
        let baseline = try runner.runProbe(bundle: bundle, root: root, name: name, probe: probe, cfg: config,
            id: "candidate-choice-failure-history")
        try #require(baseline.outcome == .completed, "\(baseline.output)")

        let definitions = root.split(separator: "\n").filter { $0.hasPrefix("__SwiftTLAActionFailureHistory0 == ") }
        try #require(definitions.count == 1)
        let history = try #require(definitions.first)
        let tags = history.matches(of: #/payload \|-> <<"(noSatisfyingChoice)">>/#)
        try #require(tags.count == 1)
        let tag = try #require(tags.first).1
        var mutant = root
        mutant.replaceSubrange(tag.startIndex..<tag.endIndex, with: "divisionByZero")
        let rejected = try runner.runProbe(bundle: bundle, root: mutant, name: name, probe: probe, cfg: config,
            id: "candidate-choice-failure-history-wrong-tag")
        try #require(rejected.outcome == .safetyViolation, "\(rejected.output)")
        #expect(rejected.output.contains("Invariant ExpectedChoiceHistory is violated"), "\(rejected.output)")
    }

    @Test("A Let binding preserves a choice failure in its body")
    func boundBodyChoiceFailure() throws {
        let machines = try BoundBodyChoiceFailureModel.Machine.initialMachines()
        #expect(Set(machines.map(\.state.source)) == [0, 1])
        let failing = try #require(machines.first { $0.state.source == 0 })
        let succeeding = try #require(machines.first { $0.state.source == 1 })
        #expect(throws: NativeMachineEvaluationError.noSatisfyingChoice) {
            try failing.successors(for: .pick)
        }
        let successors = try succeeding.successors(for: .pick)
        let successor = try #require(successors.first)
        #expect(successors.count == 1)
        #expect(successor.state.source == 1 && successor.state.result == 1)

        let rendered = try compiledFixture(BoundBodyChoiceFailureModel.self, in: "ChoiceEvaluationFailureFixtures.swift").render()
        #expect(rendered.intrinsicInvariantNames == Set(["TypeOK", "__SwiftTLAEvaluationOK"]))
        let failure = try #require(rendered.tlaBundle.root.tla.split(separator: "\n").first {
            $0.hasPrefix("__SwiftTLAChoiceFailure0 ==")
        })
        #expect(failure.contains("LET"))

        let sourceFile = testSourceFile("ChoiceEvaluationFailureFixtures.swift")
        let syntax = Parser.parse(source: try String(contentsOf: sourceFile, encoding: .utf8))
        let declaration = try #require(syntax.statements.compactMap {
            $0.item.as(EnumDeclSyntax.self)
        }.first { $0.name.text == "BoundBodyChoiceFailureModel" })
        let compiled = try ModelSourceCompiler.parseAndVerify(declaration)
        let action = try #require(compiled.program.behavior.actions.first)
        guard compiled.program.behavior.actions.count == 1,
              case .define(.local(let bound), let boundValue, let body) = action.body,
              case .stateVariable(let sourceID) = boundValue.operation,
              sourceID == compiled.program.layout.variables.first?.id,
              case .define(_, let selected, _) = body,
              case .choose = selected.operation,
              selected.children.count == 2,
              case .equal = selected.children[1].operation,
              selected.children[1].children.count == 2,
              case .boundValue(let captured) = selected.children[1].children[1].operation,
              captured == bound else {
            Issue.record("The source Let no longer lowers to the proved bound-body choice rule")
            return
        }
        var emitter = SwiftEmitter(model: compiled)
        _ = try #require(try emitter.machineMembers().first {
            $0.as(FunctionDeclSyntax.self)?.name.text == "_step0"
        })
    }

    @Test("A successful alternative reaches its failing continuation before a later alternative fails")
    func conjunctiveAlternativesKeepBranchwiseFailureOrder() throws {
        let compilation = try BranchwiseConjunctionFailureFixture.compile()
        let generated = try BranchwiseConjunctionFailureFixture.generatedSource(compilation)
        let run = try runExternalGeneratedConsumer(generated + #"""

        @main struct ObserveBranchwiseConjunction {
            static func requireValue<Value>(_ value: Value?) -> Value {
                guard let value else { fatalError("Missing observed machine value") }
                return value
            }

            static func main() throws {
                let machines = try BranchwiseConjunctionFailureOrderModel.Machine.initialMachines()
                precondition(machines.count == 8)
                for divisor in 0...1 {
                    for modulus in [-1, 0, 1, 2] {
                        let machine = requireValue(machines.first {
                            $0.state.divisor == divisor && $0.state.modulus == modulus
                        })
                        precondition(machine.state.selected == -1 && machine.state.result == 0)
                        var states: [Int: BranchwiseConjunctionFailureOrderModel.State] = [:]
                        var initialIDs: [Int] = []
                        var edges: [(Int, Int)] = []
                        var recordedFailures: [(Int, NativeMachineEvaluationError)] = []
                        let outcome = try MachineValidator.run(initialMachines: [machine], maximumStates: 3,
                            checking: .init(properties: [], checkDeadlock: false), stopOnViolation: false) { event in
                            switch event {
                            case .state(let id, let snapshot, let initial, _, _):
                                states[id] = snapshot.state
                                if initial { initialIDs.append(id) }
                            case .edge(let source, let action, let target):
                                precondition(action == .pick)
                                edges.append((source, target))
                            case .evaluationFailure(let source, let action, let reason):
                                precondition(action == .pick)
                                recordedFailures.append((source, reason))
                            default: break
                            }
                        }
                        precondition(outcome.initialStates == 1)
                        precondition(initialIDs.count == 1)
                        let initialID = requireValue(initialIDs.first)
                        let targets = edges.filter { $0.0 == initialID }.map(\.1)
                        let failures = recordedFailures.filter { $0.0 == initialID }.map(\.1)
                        let successors = targets.map { requireValue(states[$0]) }
                        precondition(successors.allSatisfy {
                            $0.divisor == divisor && $0.modulus == modulus && $0.result == 1
                        })
                        let expectedSelections: Set<Int> = divisor == 0 ? []
                            : modulus > 0 ? [0, 1 % modulus] : [0]
                        precondition(targets.count == expectedSelections.count)
                        precondition(Set(successors.map(\.selected)) == expectedSelections)
                        let expectedFailure: NativeMachineEvaluationError? = divisor == 0 || modulus == 0
                            ? .divisionByZero : modulus < 0 ? .negativeModuloDivisor(modulus) : nil
                        var expectedFailures: [NativeMachineEvaluationError] = []
                        if divisor == 0 { expectedFailures.append(.divisionByZero) }
                        if modulus < 0 { expectedFailures.append(.negativeModuloDivisor(modulus)) }
                        else if modulus == 0 || divisor == 0 { expectedFailures.append(.divisionByZero) }
                        precondition(failures == expectedFailures)
                        let completeHistory = requireValue(outcome.orderedActionFailureHistory)
                        let recordedHistory = completeHistory.filter { $0.source == initialID }.map(\.failure)
                        precondition(recordedHistory.map(\.reason) == failures)
                        if divisor == 0 && modulus <= 0 {
                            precondition(recordedHistory.map(\.action) == [0, 0])
                            precondition(recordedHistory.map(\.location) == [.arm(0), .arm(1)])
                            precondition(recordedHistory.map(\.site) == [1, 2])
                            precondition(recordedHistory.map(\.target) == [3, 2])
                            precondition(recordedHistory.map { $0.before.map(\.binding) } == [[0], []])
                            precondition(recordedHistory.map { $0.before.map(\.target) } == [[2], []])
                            precondition(recordedHistory.map { $0.before.map(\.value) } == [[.int(0)], []])
                        }
                        if let expectedFailure {
                            precondition(outcome.completion == .evaluationFailure(expectedFailure))
                        } else {
                            precondition(outcome.completion == .exhausted)
                            precondition(completeHistory.isEmpty)
                        }
                    }
                }
            }
        }
        """#, packageInternal: true)
        try #require(run.status == 0, Comment(rawValue: run.output))
        let program = compilation.program
        let rendered = try program.render(validation: nil)
        let configured = try program.render(validation: "Selected")
        guard case .compiled(let identity, _, _) = configured.tlaBundle.provenance else {
            Issue.record("The selected render did not retain the native compiler's identity")
            return
        }
        #expect(identity == program.identity)
        #expect(configured.tlaBundle.root.tla == rendered.tlaBundle.root.tla)
        #expect(configured.checkNames.subtracting(configured.intrinsicInvariantNames) == ["SelectionFloor", "ResultNonnegative"])
        #expect(!configured.checksDeadlock)
    }

}
