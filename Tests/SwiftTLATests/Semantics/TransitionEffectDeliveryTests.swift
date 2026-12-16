import Foundation
import SwiftTLA
import SwiftTLACompiler
import UpstreamParity
import Testing

struct TransitionEffectDeliveryTests {
    @Test("external protocol and enum receivers handle committed requests and return events")
    func deliversSelectedRequests() throws {
        let run = try runExternalConsumer("EffectDelegateConsumer")
        try #require(run.status == 0, "\(run.output)")
        #expect(run.output.contains("Recorder boundary · single-main delivered in order after commit"))
        #expect(run.output.contains("Recorder boundary · pair-main delivered in order after commit"))
        #expect(run.output.contains("Recorder boundary · neutral-worker delivered in order"))
    }

    @Test("an isolated receiver on a different actor is refused before commit or any callback",
          arguments: ["single-worker", "paired-worker"])
    func refusesWrongActorReceiver(route: String) throws {
        let run = try runExternalConsumer("EffectDelegateConsumer", arguments: [route])
        let trace = run.output.split(whereSeparator: \.isNewline).filter { $0.hasPrefix("Recorder boundary · ") }
        try #require(trace.first == "Recorder boundary · \(route) connected", "\(run.output)")
        #expect(trace.map(String.init) == [
            "Recorder boundary · \(route) connected", "Recorder boundary · \(route) refused before commit"
        ], "\(run.output)")
        #expect(run.status == 0, "\(run.output)")
    }

    @Test("a model cannot register two effect declarations or expose a protocol request enum")
    func rejectsInvalidEffectSurfaces() throws {
        let fixture = packageRoot().appendingPathComponent(
            "Tests/Fixtures/ExternalConsumerContracts/Sources/InvalidEffectRegistration/main.swift")
        do {
            _ = try CompiledModel(contentsOf: fixture, declarationNamed: "Mixed")
            Issue.record("Expected rejection of the second effects declaration")
        } catch let diagnostic as SourceParseDiagnostic {
            #expect(diagnostic.message == "Register one @TLAEffects declaration.")
        }
        let build = try buildExternalConsumer("InvalidEffectRegistration")
        #expect(build.status != 0)
        #expect(build.output.contains("'Request' is inaccessible"), "\(build.output)")
        #expect(build.output.contains("has no member 'connect'"), "\(build.output)")
    }

    @Test("struct effect requests are checked against the declared signatures",
          arguments: ["missingMember", "wrongArgument", "shadowedEffects"])
    func rejectsUntypedStructEffect(control: String) throws {
        let source = try String(contentsOf: packageRoot().appendingPathComponent(
            "Examples/ApplePlatformExamples/Sources/AVPipeline/CameraWorkflow.swift"), encoding: .utf8)
        let original = "effects.startWriter(attempt: currentAttempt)"
        try #require(source.components(separatedBy: original).count == 2)
        let bad: String
        let reason: String
        switch control {
        case "missingMember":
            bad = source.replacingOccurrences(of: original, with: "effects.unregistered(attempt: currentAttempt)")
            reason = "has no member 'unregistered'"
        case "wrongArgument":
            bad = source.replacingOccurrences(of: original, with: #"effects.startWriter(attempt: "one")"#)
            reason = "expected argument type 'Int'"
        default:
            let declaration = "public struct CameraWorkflow {"
            try #require(source.components(separatedBy: declaration).count == 2)
            bad = source.replacingOccurrences(of: declaration, with: declaration + "\n    var effects = false")
            reason = "This effectful model already supplies an effects binding"
        }
        let client = try runExternalGeneratedConsumer(bad + "\n@main struct Client { static func main() {} }")
        #expect(client.status != 0, "\(client.output)")
        #expect(client.output.contains(reason), "\(client.output)")
    }

    @Test("native and pinned TLC identify a wrong writer request with the same destination",
          .enabled(if: ProcessInfo.processInfo.environment["FINITE_GRAPH_TOOL_ROOT"] != nil),
          arguments: ["protocol", "enum"])
    func cameraRequestParity(receiver: String) throws {
        let project = packageRoot()
        let root = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["FINITE_GRAPH_TOOL_ROOT"]))
        let lock = try JSONDecoder().decode(PinnedTLCToolchain.self, from: Data(contentsOf:
            project.appendingPathComponent("Verification/FiniteGraph/toolchain.json")))
        #if arch(arm64)
        let architecture = "arm64"
        #else
        let architecture = "x86_64"
        #endif
        let pin = try referencePin(from: lock, javaArchive: #require(lock.java.archives[architecture]), toolRoot: root)
        let tools = try ResolvedTLCToolchain(toolRoot: root, projectRoot: project, pin: pin)
        var source = try String(contentsOf: project.appendingPathComponent(
            "Examples/ApplePlatformExamples/Sources/AVPipeline/CameraWorkflow.swift"), encoding: .utf8)
        source += try "\n" + String(contentsOf: project.appendingPathComponent("Examples/ApplePlatformExamples/Sources/AVPipeline/CameraChecks.swift"), encoding: .utf8)
        if receiver == "enum" {
            let start = try #require(source.range(of: "@TLAEffects")).lowerBound
            let end = try #require(source.range(of: "@TLAModel", range: start..<source.endIndex)).lowerBound
            source.replaceSubrange(start..<end, with: """
            @TLAEffects
            public enum CameraEffects: Sendable {
                case startCapture, capturePhoto, dismissPreview
                case showPreview(item: Int)
                case removeItem(item: Int)
                case startWriter(attempt: Int)
                case stopWriter(attempt: Int)
                case keepClip(attempt: Int)
                case discardClip(attempt: Int)
            }

            """ + "\n")
        }
        let original = "phase = .discarding\n            effects.discardClip(attempt: attempt)"
        try #require(source.components(separatedBy: original).count == 2)
        for corrupt in [false, true] {
            let code = corrupt ? source.replacingOccurrences(of: original, with:
                original.replacingOccurrences(of: "effects.discardClip", with: "effects.keepClip")) : source
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: directory) }
            let client = try runExternalGeneratedConsumer(code + "\n" + #"""
            import SwiftTLACompiler
            import Foundation
            @main struct Client {
                static func main() throws {
                    let scenario = CameraChecks.cameraStart
                    let property = CameraWorkflow.Machine.Property.cancellingDiscardsTheClip
                    let name = CameraWorkflow.Machine.formalPropertyNames[property]!
                    let report = try scenario.checkReport(maximumStates: 256)
                    switch report.outcome {
                    case .counterexample(let witness):
                        precondition(\#(corrupt) && witness.violations.contains(.invariant(property)))
                        let edge = report.description.split(whereSeparator: \.isNewline).first {
                            $0.contains(".writerFinished(attempt: 1)") && $0.contains("requested keepClip(attempt: 1)")
                        }
                        precondition(edge != nil, report.description)
                        print(edge!)
                    case .exhausted: precondition(!\#(corrupt))
                    case .incomplete: throw ExplorationError.noInitialStates
                    }
                    let rendered = try CompiledModel(contentsOf: URL(fileURLWithPath: #filePath), declarationNamed: "CameraWorkflow").render(validation: scenario)
                    let directory = URL(fileURLWithPath: \#(String(reflecting: directory.path)))
                    let checks = rendered.checkNames.subtracting(rendered.reachabilityNames)
                    let bundle = try rendered.tlaBundle(checking: checks, checkDeadlock: rendered.checksDeadlock)
                    for file in bundle.files {
                        try Data(file.tla.utf8).write(to: directory.appendingPathComponent(file.name + ".tla"))
                    }
                    try Data(bundle.cfg.utf8).write(to: directory.appendingPathComponent("model.cfg"))
                    if case .exhausted = report.outcome {
                        let names = Set(report.goals.keys.compactMap { scenario.formalPropertyNames[$0] })
                        precondition(names == rendered.reachabilityNames)
                        for (goal, result) in report.goals {
                            guard case .reached(let path, _) = result, path.count > 1 else { fatalError(report.description) }
                            let goalName = scenario.formalPropertyNames[goal]!
                            let cfg = try rendered.tlaBundle(checking: [goalName], checkDeadlock: false).cfg
                            try Data(cfg.utf8).write(to: directory.appendingPathComponent(goalName + ".cfg"))
                        }
                    }
                    print(name)
                }
            }
            """#, usingCompiler: true)
            try #require(client.status == 0, "\(client.output)")
            let bundle = try TLCProcessRequest.declaredBundle(root: directory.appendingPathComponent("CameraWorkflow.tla"),
                configuration: directory.appendingPathComponent("model.cfg"), imports: [], dependencies: [])
            let retained = directory.appendingPathComponent("observed")
            let outcome = try GeneratedTLCOracle.run(bundle: bundle, id: "camera-writer-request",
                maximumStates: 256, timeout: 60, tools: tools, pin: pin, workRoot: directory, retained: retained,
                invocation: .propertyCheck, renderedActions: [], process: TLCProcessAdapter())
            let stdout = try String(contentsOf: retained.appendingPathComponent("logs/tlc.stdout.log"), encoding: .utf8)
            try #require(outcome == (corrupt ? .safetyViolation : .completed), "\(stdout)")
            if !corrupt && receiver == "protocol" {
                let goals = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                    .filter { $0.pathExtension == "cfg" && $0.lastPathComponent != "model.cfg" }
                try #require(goals.count == 5)
                for cfg in goals {
                    let goal = cfg.deletingPathExtension().lastPathComponent
                    let inputs = try TLCProcessRequest.declaredBundle(root: directory.appendingPathComponent("CameraWorkflow.tla"),
                        configuration: cfg, imports: [], dependencies: [])
                    let output = directory.appendingPathComponent(goal)
                    let outcome = try GeneratedTLCOracle.run(bundle: inputs, id: goal, maximumStates: 256, timeout: 60,
                        tools: tools, pin: pin, workRoot: directory, retained: output, invocation: .propertyCheck,
                        renderedActions: [], process: TLCProcessAdapter())
                    let log = try String(contentsOf: output.appendingPathComponent("logs/tlc.stdout.log"), encoding: .utf8)
                    try #require(outcome == .safetyViolation && log.contains("Invariant \(goal) is violated"), "\(goal): \(log)")
                    let witness = try Data(contentsOf: output.appendingPathComponent("counterexample.json"))
                    #expect(try JSONSerialization.jsonObject(with: witness) is [String: Any])
                }
            }
            if corrupt {
                let lines = client.output.split(whereSeparator: \.isNewline)
                let name = try #require(lines.last)
                print("Swift:", try #require(lines.first))
                #expect(stdout.contains("Invariant \(name) is violated"))
                let data = try Data(contentsOf: retained.appendingPathComponent("counterexample.json"))
                let trace = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
                let counterexample = try #require(trace["counterexample"] as? [String: Any])
                let edges = try #require(counterexample["action"] as? [[Any]])
                let edge = try #require(edges.last)
                try #require(edge.count == 3)
                let action = try #require(edge[1] as? [String: Any])
                let target = try #require(edge[2] as? [Any])
                let state = try #require(target.last as? [String: Any])
                let requests = try #require(state["requestedEffects"] as? [[Any]])
                try #require(requests.count == 1 && requests[0].count == 2)
                let arguments = try #require(requests[0][1] as? [[Any]])
                try #require(arguments.count == 1 && arguments[0].count == 4)
                #expect(arguments[0][1] as? Int == 1)
                #expect((requests[0][0] as? String) == "keepClip(attempt:)")
                #expect((action["name"] as? String)?.contains("writerFinished") == true, "\(action)")
                print("TLC:", action, "requested", requests)
            }
            print("Camera discard check · \(receiver) · corrupt=\(corrupt) · TLC=\(outcome)")
        }
    }
}
