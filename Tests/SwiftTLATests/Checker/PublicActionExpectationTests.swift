import Foundation
import Testing
import SwiftTLA
import SwiftTLACompiler
import SwiftTLAMacros
import UpstreamParity

struct PublicActionExpectationTests {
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

        let scenario = try #require(ConfiguredWideIntegerSuccessModel.scenarios().first { $0.name == "wideSend" })
        #expect(try scenario.checkPublicActions().map(\.verdict) == [.passed])
        let rendered = try checkedScenario(scenario, in: "ConfiguredWideIntegerOutcomeFixtures.swift")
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

    @Test("rejection cannot pass after only the hidden control location changes")
    func rejectedControlTransfer() throws {
        typealias Model = ScenarioFairnessSelectionModel
        let start = try #require(Model.Machine.initialMachines().first)
        let advanced = try #require(start.successors().first).machine
        #expect(start.state == advanced.state)
        try #require(start.snapshot != advanced.snapshot)
        let laterAction = try #require(advanced.successors().first).action
        let expectation = PublicActionExpectation("outOfOrder", sending: laterAction,
                                                  from: start.state, toFailWith: .noMatchingSuccessor(reason: "The process is not at this step"))
        let observed = expectation._check(make: { try Model.Machine.makeMachine($0) }, send: { machine, action in
            do { try machine.step(action) } catch {
                machine = advanced
                throw error
            }
        }, state: { $0.state })
        #expect(observed.verdict == .failed)
        #expect(observed.detail.contains("observed \(GeneratedMachineError.noMatchingSuccessor(reason: "The process is not at this step"))"))
        #expect(observed.detail.hasSuffix("(snapshot changed)"))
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

    #if os(macOS) || os(Linux)
    @Test("An expected overflow in the author's turn stops the process")
    func overflowStopsTheProcess() async {
        typealias Model = NestedAdditionOverflowModel
        await #expect(processExitsWith: .success) {
            do {
                var machine = try Model.Machine.makeMachine()
                let before = machine.snapshot
                do {
                    try machine.send(.advance)
                    preconditionFailure("A process turn is not a public input")
                } catch GeneratedMachineError.noMatchingSuccessor {}
                precondition(machine.snapshot == before)
            } catch {
                preconditionFailure("\(error)")
            }
        }
        await #expect(processExitsWith: .failure) {
            // A thrown error returns normally, so only a stop of the process fails the child.
            guard let machine = try? Model.Machine.makeMachine() else { return }
            let expected = PublicActionExpectation<Model.State, Model.Action>("later", sending: .advance,
                from: machine.state, toFailWith: .integerOverflow(.addition, operands: [.max, 1]))
            _ = expected._check(make: { try Model.Machine.makeMachine($0) }, send: { try $0.step($1) }, state: { $0.state })
        }
    }
    #endif

    @Test("An overflow selected after compilation uses the failure from the generated action")
    func overflowSelectedAfterCompilation() throws {
        typealias Model = NestedAdditionOverflowModel
        let machine = try Model.Machine.makeMachine()
        let expected = PublicActionExpectation<Model.State, Model.Action>("later", sending: .advance,
            from: machine.state, toFailWith: .integerOverflow(.addition, operands: [.max, 1]))
        // The author's turn traps on the overflow, so the generated machine is checked by `overflowStopsTheProcess`.
        let contract = try expected._formalContract(state: { state in
            let start = try Model.Machine.makeMachine(state)
            return try start.formalProjection(of: start.snapshot)
        }, call: machine.formalCall(for:))
        let rendered = try checkedPublicActions(Model.Machine.self, in: "OrderedStepFixtures.swift", contracts: [contract])
        let check = try #require(rendered.publicActionChecks.first)
        let request = CheckRequest<Model.Machine>("Selected", checking: [], interactions: .init([expected]))
        let selected = try checkedScenario(request, in: "OrderedStepFixtures.swift")
        let visible = try #require(selected.publicActionChecks.first)
        #expect(selected.tlaBundle.root.tla == rendered.tlaBundle.root.tla)
        #expect(visible.bundle.root.tla.contains("~ENABLED advance"))
        #expect(visible.bundle.root.tla.contains("count = "))
        #expect(!visible.bundle.root.tla.contains("position = "))
        #expect(check.bundle.root.tla.contains("position = "))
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
        // A native send of the overflowing action stops the process, so only the successful sends run natively.
        let native = expectations.dropFirst(2).map {
            $0._check(make: { try Model.Machine.makeMachine($0) },
                send: { try $0.send($1) }, state: { $0.state }).verdict
        }
        #expect(native == [.passed, .passed])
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
        let rendered = try checkedPublicActions(Model.Machine.self, in: "StandardFoldLibraryFixtures.swift", contracts: contracts)
        #expect(rendered.publicActionChecks.map(\.name) == expectations.map(\.reference.name))
        let overflow = try machine.formalCall(for: .overflow).name
        let actual = try #require(rendered.tlaBundle.root.tla.split(separator: "\n").first { $0.hasPrefix("\(overflow) == ") })
        #expect(actual.contains("IF " + overflow + "_safe"))
        #expect(actual.contains(" THEN "))
        #expect(actual.contains("total' = "))
        #expect(actual.contains("FoldOperators_mapThenFoldSet_3("))
        #expect(actual.hasSuffix(" ELSE FALSE"))
        for check in rendered.publicActionChecks {
            for file in check.bundle.files {
                Attachment.record(Array(file.tla.utf8), named: "\(check.name)-\(file.name).tla")
            }
            Attachment.record(Array(check.bundle.cfg.utf8), named: "\(check.name).cfg")
            if ["first-mapping", "later-mapping"].contains(check.name) {
                let operand = check.name == "first-mapping" ? 3 : 2
                let tuple = "<<\(ConfiguredInt64.literal(.max)), \(ConfiguredInt64.literal(operand))>>"
                #expect(check.bundle.root.tla.contains(overflow + "_failure"))
                #expect(check.bundle.root.tla.contains(tuple))
                #expect(check.bundle.root.tla.contains("~ENABLED " + overflow))
                let base = try #require(check.bundle.imports.first { $0.name == rendered.tlaBundle.root.name })
                #expect(base.tla.contains("_mapping_failure"))
                #expect(base.tla.contains("RECURSIVE FoldOperators_mapThenFoldSet_3_iter"))
                #expect(rendered.tlaBundle.usesConfiguredInt64)
                #expect(check.bundle.usesConfiguredInt64)
            }
            if let (tools, pin) = try pinnedTools() {
                let work = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false)
                defer { try? FileManager.default.removeItem(at: work) }
                let verdict = try GeneratedTLCOracle.publicActionVerdict(bundle: check.bundle, invariant: check.invariant,
                    postcondition: check.postcondition, id: check.name, maximumStates: 10, timeout: 60,
                    tools: tools, pin: pin, work: work, retained: work.appendingPathComponent("observed"))
                #expect(verdict == (check.name == "later-mapping" ? .violated : .satisfied))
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
        let rendered = try checkedPublicActions(Model.Machine.self, in: "GeneratedSkipFrameFixtures.swift", contracts: [contract])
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

    @Test("an exported overflow expectation observes the selected configuration and ordered operands")
    func configuredOverflow() throws {
        let work = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: work) }
        typealias Machine = ConfiguredOverflowAccumulator.Machine
        let overflow = Machine.Expect("overflow", sending: .add, from: .init(value: Int.max),
            toFailWith: .integerOverflow(.addition, operands: [Int.max, 2]))
        let reversed = Machine.Expect("reversed", sending: .add, from: .init(value: Int.max),
            toFailWith: .integerOverflow(.addition, operands: [2, Int.max]))
        let scenarios = [(1, [overflow]), (2, [overflow, reversed])].map { increment, expectations in
            let configuration = ConfiguredOverflowAccumulator.Configuration(increment: increment)
            return CheckRequest<Machine>(increment == 1 ? "one" : "two", configuration: configuration, checking: [],
                interactions: .init(expectations, configuration: configuration))
        }
        var rows: [[String]] = []
        for scenario in scenarios {
            let rendered = try checkedScenario(scenario, in: "ConfiguredOverflowFixtures.swift")
            for check in rendered.publicActionChecks {
                let directory = work.appendingPathComponent("\(scenario.name)-\(check.name)")
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
                for file in check.bundle.files {
                    try Data(file.tla.utf8).write(to: directory.appendingPathComponent(file.name + ".tla"))
                }
                try Data(check.bundle.cfg.utf8).write(to: directory.appendingPathComponent("model.cfg"))
                rows.append([scenario.name, check.name, check.bundle.root.name, check.invariant, check.postcondition])
                guard scenario.name == "two", check.name == "overflow" else { continue }
                // The control replaces the selected action with a self-loop, so the expected overflow cannot happen.
                let selected = rendered.actions.filter { $0.sourceName == "add" && $0.arguments.isEmpty }
                try #require(selected.count == 1)
                let base = rendered.tlaBundle.root
                let declarations = base.tla.split(whereSeparator: \.isNewline).filter { $0.hasPrefix("VARIABLES ") }
                try #require(declarations.count == 1)
                let variables = declarations[0].dropFirst("VARIABLES ".count)
                let header = "\n\(selected[0].emittedBaseName) == "
                var mutated = base.tla
                let original = "__SwiftTLAOriginalOverflowControl"
                try #require(!mutated.contains(original))
                let declaration = try #require(mutated.range(of: header))
                try #require(mutated[declaration.upperBound...].range(of: header) == nil)
                mutated.replaceSubrange(declaration, with: "\(header)UNCHANGED <<\(variables)>>\n\(original) == ")
                let control = work.appendingPathComponent("two-overflow-self-loop")
                try FileManager.default.copyItem(at: directory, to: control)
                try Data(mutated.utf8).write(to: control.appendingPathComponent(base.name + ".tla"))
                rows.append([scenario.name, "overflow-self-loop", check.bundle.root.name, check.invariant, check.postcondition])
            }
        }
        try #require(rows.count == 4)
        let expected = ["one-overflow": "failed", "two-overflow": "passed", "two-reversed": "failed"]
        let pinned = try pinnedTools()
        for row in rows {
            try #require(row.count == 5)
            let key = "\(row[0])-\(row[1])"
            let selfLoopControl = key == "two-overflow-self-loop"
            let directory = work.appendingPathComponent(key)
            let file = directory.appendingPathComponent(row[2] + ".tla")
            let source = try String(contentsOf: file, encoding: .utf8)
            #expect(source.contains("add_failure"))
            #expect(source.contains("~ENABLED add"))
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
                    dependencies: imports.map { .init(importingModule: row[2],
                        importedModule: $0.deletingPathExtension().lastPathComponent, structuralPath: []) })
                let result = try GeneratedTLCOracle.publicActionVerdict(bundle: bundle, invariant: row[3],
                    postcondition: row[4], id: key, maximumStates: 10, timeout: 60,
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
                let recordBeforeReady = CameraWorkflow.Machine.Expect("recordBeforeReady", sending: .record, from: .init(), toFailWith: .noMatchingSuccessor(reason: "The camera is busy or out of recording attempts"))
                let results = CameraWorkflow.Machine.Expect._checkAll([recordBeforeReady]) {
                    try CameraWorkflow.Machine.makeMachine($0, configuration: .init(attemptLimit: 2, mediaLimit: 2))
                }
                precondition(results.map(\.verdict) == [.passed])
                let valid = CameraWorkflow.Machine.Expect("record", sending: .record, from: .init(phase: .starting, previewedItem: 0, currentAttempt: 0, lastSavedAttempt: 0, lastFailedAttempt: 0), toFailWith: .noMatchingSuccessor(reason: "The camera is busy or out of recording attempts"))
                let wrong = CameraWorkflow.Machine.Expect("wrong", sending: .record, from: .init(phase: .starting, previewedItem: 0, currentAttempt: 0, lastSavedAttempt: 0, lastFailedAttempt: 0), toFailWith: .ambiguousAction)
                var live = try CameraWorkflow.Machine.makeMachine(configuration: .init(attemptLimit: 8, mediaLimit: 2))
                try live.step(.start)
                try live.step(.ready)
                var calls = 0
                func observe(_ expectation: CameraWorkflow.Machine.Expect, changeAfterRejection: Bool) -> PublicActionResult {
                    expectation._check(make: { try CameraWorkflow.Machine.makeMachine($0, configuration: .init(attemptLimit: 8, mediaLimit: 2)) }, send: { machine, action in
                        calls += 1
                        do { try machine.step(action) } catch {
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
    let source = root.appendingPathComponent("Demo/ApplePlatformDemo/Sources/AVPipeline")
    return try String(contentsOf: source.appendingPathComponent("CameraWorkflow.swift"), encoding: .utf8)
}
