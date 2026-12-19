import PortTestScope
import UpstreamPorts
import Foundation
import Testing
import SwiftTLA
@testable import UpstreamParity

@Suite(PublishedPortsScope())
struct UpstreamTLCParityCacheTests {
    @Test("unchanged original inputs reuse the captured process and changed configuration runs TLC again")
    func reusesOnlyMatchingReferenceInputs() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let executor = RecordingTLCExecutor(results: (1...3).map { .init(status: 0, stdout: "run \($0)", stderr: "") })
        let process = TLCProcessAdapter(executor: executor)
        let launch = try fixtureCase(testReferencePin())
        let cache = root.appendingPathComponent("cache")
        func capture(_ name: String, cfg: String, requireHit: Bool = false) throws {
            let request = TLCProcessRequest(javaExecutable: root.appendingPathComponent("java"),
                jar: root.appendingPathComponent("tlc.jar"), bridgeJar: root.appendingPathComponent("bridge.jar"),
                bundle: .external(root: .init(name: "Reference", tla: "---- MODULE Reference ----\n====", cfg: cfg)),
                graphEvents: root.appendingPathComponent("events.bin.gz"), traceOutput: root.appendingPathComponent("trace.json"),
                workingDirectory: root, finiteGraphCase: launch, runID: UUID(), invocation: .propertyCheck)
            _ = try UpstreamReferenceCache.run(request, process: process, retainingIn: root.appendingPathComponent(name), cache: cache, requireHit: requireHit)
        }
        try capture("first", cfg: "SPECIFICATION Spec")
        try capture("again", cfg: "SPECIFICATION Spec", requireHit: true)
        #expect(executor.requests.count == 1)
        #expect(try Data(contentsOf: root.appendingPathComponent("first/tlc-process.json")) ==
            Data(contentsOf: root.appendingPathComponent("again/tlc-process.json")))
        let entry = try #require(fm.contentsOfDirectory(at: cache, includingPropertiesForKeys: nil).first)
        try Data("changed".utf8).write(to: entry.appendingPathComponent("logs/tlc.stdout.log"))
        #expect(throws: UpstreamTLCParityError.self) { try capture("corrupt", cfg: "SPECIFICATION Spec") }
        #expect(throws: UpstreamTLCParityError.self) {
            try capture("missing", cfg: "SPECIFICATION Spec\nINVARIANT Safe", requireHit: true)
        }
        #expect(executor.requests.count == 1)
        try capture("different", cfg: "SPECIFICATION Spec\nINVARIANT Safe")
        #expect(executor.requests.count == 2)
    }

    @Test("sampled upstream evidence changes identity with simulation bounds and source")
    func sampledInputsHaveDistinctKeys() throws {
        let scenario = ConfiguredCounter.Machine.ValidationScenario.run("sampledCounter",
            configuration: try .init(limit: 2, stopAtLimit: true), checking: [], deadlock: nil,
            checkingMode: .simulation(traces: 100, maximumDepth: 100))
        let rendered = try renderCorpusValidation(scenario)
        let pin = try testReferencePin()
        func key(module: String, traces: Int, depth: Int) throws -> String {
            let reference = TLAModuleBundle.external(root: .init(name: "Reference",
                tla: "---- MODULE Reference ----\nX == \(module)\n====",
                cfg: "SPECIFICATION Spec\nCHECK_DEADLOCK FALSE\n"))
            return try UpstreamTLCParity.sampledCacheKey(
                id: "sampled", rendered: rendered, reference: reference,
                expectedModuleSHA256: SHA256.hex(Data(reference.tla.utf8)),
                expectedCFGSHA256: SHA256.hex(Data(reference.cfg.utf8)),
                maximumStates: 100, traces: traces, maximumDepth: depth, pin: pin)
        }
        let baseline = try key(module: "1", traces: 100, depth: 100)
        #expect(baseline == (try key(module: "1", traces: 100, depth: 100)))
        #expect(baseline != (try key(module: "1", traces: 101, depth: 100)))
        #expect(baseline != (try key(module: "1", traces: 100, depth: 101)))
        #expect(baseline != (try key(module: "2", traces: 100, depth: 100)))
    }

    @Test("upstream parity reuses only a complete generated graph with matching inputs and tool pin")
    func reusesMatchingGeneratedOracle() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let oracle = root.appendingPathComponent("oracle")
        let graph = oracle.appendingPathComponent("tlc-graph")
        try FileManager.default.createDirectory(at: graph, withIntermediateDirectories: true)
        let bundle = TLAModuleBundle.external(root: .init(
            name: "Fixture", tla: "---- MODULE Fixture ----\nInit == TRUE\n====",
            cfg: "SPECIFICATION Spec\nCHECK_DEADLOCK FALSE\nCONSTRAINT StateConstraint\n"))
        let pin = try testReferencePin()
        let identity = try GeneratedTLCOracle.inputIdentity(
            bundle: bundle, pin: pin, arguments: ["-workers", "1", "-fp", "1"])
        let report: [String: Any] = [
            "schema": "swifttla.generated-tlc-oracle", "caseID": "fixture", "scenario": "Fixture",
            "maximumStates": 100, "graphComplete": true, "graphInputSHA256": identity,
            "properties": [:], "deadlock": NSNull(), "deadlockSelected": false
        ]
        try JSONSerialization.data(withJSONObject: report)
            .write(to: oracle.appendingPathComponent("oracle.json"))
        let expectedPin: [String: Any] = [
            "tag": pin.tag, "commit": pin.commit,
            "jarSHA256": pin.jarSHA256, "javaDistribution": pin.javaDistribution,
            "javaVersion": pin.javaVersion, "javaArchiveSHA256": pin.javaArchiveSHA256,
            "bridgeClass": pin.bridgeClass, "bridgeSourceHashes": pin.bridgeSourceHashes,
            "bridgeBinarySHA256": pin.bridgeBinarySHA256
        ]
        let receipt: [String: Any] = [
            "caseID": "fixture", "configuration": bundle.cfg,
            "inputs": bundleInputJSON(bundle), "toolPin": expectedPin,
            "invocation": ["exitStatus": 0,
                           "arguments": ["-dump", "class,\(pin.bridgeClass)", "-workers", "1", "-fp", "1"]]
        ]
        let receiptURL = graph.appendingPathComponent("tlc-process.json")
        try JSONSerialization.data(withJSONObject: receipt).write(to: receiptURL)
        try Data([0x1f, 0x8b]).write(to: graph.appendingPathComponent("graph-events.bin.gz"))
        let origin: [String: String] = [
            "sourceSHA": String(repeating: "a", count: 40),
            "originRunID": "1", "cacheKey": String(repeating: "b", count: 64)
        ]
        try JSONSerialization.data(withJSONObject: origin)
            .write(to: oracle.appendingPathComponent("evidence-origin.json"))

        let reportURL = oracle.appendingPathComponent("oracle.json")
        let unsealed = try Data(contentsOf: reportURL)
        let eventsURL = graph.appendingPathComponent("graph-events.bin.gz")
        let originalGraph = try Data(contentsOf: eventsURL)
        var sealedReport = try JSONDecoder().decode(GeneratedTLCOracleReport.self, from: unsealed)
        sealedReport.capture = try .init(in: graph)
        let sealed = try JSONEncoder().encode(sealedReport)
        try sealed.write(to: reportURL)

        let output = root.appendingPathComponent("generated-graph")
        #expect(try UpstreamTLCParity.reuseGeneratedGraph(
            from: oracle, to: output, id: "fixture", bundle: bundle, maximumStates: 100, pin: pin))
        #expect(try Data(contentsOf: output.appendingPathComponent("tlc-process.json"))
            == Data(contentsOf: receiptURL))
        #expect(try Data(contentsOf: output.appendingPathComponent("evidence-origin.json"))
            == Data(contentsOf: oracle.appendingPathComponent("evidence-origin.json")))

        // Keep the case, input, process and run identity. Only the graph and its missing content receipt change.
        try unsealed.write(to: reportURL, options: .atomic)
        try Data([0x1f, 0x8b, 0x08]).write(to: eventsURL, options: .atomic)
        let substituted = root.appendingPathComponent("unsealed-substitution")
        #expect(throws: UpstreamTLCParityError.invalidOutcome("missing generated oracle capture receipt: fixture")) {
            _ = try UpstreamTLCParity.reuseGeneratedGraph(from: oracle, to: substituted, id: "fixture",
                bundle: bundle, maximumStates: 100, pin: pin)
        }
        #expect(!FileManager.default.fileExists(atPath: substituted.path))
        try originalGraph.write(to: eventsURL, options: .atomic)
        try sealed.write(to: reportURL, options: .atomic)

        // The follow-up graph retains its state constraint. Its receipt cannot
        // stand in for the checked phase that selected the stopping invariant.
        let changed = bundle.replacingConfiguration(bundle.cfg + "INVARIANT SafetyInvariant\n")
        let stale = root.appendingPathComponent("stale")
        #expect(throws: UpstreamTLCParityError.inputMismatch("fixture")) {
            _ = try UpstreamTLCParity.reuseGeneratedGraph(from: oracle, to: stale, id: "fixture", bundle: changed, maximumStates: 100, pin: pin)
        }
        #expect(try !UpstreamTLCParity.reuseGeneratedGraph(
            from: oracle, to: stale, id: "fixture", bundle: changed, maximumStates: 100, pin: pin, requireMatch: false))
        #expect(throws: UpstreamTLCParityError.inputMismatch("fixture")) {
            _ = try UpstreamTLCParity.reuseGeneratedGraph(from: oracle, to: stale, id: "fixture",
                bundle: bundle, maximumStates: 99, pin: pin)
        }
        #expect(!FileManager.default.fileExists(atPath: stale.path))

        var checkedReceipt = receipt
        checkedReceipt["configuration"] = changed.cfg
        checkedReceipt["inputs"] = bundleInputJSON(changed)
        try JSONSerialization.data(withJSONObject: checkedReceipt).write(to: receiptURL)
        #expect(throws: UpstreamTLCParityError.invalidOutcome("cached generated oracle receipt: fixture")) {
            _ = try UpstreamTLCParity.reuseGeneratedGraph(from: oracle, to: stale, id: "fixture",
                bundle: bundle, maximumStates: 100, pin: pin)
        }
        try JSONSerialization.data(withJSONObject: receipt).write(to: receiptURL)

        // A later property process can stop after TLC returned a complete graph.
        // The surviving phase alone does not satisfy the whole-oracle interface.
        let phaseOnly = root.appendingPathComponent("phase-only")
        try FileManager.default.createDirectory(at: phaseOnly, withIntermediateDirectories: false)
        try FileManager.default.copyItem(at: graph, to: phaseOnly.appendingPathComponent("tlc-graph"))
        #expect(throws: CocoaError.self) {
            _ = try UpstreamTLCParity.reuseGeneratedGraph(from: phaseOnly, to: stale, id: "fixture",
                bundle: bundle, maximumStates: 100, pin: pin, requireMatch: false)
        }
        #expect(!FileManager.default.fileExists(atPath: stale.path))

        var conflicting = receipt
        conflicting["invocation"] = ["exitStatus": 0,
            "arguments": ["-dump", "class,\(pin.bridgeClass)", "-workers", "1", "-fp", "1", "-workers", "2"]]
        try JSONSerialization.data(withJSONObject: conflicting).write(to: receiptURL)
        #expect(throws: UpstreamTLCParityError.invalidOutcome("cached generated oracle receipt: fixture")) {
            _ = try UpstreamTLCParity.reuseGeneratedGraph(from: oracle, to: stale, id: "fixture",
                bundle: bundle, maximumStates: 100, pin: pin)
        }
        try JSONSerialization.data(withJSONObject: receipt).write(to: receiptURL)
        var reordered = receipt
        reordered["inputs"] = Array(bundleInputJSON(bundle).reversed())
        try JSONSerialization.data(withJSONObject: reordered).write(to: receiptURL)
        #expect(throws: UpstreamTLCParityError.invalidOutcome("cached generated oracle receipt: fixture")) {
            _ = try UpstreamTLCParity.reuseGeneratedGraph(from: oracle, to: stale, id: "fixture",
                bundle: bundle, maximumStates: 100, pin: pin)
        }
        try JSONSerialization.data(withJSONObject: receipt).write(to: receiptURL)

        // Preserve the phase-missing diagnostic independently of graph content validation.
        try unsealed.write(to: reportURL, options: .atomic)
        try FileManager.default.removeItem(at: eventsURL)
        #expect(throws: UpstreamTLCParityError.invalidOutcome("missing generated oracle graph: fixture")) {
            _ = try UpstreamTLCParity.reuseGeneratedGraph(from: oracle, to: stale, id: "fixture",
                bundle: bundle, maximumStates: 100, pin: pin)
        }
        try Data([0x1f, 0x8b]).write(to: eventsURL)
        try FileManager.default.removeItem(at: oracle.appendingPathComponent("evidence-origin.json"))
        var freshReport = try JSONDecoder().decode(GeneratedTLCOracleReport.self,
            from: Data(contentsOf: oracle.appendingPathComponent("oracle.json")))
        freshReport.capture = try .init(in: graph)
        try JSONEncoder().encode(freshReport).write(to: oracle.appendingPathComponent("oracle.json"))
        let local = root.appendingPathComponent("local")
        #expect(try UpstreamTLCParity.reuseGeneratedGraph(from: oracle, to: local, id: "fixture", bundle: bundle, maximumStates: 100, pin: pin))
        #expect(!FileManager.default.fileExists(atPath: local.appendingPathComponent("evidence-origin.json").path))
        let events = graph.appendingPathComponent("graph-events.bin.gz")
        try Data([0, 0]).write(to: events, options: .atomic)
        #expect(throws: UpstreamTLCParityError.invalidOutcome("generated oracle capture digest: fixture")) {
            _ = try UpstreamTLCParity.reuseGeneratedGraph(from: oracle, to: stale, id: "fixture", bundle: bundle, maximumStates: 100, pin: pin)
        }
        var wrongPin = expectedPin
        wrongPin["jarSHA256"] = String(repeating: "0", count: 64)
        var wrongTool = receipt
        wrongTool["toolPin"] = wrongPin
        try JSONSerialization.data(withJSONObject: wrongTool).write(to: receiptURL)
        #expect(throws: UpstreamTLCParityError.invalidOutcome("cached generated oracle receipt: fixture")) {
            _ = try UpstreamTLCParity.reuseGeneratedGraph(
                from: oracle, to: root.appendingPathComponent("wrong-pin"),
                id: "fixture", bundle: bundle, maximumStates: 100, pin: pin)
        }
        var incomplete = receipt
        incomplete["invocation"] = ["exitStatus": 12,
            "arguments": ["-dump", "class,\(pin.bridgeClass)", "-workers", "1", "-fp", "1"]]
        try JSONSerialization.data(withJSONObject: incomplete).write(to: receiptURL)
        #expect(throws: UpstreamTLCParityError.invalidOutcome("cached generated oracle receipt: fixture")) {
            _ = try UpstreamTLCParity.reuseGeneratedGraph(
                from: oracle, to: root.appendingPathComponent("incomplete"),
                id: "fixture", bundle: bundle, maximumStates: 100, pin: pin)
        }
        try FileManager.default.removeItem(at: oracle)
        #expect(try Data(contentsOf: output.appendingPathComponent("graph-events.bin.gz"))
            == Data([0x1f, 0x8b]))
    }

    @Test("upstream evidence is bound to both module inputs and the exploration limit")
    func cacheKeyChangesWithReferenceOrLimit() throws {
        let scenario = try #require(modelValidationScenarios().first).scenario
        let rendered = try renderCorpusValidation(scenario)
        let pin = try testReferencePin()
        func reference(_ value: Int) -> TLAModuleBundle {
            .external(root: .init(name: "Reference", tla: "---- MODULE Reference ----\nX == \(value)\n====",
                                  cfg: "CHECK_DEADLOCK FALSE"))
        }
        func key(reference: TLAModuleBundle, limit: Int, cfgPin: String? = nil) throws -> String {
            try UpstreamTLCParity.cacheKey(id: "reference-case", rendered: rendered,
                reference: reference,
                expectedModuleSHA256: SHA256.hex(Data(reference.tla.utf8)),
                expectedCFGSHA256: cfgPin ?? SHA256.hex(Data(reference.cfg.utf8)),
                maximumStates: limit,
                decisive: false, pin: pin)
        }
        let baseline = try key(reference: reference(1), limit: 100)
        #expect(baseline == (try key(reference: reference(1), limit: 100)))
        #expect(baseline != (try key(reference: reference(2), limit: 100)))
        #expect(baseline != (try key(reference: reference(1), limit: 101)))
        #expect(throws: UpstreamTLCParityError.inputMismatch("reference-case")) {
            try key(reference: reference(1), limit: 100,
                cfgPin: SHA256.hex(Data("stale configuration".utf8)))
        }
    }
}
