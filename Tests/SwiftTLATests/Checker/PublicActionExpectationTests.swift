import CompilerFixtures
import Foundation
#if canImport(os)
import os
#else
import Synchronization
#endif
import Testing
import SwiftTLA
import SwiftTLACompiler
import SwiftTLAMacros
import UpstreamParity

struct PublicActionExpectationTests {
    @Test("a returned builder keeps the registered identity of its selected interaction")
    func returnedBuilderOwnsTheSelectedReference() throws {
        final class CapturedCheck: PublicActionDeclaration, SpecComponent {
            #if canImport(os)
            let storage: OSAllocatedUnfairLock<PropertyReference>
            #else
            let storage: Mutex<PropertyReference>
            #endif
            var reference: PropertyReference { storage.withLock { $0 } }

            init(_ reference: PropertyReference) {
                #if canImport(os)
                storage = OSAllocatedUnfairLock(initialState: reference)
                #else
                storage = Mutex(reference)
                #endif
            }
        }
        let original = PublicActionExpectation<Int, Int>("first", sending: 1, from: 0, toProduce: 1)
        let replacement = PublicActionExpectation<Int, Int>("second", sending: 2, from: 0, toProduce: 2)
        let captured = CapturedCheck(original.reference)
        let spec = #spec("CapturedCheck") {
            let count = Var<Int>("count")
            Variable(count, 0)
            SwiftTLA.Action("stay") { count.becomes(0) }
            captured
            Validation("Selected") {}.checking(only: [captured])
        }
        try #require((try? spec.compile())?.semantics.behavior.validationScenarios.map(\.publicActionNames) == [["first"]])
        captured.storage.withLock { $0 = replacement.reference }
        let after = try spec.compile()
        #expect(after.semantics.behavior.validationScenarios.map(\.publicActionNames) == [["first"]])
    }

    @Test("public send and pinned TLC agree on rollover, rejection and hidden-state ambiguity",
          .enabled(if: pinnedTLCIsInstalled))
    func publicDispatchParity() throws {
        let root = packageRoot()
        let toolsRoot = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["FINITE_GRAPH_TOOL_ROOT"]))
        let lock = try JSONDecoder().decode(PinnedTLCToolchain.self, from: Data(contentsOf:
            root.appendingPathComponent("Verification/FiniteGraph/toolchain.json")))
        #if arch(arm64)
        let architecture = "arm64"
        #else
        let architecture = "x86_64"
        #endif
        let pin = try referencePin(from: lock, javaArchive: #require(lock.java.archives[architecture]), toolRoot: toolsRoot)
        let tools = try ResolvedTLCToolchain(toolRoot: toolsRoot, projectRoot: root, pin: pin)
        let work = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: work) }

        let clock = try String(contentsOf: root.appendingPathComponent(
            "Tests/Fixtures/GeneratedMachineDocumentation/Sources/GeneratedMachineDocumentation/READMEClockModel.swift"), encoding: .utf8)
        let camera = try cameraSource(in: root)
        let branch = """
        import SwiftTLA
        import SwiftTLAMacros
        @TLAModel struct Branch {
            var value = 0

            @Process("branch") static func run() async throws {
                while true {
                    while try await choose() {}
                    try await other()
                }
            }

            mutating func choose() throws -> Bool {
                let repeatChoice = try oneOf(Set([false, true]))
                if repeatChoice {
                    try require(value == 0)
                    return true
                } else {
                    try require(value == 1)
                    return false
                }
            }

            mutating func other() {}
        }

        enum BranchChecks {
            static let selfLoop = Branch.Machine.ValidationScenario.run("selfLoop", checking: [],
                expectations: [.init("stays", sending: .choose, from: .init(value: 0), toProduce: .init(value: 0))])

            static func checkRoutes(ambiguous: Bool) throws {
                var machine = try Branch.Machine.makeMachine()
                let before = machine.snapshot
                let successors = try machine.successors(for: .choose)
                precondition(successors.allSatisfy { $0.state == machine.state })
                if ambiguous {
                    precondition(Set(successors.map(\\.snapshot)).count == 2)
                    do {
                        try machine.send(.choose)
                        preconditionFailure("distinct process positions must make public send ambiguous")
                    } catch GeneratedMachineError.ambiguousAction {}
                } else {
                    precondition(successors.map(\\.snapshot) == [before])
                    try machine.send(.choose)
                }
                precondition(machine.snapshot == before)
            }
        }
        """
        let cases = [
            (clock, "ClockModel", "ClockChecks.clockCorrectness", "toProduce: .init(hour: 0", "toProduce: .init(hour: 23"),
            (camera, "CameraWorkflow", "CameraChecks.cameraStart", "toFailWith: .noMatchingSuccessor", "toProduce: .init(phase: .recording, previewedItem: 0, currentAttempt: 0, lastSavedAttempt: 0, lastFailedAttempt: 0)"),
            (branch, "Branch", "BranchChecks.selfLoop", "require(value == 1)", "require(value == 0)")
        ]
        for (source, model, selection, original, wrong) in cases {
            try #require(source.components(separatedBy: original).count == 2)
            for correct in [true, false] {
                let code = correct ? source : source.replacingOccurrences(of: original, with: wrong)
                let output = work.appendingPathComponent("\(model)-\(correct)")
                try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
                let routeCheck = model == "Branch" ? "try BranchChecks.checkRoutes(ambiguous: \(!correct))" : ""
                let client = try runExternalGeneratedConsumer(code + "\n" + #"""
                import SwiftTLACompiler
                import Foundation
                @main struct Client {
                    static func main() throws {
                        \#(routeCheck)
                        let scenario = \#(selection)
                        let native = try scenario.checkPublicActions()
                        let checks = try CompiledModel(contentsOf: URL(fileURLWithPath: #filePath), declarationNamed: "\#(model)").render(validation: scenario).publicActionChecks
                        precondition(checks.count == 1 && native.map(\.name) == checks.map(\.name))
                        let check = checks[0]
                        let directory = URL(fileURLWithPath: \#(String(reflecting: output.path)))
                        for file in check.bundle.files {
                            try Data(file.tla.utf8).write(to: directory.appendingPathComponent(file.name + ".tla"))
                        }
                        try Data(check.bundle.cfg.utf8).write(to: directory.appendingPathComponent("model.cfg"))
                        print([native[0].verdict.rawValue, check.bundle.root.name, check.invariant, check.postcondition].joined(separator: "\n"))
                    }
                }
                """#, usingCompiler: true)
                try #require(client.status == 0, "\(client.output)")
                let lines = client.output.split(whereSeparator: \.isNewline).map(String.init)
                try #require(lines.count == 4, "\(client.output)")
                #expect(lines[0] == (correct ? "passed" : "failed"))
                let files = try FileManager.default.contentsOfDirectory(at: output, includingPropertiesForKeys: nil)
                let imports = files.filter { $0.pathExtension == "tla" && $0.deletingPathExtension().lastPathComponent != lines[1] }
                let bundle = try TLCProcessRequest.declaredBundle(root: output.appendingPathComponent(lines[1] + ".tla"),
                    configuration: output.appendingPathComponent("model.cfg"), imports: imports,
                    dependencies: imports.map { .init(importingModule: lines[1], importedModule: $0.deletingPathExtension().lastPathComponent, structuralPath: []) })
                let retained = output.appendingPathComponent("observed")
                do {
                    let verdict = try GeneratedTLCOracle.publicActionVerdict(bundle: bundle, invariant: lines[2],
                        postcondition: lines[3], id: "public-dispatch", maximumStates: 100, timeout: 60,
                        tools: tools, pin: pin, work: work, retained: retained)
                    #expect(verdict == (correct ? .satisfied : .violated))
                    print("\(model) expected=\(correct) Swift=\(lines[0]) TLC=\(verdict)")
                } catch {
                    let stdout = try? String(contentsOf: retained.appendingPathComponent("logs/tlc.stdout.log"), encoding: .utf8)
                    Issue.record("\(model) expected=\(correct): \(error) \(stdout ?? "")")
                }
            }
        }
    }

    @Test("Public send and configured TLC agree on a wide integer successor",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredWideIntegerPublicSend() throws {
        let root = packageRoot()
        let toolsRoot = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["FINITE_GRAPH_TOOL_ROOT"]))
        let lock = try JSONDecoder().decode(PinnedTLCToolchain.self, from: Data(contentsOf:
            root.appendingPathComponent("Verification/FiniteGraph/toolchain.json")))
        #if arch(arm64)
        let architecture = "arm64"
        #else
        let architecture = "x86_64"
        #endif
        let pin = try referencePin(from: lock, javaArchive: #require(lock.java.archives[architecture]), toolRoot: toolsRoot)
        let tools = try ResolvedTLCToolchain(toolRoot: toolsRoot, projectRoot: root, pin: pin)
        let work = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: work) }

        let scenario = try #require(ConfiguredWideIntegerSuccessModel.Machine.validationScenarios().first { $0.name == "wideSend" })
        #expect(try scenario.checkPublicActions().map(\.verdict) == [.passed])
        let rendered = try compiledFixture(ConfiguredWideIntegerSuccessModel.self, in: "ConfiguredWideIntegerOutcomeFixtures.swift").render(validation: scenario)
        try #require(rendered.tlaBundle.usesConfiguredInt64)
        let check = try #require(rendered.publicActionChecks.first)
        for file in check.bundle.files {
            Attachment.record(Array(file.tla.utf8), named: "\(file.name).tla")
        }
        Attachment.record(Array(check.bundle.cfg.utf8), named: "\(check.bundle.root.name).cfg")
        let verdict = try GeneratedTLCOracle.publicActionVerdict(bundle: check.bundle, invariant: check.invariant,
            postcondition: check.postcondition, id: "wide-public-dispatch", maximumStates: 10, timeout: 60,
            tools: tools, pin: pin, work: work, retained: work.appendingPathComponent("observed"))
        #expect(verdict == .satisfied)
        #expect(check.bundle.usesConfiguredInt64)
    }

    @Test("an enabled wrong tick and a disabled tick each fail their interaction while the range holds")
    func clockMutations() throws {
        let url = packageRoot().appendingPathComponent("Tests/Fixtures/GeneratedMachineDocumentation/Sources/GeneratedMachineDocumentation/READMEClockModel.swift")
        var clock = try String(contentsOf: url, encoding: .utf8)
        for (before, after) in [("hour: Int = anyOf(0...23)", "hour: Int = anyOf(23...23)"),
                                ("minute: Int = anyOf(0...59)", "minute: Int = anyOf(59...59)"),
                                ("second: Int = anyOf(0...59)", "second: Int = anyOf(59...59)"),
                                ("static var initial: State { .init(hour: 0, minute: 0, second: 0) }",
                                 "static var initial: State { .init(hour: 23, minute: 59, second: 59) }"),
                                ("expectations: [midnightRollover]", "deadlock: nil, expectations: [midnightRollover]")] {
            try #require(clock.components(separatedBy: before).count == 2)
            clock = clock.replacingOccurrences(of: before, with: after)
        }
        let reset = "hour = hour == 23 ? 0 : hour + 1"
        let tick = "mutating func tick() {"
        try #require(clock.components(separatedBy: reset).count == 2)
        try #require(clock.components(separatedBy: tick).count == 2)
        let wrong = clock.replacingOccurrences(of: reset, with: "hour = hour == 23 ? 23 : hour + 1")
        let disabled = clock.replacingOccurrences(of: "ClockModel", with: "DisabledClock")
            .replacingOccurrences(of: "ClockChecks", with: "DisabledClockChecks")
            .replacingOccurrences(of: tick, with: "mutating func tick() throws {\n        try require(hour != 23 || minute != 59 || second != 59)")
            .replacingOccurrences(of: "mutating func clock() async {\n        while true { await tick() }",
                with: "mutating func clock() async throws {\n        while true { try await tick() }")
        let client = try runExternalGeneratedConsumer([wrong, disabled, #"""
        @main struct Client {
            static func verify<S: ModelValidationScenario>(_ scenario: S, observed: String) throws {
                let report = try scenario.checkReport(maximumStates: 4000)
                guard case .exhausted = report.outcome,
                      report.selectionSummary == .failed,
                      report.publicActions.map(\.verdict) == [.failed],
                      report.description.contains("validTime  HELD"),
                      report.description.contains("Selected requirements · FAILED"),
                      report.publicActions[0].detail.contains(observed)
                else { fatalError(report.description) }
            }
            static func main() throws {
                let wrong = ClockChecks.clockCorrectness
                let disabled = DisabledClockChecks.clockCorrectness
                try verify(wrong, observed: "hour: 23, minute: 0, second: 0")
                try verify(disabled, observed: "noMatchingSuccessor")
                let limited = try wrong.checkReport(maximumStates: 1)
                guard case .incomplete = limited.outcome,
                      limited.selectionSummary == .failed,
                      limited.description.contains("validTime  UNDETERMINED"),
                      limited.description.contains("Selected requirements · FAILED")
                else { fatalError(limited.description) }
            }
        }
        """#].joined(separator: "\n"))
        try #require(client.status == 0, "\(client.output)")
    }

    @Test("rejection cannot pass after only the hidden control location changes")
    func rejectedControlTransfer() throws {
        typealias Model = ScenarioFairnessSelectionModel
        let start = try #require(Model.Machine.initialMachines().first)
        let advanced = try #require(start.successors().first).machine
        #expect(start.state == advanced.state)
        try #require(start.snapshot != advanced.snapshot)
        let laterAction = try #require(advanced.successors().first).action
        let expectation = PublicActionExpectation("outOfOrder", sending: laterAction,
                                                  from: start.state, toFailWith: .noMatchingSuccessor)
        let observed = expectation._check(make: { try Model.Machine.makeMachine($0) }, send: { machine, action in
            do { try machine.send(action) } catch {
                machine = advanced
                throw error
            }
        }, state: { $0.state })
        #expect(observed.verdict == .failed)
        #expect(observed.detail.contains("noMatchingSuccessor (snapshot changed)"))
    }

    private func pinnedTools() throws -> (ResolvedTLCToolchain, TLCReferencePin)? {
        guard let tools = ProcessInfo.processInfo.environment["FINITE_GRAPH_TOOL_ROOT"] else { return nil }
        let toolRoot = URL(fileURLWithPath: tools)
        let root = packageRoot()
        let lock = try JSONDecoder().decode(PinnedTLCToolchain.self, from: Data(contentsOf:
            root.appendingPathComponent("Verification/FiniteGraph/toolchain.json")))
        #if arch(arm64)
        let architecture = "arm64"
        #else
        let architecture = "x86_64"
        #endif
        let pin = try referencePin(from: lock, javaArchive: #require(lock.java.archives[architecture]), toolRoot: toolRoot)
        return (try ResolvedTLCToolchain(toolRoot: toolRoot, projectRoot: root, pin: pin), pin)
    }

    @Test("An overflow selected after compilation uses the failure from the generated action")
    func overflowSelectedAfterCompilation() throws {
        typealias Model = NestedAdditionOverflowModel
        let machine = try Model.Machine.makeMachine()
        let expected = PublicActionExpectation<Model.State, Model.Action>("later", sending: .advance,
            from: machine.state, toFailWith: .integerOverflow(.addition, operands: [.max, 1]))
        let native = expected._check(make: { try Model.Machine.makeMachine($0) },
            send: { try $0.send($1) }, state: { $0.state })
        #expect(native.verdict == .passed)
        let contract = try expected._formalContract(state: { state in
            let start = try Model.Machine.makeMachine(state)
            return try start.formalProjection(of: start.snapshot)
        }, call: machine.formalCall(for:))
        let rendered = try compiledFixture(Model.self, in: "OrderedStepFixtures.swift").render().selectingChecks(ModelChecks<String>(properties: []),
            formalPropertyNames: [:], publicActions: [contract])
        let check = try #require(rendered.publicActionChecks.first)
        for file in check.bundle.files {
            Attachment.record(Array(file.tla.utf8), named: file.name + ".tla")
        }
        Attachment.record(Array(check.bundle.cfg.utf8), named: check.bundle.root.name + ".cfg")
        if let (tools, pin) = try pinnedTools() {
            let work = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: work) }
            let verdict = try GeneratedTLCOracle.publicActionVerdict(bundle: check.bundle, invariant: check.invariant,
                postcondition: check.postcondition, id: "later-overflow", maximumStates: 10, timeout: 60,
                tools: tools, pin: pin, work: work, retained: work.appendingPathComponent("observed"))
            #expect(verdict == .satisfied)
        }
    }

    @Test("The exported fold reports the first mapping overflow and keeps the empty base")
    func orderedFoldOutcome() throws {
        typealias Model = StandardFoldLibraryModel
        typealias Expectation = PublicActionExpectation<Model.State, Model.Action>
        let machine = try Model.Machine.makeMachine()
        var empty = machine.state
        empty.total = 5
        var folded = machine.state
        folded.total = -35
        let expectations: [Expectation] = [
            .init("first-mapping", sending: .overflow, from: machine.state,
                toFailWith: .integerOverflow(.addition, operands: [.max, 3])),
            .init("later-mapping", sending: .overflow, from: machine.state,
                toFailWith: .integerOverflow(.addition, operands: [.max, 2])),
            .init("empty", sending: .empty, from: machine.state, toProduce: empty),
            .init("folded", sending: .fold, from: machine.state, toProduce: folded)
        ]
        let native = expectations.map {
            $0._check(make: { try Model.Machine.makeMachine($0) },
                send: { try $0.send($1) }, state: { $0.state }).verdict
        }
        #expect(native == [.passed, .failed, .passed, .passed])
        let elements = try #require(TLAStateProjection.Token(validating: "elements"))
        let total = try #require(TLAStateProjection.Token(validating: "total"))
        // The successful targets are reached states. Their totals differ from the initial total of zero.
        func projection(of state: Model.State) throws -> TLAStateProjection {
            try TLAStateProjection(validating: [
                .init(token: elements, value: state.elements.tlaValue),
                .init(token: total, value: .int(state.total))
            ])
        }
        #expect(try projection(of: machine.state) == machine.formalProjection(of: machine.snapshot))
        let contracts = try expectations.map { expectation in
            try expectation._formalContract(state: projection(of:), call: machine.formalCall(for:))
        }
        let model = try compiledFixture(Model.self, in: "StandardFoldLibraryFixtures.swift")
        let rendered = try model.render().selectingChecks(ModelChecks<String>(properties: []),
            formalPropertyNames: [:], publicActions: contracts)
        #expect(rendered.publicActionChecks.map(\.name) == expectations.map(\.reference.name))
        let overflow = try machine.formalCall(for: .overflow).name
        let actual = try #require(rendered.tlaBundle.root.tla.split(separator: "\n").first { $0.hasPrefix("\(overflow) == ") })
        #expect(actual.contains("__SwiftTLACheckedCall"))
        #expect(actual.contains(".site = 0 THEN"))
        #expect(actual.contains("total' = "))
        #expect(actual.contains(".value IN "))
        #expect(actual.hasSuffix(" ELSE FALSE)"))
        for check in rendered.publicActionChecks {
            for file in check.bundle.files {
                Attachment.record(Array(file.tla.utf8), named: "\(check.name)-\(file.name).tla")
            }
            Attachment.record(Array(check.bundle.cfg.utf8), named: "\(check.name).cfg")
            if ["first-mapping", "later-mapping"].contains(check.name) {
                let operand = check.name == "first-mapping" ? 3 : 2
                let tuple = "<<\(TLAValue.int(.max)), \(operand)>>"
                #expect(check.bundle.root.tla.contains("MatchesOverflow"))
                #expect(check.bundle.root.tla.contains(tuple))
                #expect(check.bundle.root.tla.contains("~ENABLED ("))
                let base = try #require(check.bundle.imports.first { $0.name == rendered.tlaBundle.root.name })
                #expect(base.tla.contains("__SwiftTLAOverflowOperands"))
                #expect(base.tla.contains("LET RECURSIVE"))
                #expect(!rendered.tlaBundle.usesConfiguredInt64)
                // The scalar Int64 wire does not support a set-valued model with resolved calls.
                // The raw TLA expression represents Int.max mathematically, outside TLC's IntValue range.
                continue
            }
            if let (tools, pin) = try pinnedTools() {
                let work = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false)
                defer { try? FileManager.default.removeItem(at: work) }
                let verdict = try GeneratedTLCOracle.publicActionVerdict(bundle: check.bundle, invariant: check.invariant,
                    postcondition: check.postcondition, id: check.name, maximumStates: 10, timeout: 60,
                    tools: tools, pin: pin, work: work, retained: work.appendingPathComponent("observed"))
                #expect(verdict == .satisfied)
            }
        }
    }

    @Test("Expecting overflow from a total action produces a failed formal check")
    func impossibleOverflowIsACheckedOutcome() throws {
        typealias Model = GeneratedSkipFrameModel
        let machine = try Model.Machine.makeMachine()
        let impossible = PublicActionExpectation<Model.State, Model.Action>("impossible", sending: .stay,
            from: machine.state, toFailWith: .integerOverflow(.addition, operands: [.max, 1]))
        let native = impossible._check(make: { try Model.Machine.makeMachine($0) },
            send: { try $0.send($1) }, state: { $0.state })
        #expect(native.verdict == .failed)
        let contract = try impossible._formalContract(state: { state in
            let start = try Model.Machine.makeMachine(state)
            return try start.formalProjection(of: start.snapshot)
        }, call: machine.formalCall(for:))
        let rendered = try compiledFixture(Model.self, in: "GeneratedSkipFrameFixtures.swift").render().selectingChecks(ModelChecks<String>(properties: []),
            formalPropertyNames: [:], publicActions: [contract])
        let check = try #require(rendered.publicActionChecks.first)
        #expect(check.name == "impossible")
        for file in check.bundle.files {
            Attachment.record(Array(file.tla.utf8), named: file.name + ".tla")
        }
        Attachment.record(Array(check.bundle.cfg.utf8), named: check.bundle.root.name + ".cfg")
        if let (tools, pin) = try pinnedTools() {
            let work = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: work) }
            let verdict = try GeneratedTLCOracle.publicActionVerdict(bundle: check.bundle, invariant: check.invariant,
                postcondition: check.postcondition, id: "impossible-overflow", maximumStates: 10, timeout: 60,
                tools: tools, pin: pin, work: work, retained: work.appendingPathComponent("observed"))
            #expect(verdict == .violated)
        }
    }

    @Test("an overflow expectation observes the selected configuration and ordered operands")
    func configuredOverflow() throws {
        let work = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: work) }
        let client = try runExternalGeneratedConsumer(#"""
        import SwiftTLACompiler
        import Foundation
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel struct Accumulator {
            @TLADomain(IntRange(1, through: 2)) let increment: Int
            var value: Int = 9_223_372_036_854_775_807

            @Process("accumulate") static func run() async throws {
                while true { try await add() }
            }

            mutating func add() { value += increment }
        }
        @main struct Client {
            static func main() throws {
                let overflow = Accumulator.Machine.Expect("overflow", sending: .add, from: .init(value: Int.max),
                    toFailWith: .integerOverflow(.addition, operands: [Int.max, 2]))
                let reversed = Accumulator.Machine.Expect("reversed", sending: .add, from: .init(value: Int.max),
                    toFailWith: .integerOverflow(.addition, operands: [2, Int.max]))
                let oneScenario = try Accumulator.Machine.ValidationScenario.run("one",
                    configuration: .init(increment: 1), checking: [], expectations: [overflow])
                let twoScenario = try Accumulator.Machine.ValidationScenario.run("two",
                    configuration: .init(increment: 2), checking: [], expectations: [overflow, reversed])
                let root = URL(fileURLWithPath: \#(String(reflecting: work.path)))
                var projected: [[String]] = []
                for scenario in [oneScenario, twoScenario] {
                    let rendered = try CompiledModel(contentsOf: URL(fileURLWithPath: #filePath), declarationNamed: "Accumulator").render(validation: scenario)
                    let native = try scenario.checkPublicActions()
                    precondition(native.map(\.name) == rendered.publicActionChecks.map(\.name))
                    for (check, outcome) in zip(rendered.publicActionChecks, native) {
                        let directory = root.appendingPathComponent("\(scenario.name)-\(check.name)")
                        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
                        for file in check.bundle.files {
                            try Data(file.tla.utf8).write(to: directory.appendingPathComponent(file.name + ".tla"))
                        }
                        try Data(check.bundle.cfg.utf8).write(to: directory.appendingPathComponent("model.cfg"))
                        projected.append([scenario.name, check.name, outcome.verdict.rawValue, check.bundle.root.name,
                                          check.invariant, check.postcondition])
                        if scenario.name == "two", check.name == "overflow" {
                            let selected = rendered.actions.filter { $0.sourceName == "add" && $0.arguments.isEmpty }
                            precondition(selected.count == 1)
                            let base = rendered.tlaBundle.root
                            let declarations = base.tla.split(whereSeparator: \.isNewline).filter { $0.hasPrefix("VARIABLES ") }
                            precondition(declarations.count == 1)
                            let variables = declarations[0].dropFirst("VARIABLES ".count)
                            let header = "\n\(selected[0].emittedBaseName) == "
                            var mutated = base.tla
                            let original = "__SwiftTLAOriginalOverflowControl"
                            precondition(!mutated.contains(original))
                            guard let declaration = mutated.range(of: header) else {
                                fatalError("missing selected emitted action declaration")
                            }
                            precondition(mutated[declaration.upperBound...].range(of: header) == nil)
                            mutated.replaceSubrange(declaration, with:
                                "\(header)UNCHANGED <<\(variables)>>\n\(original) == ")
                            let control = root.appendingPathComponent("two-overflow-self-loop")
                            try FileManager.default.copyItem(at: directory, to: control)
                            try Data(mutated.utf8).write(to: control.appendingPathComponent(base.name + ".tla"))
                            projected.append([scenario.name, "overflow-self-loop", outcome.verdict.rawValue,
                                              check.bundle.root.name, check.invariant, check.postcondition])
                        }
                    }
                }
                let one = try oneScenario.checkPublicActions()
                let two = try twoScenario.checkPublicActions()
                precondition(one.map(\.verdict) == [.failed] && two.map(\.verdict) == [.passed, .failed])
                print(String(decoding: try JSONEncoder().encode(projected), as: UTF8.self))
            }
        }
        """#, usingCompiler: true)
        try #require(client.status == 0, "\(client.output)")
        let rows = try JSONDecoder().decode([[String]].self, from: Data(client.output.utf8))
        try #require(rows.count == 4)
        let expected = ["one-overflow": "failed", "two-overflow": "passed", "two-reversed": "failed"]
        let pinned = try pinnedTools()
        for row in rows {
            try #require(row.count == 6)
            let key = "\(row[0])-\(row[1])"
            let selfLoopControl = key == "two-overflow-self-loop"
            #expect(row[2] == expected[selfLoopControl ? "two-overflow" : key])
            let directory = work.appendingPathComponent(key)
            let file = directory.appendingPathComponent(row[3] + ".tla")
            let source = try String(contentsOf: file, encoding: .utf8)
            #expect(source.contains("MatchesOverflow"))
            let operand = row[1] == "reversed" ? [2, Int.max] : [Int.max, 2]
            let expectedWire = operand.map(ConfiguredInt64.literal).joined(separator: ", ")
            #expect(source.contains("<<\(expectedWire)>>"))
            Attachment.record(Array(source.utf8), named: "\(key).tla")
            let config = directory.appendingPathComponent("model.cfg")
            Attachment.record(Array(try Data(contentsOf: config)), named: "\(key).cfg")
            let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            let imports = files.filter { $0.pathExtension == "tla" && $0.lastPathComponent != file.lastPathComponent }
            for imported in imports {
                Attachment.record(Array(try Data(contentsOf: imported)), named: "\(key)-\(imported.lastPathComponent)")
            }
            if let (tools, pin) = pinned {
                let bundle = try TLCProcessRequest.declaredBundle(root: file, configuration: config, imports: imports,
                    dependencies: imports.map { .init(importingModule: row[3],
                        importedModule: $0.deletingPathExtension().lastPathComponent, structuralPath: []) })
                let result = try GeneratedTLCOracle.publicActionVerdict(bundle: bundle, invariant: row[4],
                    postcondition: row[5], id: key, maximumStates: 10, timeout: 60,
                    tools: tools, pin: pin, work: work, retained: directory.appendingPathComponent("observed"))
                #expect(result == (!selfLoopControl && expected[key] == "passed" ? .satisfied : .violated))
            }
        }
    }

    @Test("camera rejection checks its exact error and complete snapshot after one public send")
    func cameraRejection() throws {
        let camera = try cameraSource(in: packageRoot())
        let client = try runExternalGeneratedConsumer(camera + "\n" + #"""
        @main struct Client {
            static func main() throws {
                let scenario = CameraChecks.cameraStart
                let results = try scenario.checkPublicActions()
                precondition(results.map(\.verdict) == [.passed])
                let valid = CameraWorkflow.Machine.Expect("record", sending: .record, from: .init(phase: .starting, previewedItem: 0, currentAttempt: 0, lastSavedAttempt: 0, lastFailedAttempt: 0), toFailWith: .noMatchingSuccessor)
                let wrong = CameraWorkflow.Machine.Expect("wrong", sending: .record, from: .init(phase: .starting, previewedItem: 0, currentAttempt: 0, lastSavedAttempt: 0, lastFailedAttempt: 0), toFailWith: .ambiguousAction)
                var live = try CameraWorkflow.Machine.makeMachine(configuration: .init(attemptLimit: 8, mediaLimit: 2))
                try live.send(.start)
                try live.send(.ready)
                var calls = 0
                func observe(_ expectation: CameraWorkflow.Machine.Expect, changeAfterRejection: Bool) -> PublicActionResult {
                    expectation._check(make: { try CameraWorkflow.Machine.makeMachine($0, configuration: .init(attemptLimit: 8, mediaLimit: 2)) }, send: { machine, action in
                        calls += 1
                        do { try machine.send(action) } catch {
                            if changeAfterRejection { machine = live }
                            throw error
                        }
                    }, state: { $0.state })
                }
                precondition(observe(wrong, changeAfterRejection: false).verdict == .failed && calls == 1)
                precondition(observe(valid, changeAfterRejection: true).verdict == .failed && calls == 2)
                let invalid = CameraWorkflow.Machine.Expect("invalid", sending: .record, from: .init(phase: .live, previewedItem: 0, currentAttempt: 0, lastSavedAttempt: 0, lastFailedAttempt: 0), toFailWith: .invalidInitialState)
                precondition(observe(invalid, changeAfterRejection: false).verdict == .invalidStart && calls == 2)
            }
        }
        """#)
        try #require(client.status == 0, "\(client.output)")
    }
}


private func cameraSource(in root: URL) throws -> String {
    let source = root.appendingPathComponent("Examples/ApplePlatformExamples/Sources/AVPipeline")
    return try ["CameraWorkflow.swift", "CameraChecks.swift"].map {
        try String(contentsOf: source.appendingPathComponent($0), encoding: .utf8)
    }.joined(separator: "\n")
}
