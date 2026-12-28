import Foundation
import SwiftTLA

package enum ScenarioEvidenceComparison {
    package static func compare<Scenario: ModelValidationScenario>(
        scenario: Scenario, caseID: String, native: URL, oracle: URL,
        rendered supplied: any GraphSpecification, to directory: URL, spoolExecutable: URL? = nil,
        prepared: ValidationEvidenceComparison.GeneratedSpool? = nil, stateComparison: NativeStateComparison? = nil
    ) throws -> ValidationEvidenceComparisonReport {
        let rendered = try renderCorpusValidation(scenario, rendered: supplied)
        if case .simulation = scenario.checkingMode {
            guard stateComparison == nil else {
                throw ValidationEvidenceComparisonError.invalidEvidence("simulation has no state comparison")
            }
            return try compareSampled(scenario: scenario, caseID: caseID, rendered: rendered,
                native: native, oracle: oracle, to: directory)
        }
        let decoder = JSONDecoder()
        let swift = try decoder.decode(NativeValidationReport.self,
            from: Data(contentsOf: native.appendingPathComponent("report.json")))
        let tlc = try decoder.decode(GeneratedTLCOracleReport.self,
            from: Data(contentsOf: oracle.appendingPathComponent("oracle.json")))
        let coverage = try ScenarioCheckCoverage(scenario)
        if swift.initialEvaluationFailure == .violated || tlc.initialEvaluationFailure == .violated
            || swift.initialFault != nil || swift.startupInput != nil || tlc.startupCapture != nil {
            let result = try ValidationEvidenceComparison.compare(
                scenario: scenario, caseID: caseID, native: native, oracle: oracle, actions: rendered.actions,
                rendered: rendered, to: directory, stateComparison: stateComparison)
            try coverage.attach(to: directory.appendingPathComponent("comparison.json"))
            return result
        }
        let graphChecks = rendered.checkNames.intersection(
            rendered.invariantNames.union(rendered.reachabilityNames))
        let checkedBundle = try rendered.tlaBundle(checking: graphChecks,
            checkDeadlock: rendered.checksDeadlock)
        let checkFreeBundle = try rendered.tlaBundle(checking: [], checkDeadlock: false)
        let processURL = oracle.appendingPathComponent("tlc-graph/tlc-process.json")
        let process = try JSONSerialization.jsonObject(with: Data(contentsOf: processURL)) as? [String: Any]
        let inputs = process?["inputs"] as? [[String: String]]
        let inputPairs = inputs?.compactMap { input -> (String, String)? in
            guard input.count == 2, let file = input["file"], let hash = input["sha256"] else {
                return nil
            }
            return (file, hash)
        }
        guard process?["caseID"] as? String == caseID,
              let inputs, let inputPairs, inputPairs.count == inputs.count,
              Set(inputPairs.map(\.0)).count == inputPairs.count,
              let configuration = process?["configuration"] as? String else {
            throw ValidationEvidenceComparisonError.invalidEvidence("generated TLC graph input")
        }
        let inputMap = Dictionary(uniqueKeysWithValues: inputPairs)
        try verifyInitialEvaluationFailure(
            rendered: rendered, caseID: caseID, swift: swift, tlc: tlc,
            oracle: oracle, graphProcess: process)
        func matches(_ bundle: TLAModuleBundle) -> Bool {
            configuration == bundle.cfg && inputMap == Dictionary(uniqueKeysWithValues:
                bundleInputJSON(bundle).map { ($0["file"]!, $0["sha256"]!) })
        }
        let checkedMatches = matches(checkedBundle)
        let checkFreeMatches = tlc.graphComplete && matches(checkFreeBundle)
        guard checkedMatches || checkFreeMatches else {
            throw ValidationEvidenceComparisonError.invalidEvidence("generated TLC graph input")
        }
        if checkedMatches, tlc.graphComplete {
            let graphVerdictsMatch = graphChecks.allSatisfy { name in
                tlc.properties[name] == (rendered.reachabilityNames.contains(name) ? .unreachable : .satisfied)
            }
            guard graphVerdictsMatch,
                  !rendered.checksDeadlock || tlc.deadlock == .satisfied else {
                throw ValidationEvidenceComparisonError.invalidEvidence("completed TLC graph verdict")
            }
        }
        if checkFreeMatches && !checkedMatches &&
            !FileManager.default.fileExists(atPath: oracle.appendingPathComponent("tlc-check/tlc-process.json").path) {
            throw ValidationEvidenceComparisonError.invalidEvidence("missing checked TLC pass")
        }
        guard swift.scenario == scenario.name,
              swift.deadlockSelected == coverage.checksDeadlock,
              tlc.deadlockSelected == coverage.checksDeadlock,
              Set(swift.properties.keys) == Set(coverage.selectedProperties),
              Set(tlc.properties.keys) == Set(coverage.selectedProperties) else {
            throw ValidationEvidenceComparisonError.invalidEvidence("scenario check coverage")
        }
        if !coverage.checksDeadlock && (swift.deadlock != nil || tlc.deadlock != nil) {
            throw ValidationEvidenceComparisonError.invalidEvidence("unselected deadlock verdict")
        }
        if coverage.checksDeadlock && (swift.deadlock == nil || tlc.deadlock == nil) {
            throw ValidationEvidenceComparisonError.invalidEvidence("missing deadlock verdict")
        }
        let result = try ValidationEvidenceComparison.compare(
            scenario: scenario, caseID: caseID, native: native, oracle: oracle,
            actions: rendered.actions, rendered: rendered, to: directory, spoolExecutable: spoolExecutable,
            prepared: prepared, stateComparison: stateComparison)
        try coverage.attach(to: directory.appendingPathComponent("comparison.json"))
        guard result.result == .exact else { return result }
        for (property, expected) in scenario.expectations {
            guard let name = scenario.formalPropertyNames[property],
                  let nativeVerdict = swift.properties[name], nativeVerdict.satisfies(expected),
                  let oracleVerdict = tlc.properties[name], oracleVerdict.satisfies(expected) else {
                throw ValidationEvidenceComparisonError.invalidEvidence("scenario expected outcome")
            }
        }
        if let expected = scenario.deadlockExpectation {
            guard let nativeVerdict = swift.deadlock,
                  (nativeVerdict == .unavailable && !swift.graphComplete && expected == .satisfied
                    || nativeVerdict.satisfies(expected)) else {
                throw ValidationEvidenceComparisonError.invalidEvidence("scenario expected deadlock")
            }
            guard let oracleVerdict = tlc.deadlock,
                  (oracleVerdict == .unavailable && !tlc.graphComplete && expected == .satisfied
                    || oracleVerdict.satisfies(expected)) else {
                throw ValidationEvidenceComparisonError.invalidEvidence("scenario expected deadlock")
            }
        }
        return result
    }

    private static func compareSampled<Scenario: ModelValidationScenario>(
        scenario: Scenario, caseID: String, rendered: any GraphSpecification, native: URL, oracle: URL,
        to directory: URL
    ) throws -> ValidationEvidenceComparisonReport {
        guard case .simulation(let traces, let maximumDepth) = scenario.checkingMode else {
            throw ValidationEvidenceComparisonError.invalidEvidence("sampled scenario")
        }
        let decoder = JSONDecoder()
        let swift = try decoder.decode(NativeValidationReport.self,
            from: Data(contentsOf: native.appendingPathComponent("report.json")))
        let tlc = try decoder.decode(GeneratedTLCOracleReport.self,
            from: Data(contentsOf: oracle.appendingPathComponent("oracle.json")))
        let coverage = try ScenarioCheckCoverage(scenario)
        guard swift.schema == "swifttla.native-validation-report",
              tlc.schema == "swifttla.generated-tlc-oracle",
              tlc.caseID == caseID, swift.scenario == scenario.name,
              tlc.scenario == scenario.name, swift.maximumStates == tlc.maximumStates,
              !swift.graphComplete, !tlc.graphComplete, swift.search == nil,
              swift.initialEvaluationFailure == nil, tlc.initialEvaluationFailure == nil,
              Set(swift.properties.keys) == Set(coverage.selectedProperties),
              Set(tlc.properties.keys) == Set(coverage.selectedProperties),
              swift.deadlockSelected == coverage.checksDeadlock,
              tlc.deadlockSelected == coverage.checksDeadlock else {
            throw ValidationEvidenceComparisonError.invalidEvidence("sampled check coverage")
        }
        let bundle = try rendered.tlaBundle(checking: rendered.checkNames,
            checkDeadlock: rendered.checksDeadlock)
        let process = try JSONSerialization.jsonObject(with:
            Data(contentsOf: oracle.appendingPathComponent("tlc-graph/tlc-process.json"))) as? [String: Any]
        let inputs = process?["inputs"] as? [[String: String]]
        let pairs = inputs?.compactMap { input -> (String, String)? in
            guard input.count == 2, let file = input["file"], let hash = input["sha256"] else { return nil }
            return (file, hash)
        }
        let expectedInputs = Dictionary(uniqueKeysWithValues: bundleInputJSON(bundle).map {
            ($0["file"]!, $0["sha256"]!)
        })
        let invocation = process?["invocation"] as? [String: Any]
        let arguments = invocation?["arguments"] as? [String]
        let retainedPin = process?["toolPin"] as? [String: Any]
        let simulationArguments = GeneratedTLCOracle.simulationArguments(
            traces: traces, maximumDepth: maximumDepth)
        guard process?["caseID"] as? String == caseID,
              process?["configuration"] as? String == bundle.cfg,
              let inputs, let pairs, pairs.count == inputs.count,
              Set(pairs.map(\.0)).count == pairs.count,
              Dictionary(uniqueKeysWithValues: pairs) == expectedInputs,
              let arguments,
              let retainedPin,
              let tag = retainedPin["tag"] as? String,
              let commit = retainedPin["commit"] as? String,
              let jarSHA256 = retainedPin["jarSHA256"] as? String,
              let javaDistribution = retainedPin["javaDistribution"] as? String,
              let javaVersion = retainedPin["javaVersion"] as? String,
              let javaArchiveSHA256 = retainedPin["javaArchiveSHA256"] as? String,
              let bridgeClass = retainedPin["bridgeClass"] as? String,
              let bridgeSourceHashes = retainedPin["bridgeSourceHashes"] as? [String: String],
              let bridgeBinarySHA256 = retainedPin["bridgeBinarySHA256"] as? String,
              let start = arguments.firstIndex(of: "-simulate"),
              let end = arguments.firstIndex(of: "-config"), start < end,
              Array(arguments[start..<end]) == simulationArguments else {
            throw ValidationEvidenceComparisonError.invalidEvidence("sampled TLC input")
        }
        let pin = try TLCReferencePin(tag: tag, commit: commit, jarSHA256: jarSHA256,
            javaDistribution: javaDistribution, javaVersion: javaVersion,
            javaArchiveSHA256: javaArchiveSHA256, bridgeClass: bridgeClass,
            bridgeSourceHashes: bridgeSourceHashes, bridgeBinarySHA256: bridgeBinarySHA256)
        guard tlc.graphInputSHA256 == (try GeneratedTLCOracle.inputIdentity(
            bundle: bundle, pin: pin, arguments: simulationArguments, invocation: .propertyCheck)) else {
            throw ValidationEvidenceComparisonError.invalidEvidence("sampled TLC identity")
        }
        let difference: String?
        if swift.properties != tlc.properties || swift.deadlock != tlc.deadlock {
            difference = "selected sampled verdict"
        } else if scenario.expectations.contains(where: { entry in
            let (property, expected) = entry
            guard let name = scenario.formalPropertyNames[property] else { return true }
            return swift.properties[name]?.satisfies(expected) != true
        }) || (scenario.deadlockExpectation.map { swift.deadlock?.satisfies($0) != true } ?? false) {
            difference = "selected sampled counterexample absent"
        } else {
            try NativeValidationRunner.verifySampledWitness(
                scenario: scenario, caseID: caseID, report: swift, in: native)
            try TLCWitnessVerification.verifySampled(
                scenario: scenario, report: tlc, caseID: caseID, oracle: oracle,
                rendered: rendered)
            difference = nil
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let report = ValidationEvidenceComparisonReport(
            schema: "swifttla.validation-evidence-comparison", caseID: caseID,
            result: ComparisonResult(difference: difference), graphCompared: false, nativeSearch: nil,
            difference: difference, initialEvaluationFailure: nil,
            properties: swift.properties, deadlock: swift.deadlock,
            deadlockSelected: swift.deadlockSelected)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        try encoder.encode(report).write(to: directory.appendingPathComponent("comparison.json"), options: .atomic)
        try coverage.attach(to: directory.appendingPathComponent("comparison.json"))
        return report
    }

    static func verifyInitialEvaluationFailure(
        rendered: any GraphSpecification, caseID: String,
        swift: NativeValidationReport, tlc: GeneratedTLCOracleReport,
        oracle: URL, graphProcess: [String: Any]?
    ) throws {
        let retained = oracle.appendingPathComponent("tlc-initial-failure/tlc-process.json")
        guard let bundle = try rendered.initialEvaluationFailureBundle() else {
            guard swift.initialEvaluationFailure == nil, tlc.initialEvaluationFailure == nil,
                  !FileManager.default.fileExists(atPath: retained.path) else {
                throw ValidationEvidenceComparisonError.invalidEvidence("unexpected initial failure check")
            }
            return
        }
        guard FileManager.default.fileExists(atPath: retained.path) else {
            throw ValidationEvidenceComparisonError.invalidEvidence("missing initial failure TLC check")
        }
        let process = try JSONSerialization.jsonObject(with: Data(contentsOf: retained)) as? [String: Any]
        let inputs = process?["inputs"] as? [[String: String]]
        let inputPairs = inputs?.compactMap { input -> (String, String)? in
            guard input.count == 2, let file = input["file"], let hash = input["sha256"] else {
                return nil
            }
            return (file, hash)
        }
        guard swift.initialEvaluationFailure != nil,
              let verdict = tlc.initialEvaluationFailure,
              verdict == .satisfied || verdict == .violated,
              let process,
              process["caseID"] as? String == caseID,
              process["configuration"] as? String == bundle.cfg,
              let inputs, let inputPairs,
              inputs.count == bundle.files.count + 1,
              Set(inputs.compactMap { $0["file"] }).count == inputs.count,
              inputPairs.count == inputs.count,
              Dictionary(uniqueKeysWithValues: inputPairs) == Dictionary(uniqueKeysWithValues:
                  bundleInputJSON(bundle).map { ($0["file"]!, $0["sha256"]!) }),
              let pin = process["toolPin"] as? NSDictionary,
              graphProcess == nil || pin.isEqual(graphProcess?["toolPin"]),
              let invocation = process["invocation"] as? [String: Any],
              invocation["exitStatus"] as? Int == (verdict == .satisfied ? 0 : 10),
              (try? GeneratedTLCOracle.initialFailureVerdict(
                  outcome: verdict == .satisfied ? .completed : .assumptionViolation,
                  retained: oracle.appendingPathComponent("tlc-initial-failure"),
                  module: bundle.root.name)) == verdict,
              let arguments = invocation["arguments"] as? [String],
              arguments.contains("-workers"), arguments.contains("-fp"),
              !arguments.contains("-simulate") else {
            throw ValidationEvidenceComparisonError.invalidEvidence("initial failure TLC input or outcome")
        }
        guard verdict == .violated else { return }
        guard let recording = try rendered.initialEvaluationFailureBundle(capturingRecord: true), recording.cfg == bundle.cfg,
              swift.startupInput == (try rendered.startupIdentity()),
              let fields = process["toolPin"] as? [String: Any],
              let tag = fields["tag"] as? String, let commit = fields["commit"] as? String,
              let jar = fields["jarSHA256"] as? String, let archive = fields["javaArchiveSHA256"] as? String,
              let distribution = fields["javaDistribution"] as? String, let version = fields["javaVersion"] as? String,
              let bridge = fields["bridgeClass"] as? String, let binary = fields["bridgeBinarySHA256"] as? String,
              let sources = fields["bridgeSourceHashes"] as? [String: String],
              let main = arguments.firstIndex(of: "org.swifttla.conformance.TLCEvaluationOutput"),
              arguments[..<main].contains(where: { $0.hasPrefix("-Dswifttla.tlc.evaluation.path=") }),
              let config = arguments.firstIndex(of: "-config"), main + 8 == config, config >= 4,
              arguments[main + 1] == "-dumpTrace", arguments[main + 2] == "json",
              config + 3 == arguments.count,
              URL(fileURLWithPath: arguments[config + 1]).lastPathComponent == bundle.root.name + ".cfg",
              URL(fileURLWithPath: arguments[config + 2]).lastPathComponent == bundle.root.name + ".tla",
              Array(arguments[(config - 4)..<config]) == ["-workers", "1", "-fp", "1"] else {
            throw ValidationEvidenceComparisonError.invalidEvidence("unbound initial evaluation evidence")
        }
        let bound = try TLCReferencePin(tag: tag, commit: commit, jarSHA256: jar,
            javaDistribution: distribution, javaVersion: version, javaArchiveSHA256: archive,
            bridgeClass: bridge, bridgeSourceHashes: sources, bridgeBinarySHA256: binary)
        guard tlc.graphInputSHA256 == (try GeneratedTLCOracle.inputIdentity(
            bundle: bundle, pin: bound, arguments: ["-workers", "1", "-fp", "1"],
            invocation: .propertyCheck, captureEvaluations: true)) else {
            throw ValidationEvidenceComparisonError.invalidEvidence("initial failure tool or input identity")
        }
        let startup = oracle.appendingPathComponent("tlc-initial-failure")
        guard let saved = tlc.startupCapture,
              try GeneratedTLCOracleReport.StartupCapture(in: startup) == saved else {
            throw ValidationEvidenceComparisonError.invalidEvidence("stale initial failure capture")
        }
        let events = try GeneratedTLCOracle.initialEvents(in: startup, bundle: bundle)
        guard let fault = swift.initialFault, try events.contains(fault.formalEvent()) else {
            throw ValidationEvidenceComparisonError.invalidEvidence("initial failure record does not match TLC")
        }
    }
}
