import Foundation
import os
import Testing
import SwiftTLA
import SwiftTLAMacros
import UpstreamParity

struct PublicActionExpectationTests {
    @Test("a returned builder keeps the registered identity of its selected interaction")
    func returnedBuilderOwnsTheSelectedReference() throws {
        struct CapturedCheck: PublicActionDeclaration {
            let storage: OSAllocatedUnfairLock<PropertyReference>
            var reference: PropertyReference { storage.withLock { $0 } }
        }
        let original = PublicActionExpectation<Int, Int>("first", sending: 1, from: 0, toProduce: 1)
        let replacement = PublicActionExpectation<Int, Int>("second", sending: 2, from: 0, toProduce: 2)
        let captured = CapturedCheck(storage: .init(initialState: original.reference))
        let spec = #spec("CapturedCheck") { scope in
            let count = scope.sharedVar(initial: 0)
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
          .enabled(if: ProcessInfo.processInfo.environment["FINITE_GRAPH_TOOL_ROOT"] != nil))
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
        let camera = try String(contentsOf: root.appendingPathComponent(
            "Examples/ApplePlatformExamples/Sources/AVPipeline/CameraWorkflow.swift"), encoding: .utf8)
        let branch = """
        import SwiftTLA
        import SwiftTLAMacros
        @TLAModel struct Branch {
            enum Step: String, CaseIterable { case choose, other }
            static var spec: TLASpec {
                #spec { scope in
                    let value = scope.sharedVar(initial: 0)
                    Algorithm("branch") {
                        Do(Step.choose) {
                            Either {
                                When(value == 0) { Goto(Step.choose) }
                                When(value == 1) { Goto(Step.other) }
                            }
                        }
                        Do(Step.other) { Goto(Step.choose) }
                    }
                    let stays = Expect(sending: .choose, from: .init(value: 0), toProduce: .init(value: 0))
                    Validation("selfLoop") {}.checking(only: [stays])
                }
            }
        }
        """
        let cases = [
            (clock, "ClockModel", "clockCorrectness", "toProduce: .init(hour: 0", "toProduce: .init(hour: 23"),
            (camera, "CameraWorkflow", "cameraStart", "toFailWith: .noMatchingSuccessor", "toProduce: .init(phase: .recording, previewedItem: 0, currentAttempt: 0, lastSavedAttempt: 0, lastFailedAttempt: 0)"),
            (branch, "Branch", "selfLoop", "When(value == 1)", "When(value == 0)")
        ]
        for (source, model, scenario, original, wrong) in cases {
            try #require(source.components(separatedBy: original).count == 2)
            for correct in [true, false] {
                let code = correct ? source : source.replacingOccurrences(of: original, with: wrong)
                let output = work.appendingPathComponent("\(model)-\(correct)")
                try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
                let client = try runExternalGeneratedConsumer(code + "\n" + #"""
                import Foundation
                @main struct Client {
                    static func main() throws {
                        let scenario = try \#(model).validationScenarios().first { $0.name == "\#(scenario)" }!
                        let native = try scenario.checkPublicActions()
                        let checks = try scenario.render().publicActionChecks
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
                """#)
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
          .enabled(if: ProcessInfo.processInfo.environment["FINITE_GRAPH_TOOL_ROOT"] != nil))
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

        let scenario = try #require(ConfiguredWideIntegerSuccessModel.validationScenarios().first { $0.name == "wideSend" })
        #expect(try scenario.checkPublicActions().map(\.verdict) == [.passed])
        let rendered = try scenario.render()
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
        for (before, after) in [("initiallyIn: 0...23", "initial: 23"), ("initiallyIn: 0...59", "initial: 59"),
                               ("[validTime, midnightRollover])", "[validTime, midnightRollover]).checkingDeadlock(false)")] {
            try #require(clock.contains(before))
            clock = clock.replacingOccurrences(of: before, with: after)
        }
        let reset = "hour.set(0)"
        let midnight = "When(second == 59, minute == 59, hour == 23)"
        try #require(clock.components(separatedBy: reset).count == 2)
        try #require(clock.components(separatedBy: midnight).count == 2)
        let wrong = clock.replacingOccurrences(of: reset, with: "hour.set(23)")
        let disabled = clock.replacingOccurrences(of: "struct ClockModel", with: "struct DisabledClock")
            .replacingOccurrences(of: midnight, with: "When(second == 59, minute == 59, hour == 24)")
        let client = try runExternalGeneratedConsumer([wrong, disabled, #"""
        @main struct Client {
            static func verify<S: ModelValidationScenario>(_ scenario: S, observed: String) throws {
                let report = try scenario.checkReport(maximumStates: 4000)
                guard case .exhausted = report.outcome,
                      report.publicActions.map(\.verdict) == [.failed],
                      report.description.contains("validTime  HELD"),
                      report.publicActions[0].detail.contains(observed)
                else { fatalError(report.description) }
            }
            static func main() throws {
                let wrong = try ClockModel.validationScenarios().first { $0.name == "clockCorrectness" }!
                let disabled = try DisabledClock.validationScenarios().first { $0.name == "clockCorrectness" }!
                try verify(wrong, observed: "hour: 23, minute: 0, second: 0")
                try verify(disabled, observed: "noMatchingSuccessor")
            }
        }
        """#].joined(separator: "\n"))
        try #require(client.status == 0, "\(client.output)")
    }

    @Test("rejection cannot pass after only the hidden control location changes")
    func rejectedControlTransfer() throws {
        typealias Model = ScenarioFairnessSelectionModel
        let start = try #require(Model.initialMachines().first)
        let advanced = try #require(start.successors().first).machine
        #expect(start.state == advanced.state)
        try #require(start.snapshot != advanced.snapshot)
        let laterAction = try #require(advanced.successors().first).action
        let expectation = PublicActionExpectation("outOfOrder", sending: laterAction,
                                                  from: start.state, toFailWith: .noMatchingSuccessor)
        let observed = expectation._check(make: { try Model.makeMachine($0) }, send: { machine, action in
            do { try machine.send(action) } catch {
                machine = advanced
                throw error
            }
        }, state: { $0.state })
        #expect(observed.verdict == .failed)
        #expect(observed.detail.contains("noMatchingSuccessor (snapshot changed)"))
    }

    @Test("an overflow expectation observes the selected configuration and ordered operands")
    func configuredOverflow() throws {
        let client = try runExternalGeneratedConsumer(#"""
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel struct Accumulator {
            enum Step: String, CaseIterable { case add }
            static var spec: TLASpec {
                #spec { scope in
                    let increment = scope.parameter(as: Int.self, in: 1...2)
                    let value = scope.sharedVar(initial: 9223372036854775807)
                    Algorithm("accumulate") { Loop(Step.add) { value += increment } }
                    let overflow = Expect(sending: .add, from: .init(value: Int.max),
                                          toFailWith: .integerOverflow(.addition, operands: [Int.max, 2]))
                    let reversed = Expect(sending: .add, from: .init(value: Int.max),
                                          toFailWith: .integerOverflow(.addition, operands: [2, Int.max]))
                    Validation("one") { Bind(increment, to: 1) }.checking(only: [overflow])
                    Validation("two") { Bind(increment, to: 2) }.checking(only: [overflow, reversed])
                }
            }
        }
        @main struct Client {
            static func main() throws {
                let scenarios = try Accumulator.validationScenarios()
                do {
                    _ = try scenarios.first { $0.name == "two" }!.render()
                    fatalError("export silently accepted an unsupported evaluation outcome")
                } catch let error as CompilationDiagnostic {
                    precondition(error.path == "Expect.overflow")
                }
                let one = try scenarios.first { $0.name == "one" }!.checkPublicActions()
                let two = try scenarios.first { $0.name == "two" }!.checkPublicActions()
                precondition(one.map(\.verdict) == [.failed] && two.map(\.verdict) == [.passed, .failed])
            }
        }
        """#)
        try #require(client.status == 0, "\(client.output)")
    }

    @Test("camera rejection checks its exact error and complete snapshot after one public send")
    func cameraRejection() throws {
        let url = packageRoot().appendingPathComponent("Examples/ApplePlatformExamples/Sources/AVPipeline/CameraWorkflow.swift")
        let camera = try String(contentsOf: url, encoding: .utf8)
        let client = try runExternalGeneratedConsumer(camera + "\n" + #"""
        @main struct Client {
            static func main() throws {
                let scenario = try CameraWorkflow.validationScenarios().first!
                let results = try scenario.checkPublicActions()
                precondition(results.map(\.verdict) == [.passed])
                let valid = CameraWorkflow.Expect("record", sending: .record, from: .init(phase: .starting, previewedItem: 0, currentAttempt: 0, lastSavedAttempt: 0, lastFailedAttempt: 0), toFailWith: .noMatchingSuccessor)
                let wrong = CameraWorkflow.Expect("wrong", sending: .record, from: .init(phase: .starting, previewedItem: 0, currentAttempt: 0, lastSavedAttempt: 0, lastFailedAttempt: 0), toFailWith: .ambiguousAction)
                var live = try CameraWorkflow.makeMachine(configuration: .init(attemptLimit: 8, mediaLimit: 2))
                try live.send(.start)
                try live.send(.ready)
                var calls = 0
                func observe(_ expectation: CameraWorkflow.Expect, changeAfterRejection: Bool) -> PublicActionResult {
                    expectation._check(make: { try CameraWorkflow.makeMachine($0, configuration: .init(attemptLimit: 8, mediaLimit: 2)) }, send: { machine, action in
                        calls += 1
                        do { try machine.send(action) } catch {
                            if changeAfterRejection { machine = live }
                            throw error
                        }
                    }, state: { $0.state })
                }
                precondition(observe(wrong, changeAfterRejection: false).verdict == .failed && calls == 1)
                precondition(observe(valid, changeAfterRejection: true).verdict == .failed && calls == 2)
                let invalid = CameraWorkflow.Expect("invalid", sending: .record, from: .init(phase: .live, previewedItem: 0, currentAttempt: 0, lastSavedAttempt: 0, lastFailedAttempt: 0), toFailWith: .invalidInitialState)
                precondition(observe(invalid, changeAfterRejection: false).verdict == .invalidStart && calls == 2)
            }
        }
        """#)
        try #require(client.status == 0, "\(client.output)")
    }
}
