import PortTestScope
import Crypto
import Foundation
import Testing
import SwiftTLA
import SwiftTLACompiler
@testable import UpstreamParity

@Suite(PublishedPortsScope())
struct ValidationEvidenceComparisonTests {
    private let actions = [
        RenderedAction(sourceName: "advance", arguments: [], renderedName: "advance"),
        RenderedAction(sourceName: "Other", arguments: [], renderedName: "Other")
    ]

    private func checkedPosition() throws -> PositionProjection {
        let scenario = try #require(SelectedChecksModel.scenarios().last)
        return try #require(renderCorpusValidation(scenario).positionProjection)
    }

    @Test("view graphs compare exact identity keys while retaining distinct full representatives")
    func viewGraphRepresentatives() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = root.appendingPathComponent("first.bin.gz")
        let second = root.appendingPathComponent("second.bin.gz")
        let missing = root.appendingPathComponent("missing.bin.gz")
        try writeGzip(tlcGraph(edgeCount: 1, viewRepresentativeOffset: 0), to: first)
        try writeGzip(tlcGraph(edgeCount: 1, reverseStates: true,
            viewRepresentativeOffset: 10), to: second)
        try writeGzip(tlcGraph(edgeCount: 1, viewRepresentativeOffset: 0,
            omitViewRepresentative: true), to: missing)
        #expect(try ValidationEvidenceComparison.compareTLCGraphs(caseID: "fixture",
            generated: first, reference: second, actions: [actions[0]], in: root, maximumGeneratedStates: 2) == nil)
        #expect(throws: ValidationEvidenceComparisonError.invalidEvidence("missing view representative")) {
            try ValidationEvidenceComparison.compareTLCGraphs(caseID: "fixture",
                generated: missing, reference: second, actions: [actions[0]], in: root, maximumGeneratedStates: 2)
        }
    }

    @Test("A positional vote matches its declared fields and rejects reversed field order")
    func referenceRecordFieldsPreserveGraphIdentity() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }

        let token = try #require(TLAStateProjection.Token(validating: "inboxes"))
        func snapshot(_ votes: Set<TLAValue>) throws -> Data {
            try CanonicalBinaryState.encode(TLAStateProjection(validating: [
                .init(token: token, value: .tuple([.set(votes)]))
            ]))
        }
        let empty = try snapshot([])
        let published = try snapshot([.tuple([.int(1), .string("yes")]), .tuple([.int(2), .string("no")])])
        let port = try snapshot([.record(["sender": .int(1), "echo": .string("yes")]),
                                 .record(["sender": .int(2), "echo": .string("no")])])
        let reference = root.appendingPathComponent("reference.bin.gz")
        let generated = root.appendingPathComponent("generated.bin.gz")
        try writeGzip(tlcGraph(edgeCount: 1, stateKeys: [empty, published]), to: reference)
        try writeGzip(tlcGraph(edgeCount: 1, stateKeys: [empty, port]), to: generated)
        for (fields, matches) in [(["sender", "echo"], true), (["echo", "sender"], false)] {
            let catalog = PortCatalog(referenceTuples: ["fixture": ["inboxes": .init(in: [.sequence, .set], fields: fields)]])
            let difference = try PortCatalog.$current.withValue(catalog) {
                try ValidationEvidenceComparison.compareTLCGraphs(caseID: "fixture",
                    generated: generated, reference: reference, actions: [actions[0]], in: root, maximumGeneratedStates: 2)
            }
            #expect((difference == nil) == matches)
        }
    }

    @Test("binary producers compare the complete labeled graph")
    func completeGraphMatches() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let result = try compare(root)
        #expect(result.result == .exact)
        #expect(result.graphCompared)
        #expect(result.difference == nil)
        let coverage = try coverage(root)
        #expect(coverage.selectedProperties.isEmpty)
        #expect(coverage.omittedProperties == ["InitiallyZero", "Reached", "Safe", "StaysZero"])
        #expect(!coverage.coversCompleteScenario)
    }

    @Test("Exhaustive and decisive verification reject altered or missing native search scope", arguments: [false, true])
    func checksNativeSearchScope(graphComplete: Bool) throws {
        let root = try fixture(graphComplete: graphComplete, tlcExitStatus: graphComplete ? 0 : 12)
        defer { try? FileManager.default.removeItem(at: root) }
        let native = root.appendingPathComponent("native")
        let path = native.appendingPathComponent("report.json")
        let original = try Data(contentsOf: path)
        var object = try #require(JSONSerialization.jsonObject(with: original) as? [String: Any])
        let name = try #require(object["scenario"] as? String)
        let scenario = try #require(SelectedChecksModel.scenarios().first { $0.name == name })
        let oracle = root.appendingPathComponent("oracle")
        let expected = NativeValidationSearch.expected(for: scenario, stateComparison: nil)
        let rendered = try renderCorpusValidation(scenario)
        let baseline = try ValidationEvidenceComparison.compare(scenario: scenario, caseID: "fixture",
            native: native, oracle: oracle, actions: actions, rendered: rendered, to: root.appendingPathComponent("baseline"))
        #expect(baseline.result == .exact)
        #expect(baseline.nativeSearch == expected)
        let otherPolicy: NativeStateComparison = expected.comparison == .exact ? .fingerprint64 : .exact
        let changedScopes: [[String: String]?] = [
            ["identity": "view", "comparison": expected.comparison.rawValue],
            ["identity": expected.identity.rawValue, "comparison": otherPolicy.rawValue],
            nil
        ]
        for scope in changedScopes {
            if let scope {
                object["search"] = scope
            } else {
                object.removeValue(forKey: "search")
            }
            try JSONSerialization.data(withJSONObject: object).write(to: path)
            #expect(throws: ValidationEvidenceComparisonError.invalidEvidence("native search scope")) {
                try ValidationEvidenceComparison.compare(scenario: scenario, caseID: "fixture",
                    native: native, oracle: oracle, actions: actions, rendered: rendered, to: root.appendingPathComponent("rejected"))
            }
        }
        object["search"] = ["identity": expected.identity.rawValue, "comparison": otherPolicy.rawValue]
        try JSONSerialization.data(withJSONObject: object).write(to: path)
        let overridden = try ValidationEvidenceComparison.compare(scenario: scenario, caseID: "fixture",
            native: native, oracle: oracle, actions: actions, rendered: rendered, to: root.appendingPathComponent("overridden"),
            stateComparison: otherPolicy)
        #expect(overridden.nativeSearch?.comparison == otherPolicy)
    }

    @Test("matching complete graphs must fit the generated TLC state budget", arguments: [1, 2])
    func completeGeneratedGraphHonorsStateBudget(maximumStates: Int) throws {
        let root = try fixture(maximumStates: maximumStates)
        defer { try? FileManager.default.removeItem(at: root) }
        if maximumStates == 2 {
            let comparison = try compare(root)
            #expect(comparison.result == .exact)
            #expect(comparison.graphCompared)
        } else {
            #expect(throws: ValidationEvidenceComparisonError.generatedTLCStateLimitExceeded(
                maximumStates: 1, observedStates: 2)) {
                _ = try compare(root)
            }
            #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("comparison/comparison.json").path))
        }
    }

    @Test("the combined comparison checks the case limit before preparing a shared graph")
    func sharedGeneratedSpoolRequiresRequestedStateLimit() throws {
        let root = try fixture(maximumStates: 2)
        defer { try? FileManager.default.removeItem(at: root) }
        let native = root.appendingPathComponent("native")
        let oracle = root.appendingPathComponent("oracle")

        let standalone = try compare(root)
        #expect(standalone.result == .exact)
        #expect(standalone.graphCompared)
        _ = try ValidationEvidenceComparison.GeneratedSpool(native: native, oracle: oracle, caseID: "fixture",
            maximumStates: 2, actions: actions, directory: root.appendingPathComponent("matching"))

        let rejected = root.appendingPathComponent("stale")
        #expect(throws: ValidationEvidenceComparisonError.invalidEvidence(
            "state limit mismatch: requested 1, native 2, generated TLC 2")) {
            try ValidationEvidenceComparison.GeneratedSpool(native: native, oracle: oracle, caseID: "fixture",
                maximumStates: 1, actions: actions, directory: rejected)
        }
        #expect(!FileManager.default.fileExists(atPath: rejected.path))
    }

    @Test("a prepared generated graph cannot survive replacement at the same path")
    func preparedSpoolRejectsReplacedGraph() throws {
        let root = try fixture(maximumStates: 2)
        defer { try? FileManager.default.removeItem(at: root) }
        let native = root.appendingPathComponent("native")
        let oracle = root.appendingPathComponent("oracle")
        let prepared = try ValidationEvidenceComparison.GeneratedSpool(native: native, oracle: oracle, caseID: "fixture",
            maximumStates: 2, actions: actions, position: checkedPosition(), directory: root.appendingPathComponent("prepared"))
        try writeGzip(tlcGraph(edgeCount: 1, actionName: "Other"),
            to: oracle.appendingPathComponent("tlc-graph/graph-events.bin.gz"))
        #expect(throws: ValidationEvidenceComparisonError.invalidEvidence("prepared generated graph changed")) {
            try compare(root, actions: actions, prepared: prepared)
        }
    }

    @Test("procedure source names map to emitted native and TLC action names")
    func procedureActionAliasMatches() throws {
        let root = try fixture(nativeAction: "enter", tlcAction: "enter")
        defer { try? FileManager.default.removeItem(at: root) }
        let alias = RenderedAction(sourceName: "procedure.copy.enter", emittedBaseName: "enter",
            arguments: [], renderedName: "enter")
        #expect(try compare(root, actions: [alias]).result == .exact)
    }

    @Test("matching reports cannot omit a selected property and claim parity")
    func missingSelectedVerdictsFail() throws {
        let root = try fixture(scenarioName: "Selected", omitSelectedVerdicts: true)
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(throws: ValidationEvidenceComparisonError.self) { _ = try compare(root) }
    }

    @Test("a completed checked TLC graph cannot claim an early safety or deadlock violation")
    func completedCheckedGraphCannotClaimViolation() throws {
        let root = try fixture(scenarioName: "All", skipCheckedPass: true)
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(throws: ValidationEvidenceComparisonError.invalidEvidence("completed TLC graph verdict")) {
            _ = try compare(root)
        }
    }

    @Test("a complete graph can match an explicit subset without claiming full scenario coverage")
    func selectedVerdictsMatch() throws {
        let root = try fixture(scenarioName: "Selected")
        defer { try? FileManager.default.removeItem(at: root) }
        let result = try compare(root)
        #expect(result.result == .exact)
        #expect(result.graphCompared)
        let coverage = try coverage(root)
        #expect(coverage.selectedProperties == ["Reached", "Safe"])
        #expect(coverage.omittedProperties == ["InitiallyZero", "StaysZero"])
        #expect(!coverage.coversCompleteScenario)
    }

    @Test("cached matching verdicts cannot override the scenario's expected outcome")
    func staleExpectedOutcomeFails() throws {
        let root = try fixture(scenarioName: "Selected")
        defer { try? FileManager.default.removeItem(at: root) }
        for path in ["native/report.json", "oracle/oracle.json"] {
            let url = root.appendingPathComponent(path)
            var report = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
            var properties = try #require(report["properties"] as? [String: String])
            properties["Safe"] = "violated"
            report["properties"] = properties
            try JSONSerialization.data(withJSONObject: report).write(to: url)
        }
        #expect(throws: ValidationEvidenceComparisonError.invalidEvidence("scenario expected outcome")) {
            _ = try compare(root)
        }
        let report = try #require(JSONSerialization.jsonObject(with: Data(contentsOf:
            root.appendingPathComponent("comparison/comparison.json"))) as? [String: Any])
        #expect(report["result"] as? String == "exact")
        #expect(report["graphCompared"] as? Bool == true)
    }

    @Test("cached TLC graph evidence must name the current generated input and configuration")
    func staleGeneratedGraphInputFails() throws {
        for mismatch in ["source", "configuration"] {
            let root = try fixture()
            defer { try? FileManager.default.removeItem(at: root) }
            let url = root.appendingPathComponent("oracle/tlc-graph/tlc-process.json")
            var process = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
            if mismatch == "source" {
                var inputs = try #require(process["inputs"] as? [[String: String]])
                inputs[0]["sha256"] = String(repeating: "0", count: 64)
                process["inputs"] = inputs
            } else {
                process["configuration"] = "CHECK_DEADLOCK FALSE"
            }
            try JSONSerialization.data(withJSONObject: process).write(to: url)
            #expect(throws: ValidationEvidenceComparisonError.invalidEvidence("generated TLC graph input")) {
                _ = try compare(root)
            }
        }
    }

    @Test("a check-free graph requires the retained checked pass")
    func completeCheckFreeGraphRequiresCheckedPass() throws {
        let root = try fixture(scenarioName: "Selected")
        defer { try? FileManager.default.removeItem(at: root) }
        let checked = root.appendingPathComponent("oracle/tlc-check")
        let saved = root.appendingPathComponent("checked-pass-backup")
        try FileManager.default.moveItem(at: checked, to: saved)
        #expect(throws: ValidationEvidenceComparisonError.invalidEvidence("missing checked TLC pass")) {
            _ = try compare(root)
        }
        try FileManager.default.moveItem(at: saved, to: checked)
        #expect(try compare(root).graphCompared)
    }

    @Test("a verdict for a disabled deadlock check cannot establish parity")
    func unselectedDeadlockVerdictFails() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        for path in ["native/report.json", "oracle/oracle.json"] {
            let url = root.appendingPathComponent(path)
            var report = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
            report["deadlock"] = "satisfied"
            try JSONSerialization.data(withJSONObject: report).write(to: url)
        }
        #expect(throws: ValidationEvidenceComparisonError.self) { _ = try compare(root) }
    }

    @Test("a selected deadlock check requires a verdict even after an early counterexample")
    func missingSelectedDeadlockVerdictFails() throws {
        for graphComplete in [true, false] {
            let root = try fixture(graphComplete: graphComplete,
                tlcExitStatus: graphComplete ? 0 : 12,
                scenarioName: "All")
            defer { try? FileManager.default.removeItem(at: root) }
            for path in ["native/report.json", "oracle/oracle.json"] {
                let url = root.appendingPathComponent(path)
                var report = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
                report.removeValue(forKey: "deadlock")
                try JSONSerialization.data(withJSONObject: report).write(to: url)
            }
            #expect(throws: ValidationEvidenceComparisonError.self) { _ = try compare(root) }
        }
    }

    @Test("a changed state fails despite matching counts")
    func differentStateFails() throws {
        let root = try fixture(nativeTarget: 2)
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(try compare(root).difference == "complete state set")
    }

    @Test("a changed endpoint or action label fails despite matching counts")
    func differentLabeledEdgeFails() throws {
        for (target, action) in [(UInt64(1), "advance"), (0, "advance"), (1, "Other")] {
            let root = try fixture(nativeEdgeTarget: target, nativeAction: action)
            defer { try? FileManager.default.removeItem(at: root) }
            let oracle = root.appendingPathComponent("oracle")
            let prepared = try ValidationEvidenceComparison.GeneratedSpool(native: root.appendingPathComponent("native"),
                oracle: oracle, caseID: "fixture", maximumStates: 100, actions: actions,
                position: checkedPosition(), directory: root.appendingPathComponent("shared"))
            let difference = try compare(root, actions: actions, prepared: prepared).difference
            #expect(difference == (target == 1 && action == "advance" ? nil : "complete labeled edge set"))
            let reference = try fixture(tlcAction: action, checked: false)
            defer { try? FileManager.default.removeItem(at: reference) }
            let upstream = try ValidationEvidenceComparison.compareTLCGraphs(caseID: "fixture",
                generated: oracle.appendingPathComponent("tlc-graph/graph-events.bin.gz"),
                reference: reference.appendingPathComponent("oracle/tlc-graph/graph-events.bin.gz"),
                actions: actions, in: root, maximumGeneratedStates: 2, prepared: prepared, position: checkedPosition())
            #expect(upstream == (action == "advance" ? nil : "complete labeled edge set"))
            #expect(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("shared").path).isEmpty)
        }
    }

    @Test("repeated transitions count as one labeled graph edge")
    func duplicateEdgesHaveSetSemantics() throws {
        let root = try fixture(edgeCount: 2)
        defer { try? FileManager.default.removeItem(at: root) }
        try writeGzip(tlcGraph(edgeCount: 1, checked: true),
            to: root.appendingPathComponent("oracle/tlc-graph/graph-events.bin.gz"))
        #expect(try compare(root).result == .exact)
    }

    @Test("edges from both source states remain part of the complete graph")
    func multipleSourcesRemainDistinct() throws {
        let matching = try fixture(reverseEdge: true)
        defer { try? FileManager.default.removeItem(at: matching) }
        #expect(try compare(matching).result == .exact)

        let missing = try fixture(reverseEdge: true)
        defer { try? FileManager.default.removeItem(at: missing) }
        try writeGzip(tlcGraph(edgeCount: 1, checked: true),
            to: missing.appendingPathComponent("oracle/tlc-graph/graph-events.bin.gz"))
        #expect(try compare(missing).difference == "complete labeled edge set")
    }

    @Test("distant edge sources remain part of the complete graph")
    func distantSourceEdgeRemainsDistinct() throws {
        let root = try fixture(stateCount: 65)
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(try compare(root).result == .exact)

        try writeGzip(tlcGraph(edgeCount: 1, stateCount: 65, lastEdgeTarget: 63, checked: true),
            to: root.appendingPathComponent("oracle/tlc-graph/graph-events.bin.gz"))
        try FileManager.default.removeItem(at: root.appendingPathComponent("comparison"))
        #expect(try compare(root).difference == "complete labeled edge set")
    }

    @Test("a changed initial state fails despite matching state and edge sets")
    func differentInitialFails() throws {
        let root = try fixture(nativeInitial: 1)
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(try compare(root).difference == "initial state set")
    }

    @Test("a damaged binary footer is rejected")
    func corruptFooterFails() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("oracle/tlc-graph/graph-events.bin.gz")
        var bytes = try readGzip(url)
        bytes[bytes.count - 1] ^= 1
        try writeGzip(bytes, to: url)
        #expect(throws: ValidationEvidenceComparisonError.self) { _ = try compare(root) }
    }

    @Test("a malformed complete value is rejected even with a valid footer digest")
    func malformedStateFails() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("native/machine.bin.gz")
        var bytes = try readGzip(url)
        let key = try #require(bytes.range(of: Data("STLASV01".utf8)))
        bytes[key.lowerBound + 17] = 0xff
        let footer = bytes.count - (1 + 8 * 8 + 1 + 32)
        bytes.replaceSubrange((bytes.count - 32)..<bytes.count,
            with: Data(Crypto.SHA256.hash(data: bytes[..<footer])))
        try writeGzip(bytes, to: url)
        #expect(throws: ValidationEvidenceComparisonError.self) { _ = try compare(root) }
    }

    @Test("a truncated binary stream cannot establish parity")
    func truncatedEvidenceFails() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("oracle/tlc-graph/graph-events.bin.gz")
        var bytes = try Data(contentsOf: url)
        bytes.removeLast()
        try bytes.write(to: url)
        #expect(throws: BinaryGraphEvidenceError.self) { _ = try compare(root) }
    }

    @Test("a failed TLC process cannot certify a partial counterexample")
    func failedPartialProcessFails() throws {
        let root = try fixture(graphComplete: false, tlcExitStatus: 124)
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(throws: ValidationEvidenceComparisonError.self) { _ = try compare(root) }
    }

    @Test("a deadlock exit must agree with the reported deadlock verdict")
    func mismatchedPartialProcessFails() throws {
        let root = try fixture(graphComplete: false, tlcExitStatus: 11)
        defer { try? FileManager.default.removeItem(at: root) }
        for path in ["native/report.json", "oracle/oracle.json"] {
            let url = root.appendingPathComponent(path)
            var report = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
            report["deadlock"] = "satisfied"
            try JSONSerialization.data(withJSONObject: report).write(to: url)
        }
        #expect(throws: ValidationEvidenceComparisonError.invalidEvidence("TLC process outcome")) {
            _ = try compare(root)
        }
    }

    @Test("a decisive safety exit can certify verdict parity without claiming graph parity")
    func decisivePartialProcessComparesVerdicts() throws {
        let root = try fixture(graphComplete: false, tlcExitStatus: 12)
        defer { try? FileManager.default.removeItem(at: root) }
        let scenario = try #require(SelectedChecksModel.scenarios().first { $0.name == "All" })
        let result = try ValidationEvidenceComparison.compare(
            scenario: scenario, caseID: "fixture", native: root.appendingPathComponent("native"),
            oracle: root.appendingPathComponent("oracle"), actions: actions,
            to: root.appendingPathComponent("raw-comparison"))
        #expect(result.result == .exact)
        #expect(!result.graphCompared)
        #expect(result.deadlock == .unavailable)
        #expect(throws: ValidationEvidenceComparisonError.invalidEvidence("scenario expected deadlock")) {
            _ = try compare(root)
        }
    }

    @Test("a native decisive event must name the reported failed property")
    func nativeDecisiveEventMatchesReport() throws {
        let root = try fixture(graphComplete: false, tlcExitStatus: 12,
            nativeFailureProperty: "Unselected")
        defer { try? FileManager.default.removeItem(at: root) }
        let scenario = try #require(SelectedChecksModel.scenarios().first { $0.name == "All" })
        #expect(throws: ValidationEvidenceComparisonError.invalidEvidence("native decisive witness")) {
            _ = try ValidationEvidenceComparison.compare(
                scenario: scenario, caseID: "fixture", native: root.appendingPathComponent("native"),
                oracle: root.appendingPathComponent("oracle"), actions: actions,
                to: root.appendingPathComponent("raw-comparison"))
        }
    }

    @Test("a native evaluation failure cannot be admitted as a safety counterexample")
    func unmatchedNativeEvaluationFailureFails() throws {
        let scenario = try #require(SelectedChecksModel.scenarios().first { $0.name == "All" })
        for reason in [NativeMachineEvaluationError.noSatisfyingChoice,
                       .integerOverflow(.addition, operands: [Int.max, 1])] {
            let root = try fixture(graphComplete: false, tlcExitStatus: 12,
                nativeEvaluationFailure: reason)
            defer { try? FileManager.default.removeItem(at: root) }
            #expect(throws: ValidationEvidenceComparisonError.invalidEvidence("unmatched native evaluation failure")) {
                _ = try ValidationEvidenceComparison.compare(
                    scenario: scenario, caseID: "fixture", native: root.appendingPathComponent("native"),
                    oracle: root.appendingPathComponent("oracle"), actions: actions,
                    to: root.appendingPathComponent("raw-comparison"))
            }
        }
    }

    @Test("a partial result without a TLC trace cannot be exact")
    func partialWitnessIsRequired() throws {
        let root = try fixture(graphComplete: false, tlcExitStatus: 12)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.removeItem(at: root.appendingPathComponent("oracle/tlc-graph/counterexample.json"))
        #expect(throws: ValidationEvidenceComparisonError.self) { _ = try compare(root) }
    }

    @Test("a TLC counterexample with an impossible transition cannot certify parity")
    func impossiblePartialWitnessFails() throws {
        let root = try fixture(graphComplete: false, tlcExitStatus: 12)
        defer { try? FileManager.default.removeItem(at: root) }
        let trace = root.appendingPathComponent("oracle/tlc-graph/counterexample.json")
        try counterexample(reaching: 2).write(to: trace)
        #expect(throws: TLCTraceError.invalidState(1)) { _ = try compare(root) }
    }

    @Test("a complete graph does not excuse an impossible retained TLC counterexample")
    func impossibleCheckedWitnessFails() throws {
        let root = try fixture(scenarioName: "All")
        defer { try? FileManager.default.removeItem(at: root) }
        let checked = root.appendingPathComponent("oracle/tlc-check")
        try counterexample(reaching: 2).write(to: checked.appendingPathComponent("counterexample.json"))
        #expect(throws: TLCTraceError.invalidState(1)) { _ = try compare(root) }
    }

    @Test("early reachability and deadlock witnesses replay against generated transitions")
    func otherPartialWitnessesReplay() throws {
        let root = try fixture(graphComplete: false, tlcExitStatus: 12)
        defer { try? FileManager.default.removeItem(at: root) }
        let scenario = try #require(SelectedChecksModel.scenarios().first)
        let rendered = try renderCorpusValidation(scenario)
        let oracle = root.appendingPathComponent("oracle")
        let reportURL = oracle.appendingPathComponent("oracle.json")
        let stdout = oracle.appendingPathComponent("tlc-graph/logs/tlc.stdout.log")
        try Data("Error: Invariant Reached_unreached is violated.\n".utf8).write(to: stdout)
        let reachability = try JSONDecoder().decode(GeneratedTLCOracleReport.self,
            from: Data(contentsOf: reportURL))
        try TLCWitnessVerification.verifyPartial(scenario: scenario, report: reachability,
            exitStatus: 12, oracle: oracle, rendered: rendered)

        var deadlockJSON = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: reportURL)) as? [String: Any])
        deadlockJSON["deadlock"] = "violated"
        let deadlock = try JSONDecoder().decode(GeneratedTLCOracleReport.self,
            from: JSONSerialization.data(withJSONObject: deadlockJSON))
        try TLCWitnessVerification.verifyPartial(scenario: scenario, report: deadlock,
            exitStatus: 11, oracle: oracle, rendered: rendered)
    }

    @Test("binary spools retain all edges across buffered reads")
    func binarySpoolsAcrossBatches() throws {
        let root = try fixture(edgeCount: 60_000)
        defer { try? FileManager.default.removeItem(at: root) }
        let spool = root.appendingPathComponent("tlc-spool")
        try FileManager.default.createDirectory(at: spool, withIntermediateDirectories: false)
        try ValidationEvidenceComparison.writeTLCSpool(
            root.appendingPathComponent("oracle/tlc-graph/graph-events.bin.gz"),
            caseID: "fixture", actions: actions, in: spool)
        let manifest = try #require(JSONSerialization.jsonObject(with:
            Data(contentsOf: spool.appendingPathComponent("spool.json"))) as? [String: Any])
        #expect(manifest["stateCount"] as? Int == 2)
        #expect(manifest["edgeCount"] as? Int == 60_000)
        #expect(try Data(contentsOf: spool.appendingPathComponent("edges.raw")).count == 720_000)
        let nativeSpool = root.appendingPathComponent("native-spool")
        try FileManager.default.createDirectory(at: nativeSpool, withIntermediateDirectories: false)
        try ValidationEvidenceComparison.writeNativeSpool(
            root.appendingPathComponent("native/machine.bin.gz"), caseID: "fixture",
            expectedComplete: true, actions: actions, in: nativeSpool)
        #expect(try Data(contentsOf: nativeSpool.appendingPathComponent("edges.raw")).count == 720_000)
        #expect(try compare(root).result == .exact)
    }

    @Test("two TLC runs compare full states despite different fingerprint IDs")
    func tlcGraphsMatchByValue() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let generated = root.appendingPathComponent("generated.bin")
        let reference = root.appendingPathComponent("reference.bin")
        try tlcGraph(edgeCount: 1).write(to: generated)
        try tlcGraph(edgeCount: 1, source: 303, target: 404, reverseStates: true).write(to: reference)
        #expect(try ValidationEvidenceComparison.compareTLCGraphs(caseID: "fixture",
            generated: generated, reference: reference, actions: actions, in: root, maximumGeneratedStates: 2) == nil)
    }

    @Test("a reference with one unnamed Next compares transitions without labels")
    func unnamedReferenceComparesTransitions() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let generated = root.appendingPathComponent("generated.bin")
        let reference = root.appendingPathComponent("reference.bin")
        let location = "<Next line 2, col 1 to line 2, col 10 of module Example>"
        try tlcGraph(edgeCount: 1).write(to: generated)
        try tlcGraph(edgeCount: 1, actionName: "Next", actionLocation: location).write(to: reference)
        func compare(unnamed: Set<String>) throws -> String? {
            try PortCatalog.$current.withValue(PortCatalog(unnamedReferenceActions: unnamed)) {
                try ValidationEvidenceComparison.compareTLCGraphs(caseID: "fixture",
                    generated: generated, reference: reference, actions: actions, in: root, maximumGeneratedStates: 2)
            }
        }
        #expect(try compare(unnamed: ["fixture"]) == nil)
        #expect(throws: ValidationEvidenceComparisonError.invalidEvidence(
            "unnamed TLC action Next in a reference whose case lists no merged actions")) {
            try compare(unnamed: ["other"])
        }
        try tlcGraph(edgeCount: 1, actionName: "Next", actionLocation: location, reverseEdge: true).write(to: reference)
        #expect(try compare(unnamed: ["fixture"]) == "complete labeled edge set")
        try tlcGraph(edgeCount: 1).write(to: reference)
        #expect(throws: ValidationEvidenceComparisonError.invalidEvidence("named action advance in a reference listed as unnamed")) {
            try compare(unnamed: ["fixture"])
        }
    }

    @Test("an unnamed reference whose next-state relation has another name needs exactly that name")
    func unnamedReferenceWithAnotherNextName() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let generated = root.appendingPathComponent("generated.bin")
        let reference = root.appendingPathComponent("reference.bin")
        try tlcGraph(edgeCount: 1).write(to: generated)
        func compare(_ name: String, declared: [String: String]) throws -> String? {
            let location = "<\(name) line 2, col 1 to line 2, col 10 of module Example>"
            try tlcGraph(edgeCount: 1, actionName: name, actionLocation: location).write(to: reference)
            return try PortCatalog.$current.withValue(
                PortCatalog(unnamedReferenceActions: ["fixture"], referenceNextNames: declared)) {
                try ValidationEvidenceComparison.compareTLCGraphs(caseID: "fixture",
                    generated: generated, reference: reference, actions: actions, in: root, maximumGeneratedStates: 2)
            }
        }
        #expect(try compare("HNext", declared: ["fixture": "HNext"]) == nil)
        #expect(throws: ValidationEvidenceComparisonError.invalidEvidence("named action HNext in a reference listed as unnamed")) {
            try compare("HNext", declared: [:])
        }
        #expect(throws: ValidationEvidenceComparisonError.invalidEvidence("named action Next in a reference listed as unnamed")) {
            try compare("Next", declared: ["fixture": "HNext"])
        }
    }

    // The port steps `advance` from 101 to 202 and `Other` from 202 back to 101; the reference leaves `advance` unnamed.
    private func mergedComparison(
        port: Data, reference: Data, merged: Set<String>?, in root: URL
    ) throws -> String? {
        let generated = root.appendingPathComponent("generated.bin")
        let referenceURL = root.appendingPathComponent("reference.bin")
        try port.write(to: generated)
        try reference.write(to: referenceURL)
        return try PortCatalog.$current.withValue(PortCatalog(mergedReferenceActions: merged.map { ["fixture": $0] } ?? [:])) {
            try ValidationEvidenceComparison.compareTLCGraphs(caseID: "fixture",
                generated: generated, reference: referenceURL, actions: actions, in: root, maximumGeneratedStates: 2)
        }
    }

    private let nextLocation = "<Next line 2, col 1 to line 2, col 10 of module Example>"

    private func portSteps() -> Data {
        tlcGraph(edgeCount: 1, terminatingStutter: true, terminatingTarget: 101, terminatingName: "Other")
    }

    @Test("a reference that leaves the listed actions unnamed matches them as Next and the rest by name")
    func mergedReferenceMatchesListedActions() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let reference = tlcGraph(edgeCount: 1, actionName: "Next", actionLocation: nextLocation,
            terminatingStutter: true, terminatingTarget: 101, terminatingName: "Other")
        #expect(try mergedComparison(port: portSteps(), reference: reference, merged: ["advance"], in: root) == nil)
        // The states and their order still have to match.
        let reversed = tlcGraph(edgeCount: 1, actionName: "Next", actionLocation: nextLocation, reverseEdge: true,
            terminatingStutter: true, terminatingTarget: 101, terminatingName: "Other")
        #expect(try mergedComparison(port: portSteps(), reference: reversed, merged: ["advance"], in: root)
            == "complete labeled edge set")
        // Without the list, the unnamed edge is an error and not a silent match.
        #expect(throws: ValidationEvidenceComparisonError.invalidEvidence(
            "unnamed TLC action Next in a reference whose case lists no merged actions")) {
            try mergedComparison(port: portSteps(), reference: reference, merged: nil, in: root)
        }
    }

    @Test("an unnamed reference edge where the port takes an unlisted action is a wrong label")
    func mergedReferenceRejectsUnlistedNext() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        // The reference calls the step back from 202 to 101 `Next`, but the port takes `Other`, which is not listed.
        let reference = tlcGraph(edgeCount: 1, actionName: "Next", actionLocation: nextLocation,
            terminatingStutter: true, terminatingTarget: 101, terminatingName: "Next")
        #expect(try mergedComparison(port: portSteps(), reference: reference, merged: ["advance"], in: root)
            == "complete labeled edge set")
    }

    @Test("a listed action that never occurs in the port graph is invalid")
    func mergedActionMustOccur() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let reference = tlcGraph(edgeCount: 1, actionName: "Next", actionLocation: nextLocation)
        #expect(throws: ValidationEvidenceComparisonError.invalidEvidence("merged action Other never occurs in the port graph")) {
            try mergedComparison(port: tlcGraph(edgeCount: 1), reference: reference, merged: ["advance", "Other"], in: root)
        }
        #expect(throws: ValidationEvidenceComparisonError.invalidEvidence("merged action Missing never occurs in the port graph")) {
            try mergedComparison(port: tlcGraph(edgeCount: 1), reference: reference, merged: ["advance", "Missing"], in: root)
        }
    }

    @Test("TLC naming a listed action is invalid")
    func mergedActionMustBeUnnamed() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let reference = tlcGraph(edgeCount: 1, terminatingStutter: true, terminatingTarget: 101, terminatingName: "Other")
        #expect(throws: ValidationEvidenceComparisonError.invalidEvidence("TLC names merged action advance as advance")) {
            try mergedComparison(port: portSteps(), reference: reference, merged: ["advance"], in: root)
        }
    }

    @Test("a Terminating stutter matches only a state where the reference stops")
    func terminatingStutterMatchesOnlyWhereTheReferenceStops() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let generated = root.appendingPathComponent("generated.bin")
        let reference = root.appendingPathComponent("reference.bin")
        let terminating = RenderedAction(sourceName: "Terminating", arguments: [], renderedName: "Terminating")
        func compare(_ port: Data, _ upstream: Data) throws -> String? {
            try port.write(to: generated)
            try upstream.write(to: reference)
            return try ValidationEvidenceComparison.compareTLCGraphs(caseID: "fixture", generated: generated,
                reference: reference, actions: actions + [terminating], in: root, maximumGeneratedStates: 2)
        }
        // The final state stutters in the port and stops in the reference: the same behavior.
        #expect(try compare(tlcGraph(edgeCount: 1, terminatingStutter: true), tlcGraph(edgeCount: 1)) == nil)
        // A reference written in PlusCal has the stutter too.
        #expect(try compare(tlcGraph(edgeCount: 1, terminatingStutter: true),
            tlcGraph(edgeCount: 1, terminatingStutter: true)) == nil)
        // The reference can still step from that state, so the port's Terminating is not the end of a behavior.
        #expect(try compare(tlcGraph(edgeCount: 1, reverseEdge: true, terminatingStutter: true),
            tlcGraph(edgeCount: 1, reverseEdge: true)) == "complete labeled edge set")
        // A Terminating that changes the state is a step the reference lacks.
        #expect(try compare(tlcGraph(edgeCount: 1, terminatingStutter: true, terminatingTarget: 101),
            tlcGraph(edgeCount: 1)) == "complete labeled edge set")
        // Only Terminating ends a behavior: the reference's stop does not excuse the port's own extra stutter.
        #expect(try compare(tlcGraph(edgeCount: 1, terminatingStutter: true, terminatingName: "advance"),
            tlcGraph(edgeCount: 1)) == "complete labeled edge set")
        // The reference's stop is not missing from the port.
        #expect(try compare(tlcGraph(edgeCount: 1), tlcGraph(edgeCount: 1, terminatingStutter: true))
            == "complete labeled edge set")
        // A reference that names no actions still stops, and the port's Terminating stays apart from its `Next`.
        let location = "<Next line 2, col 1 to line 2, col 10 of module Example>"
        func compareUnnamed(_ port: Data, _ upstream: Data) throws -> String? {
            try PortCatalog.$current.withValue(PortCatalog(unnamedReferenceActions: ["fixture"])) {
                try compare(port, upstream)
            }
        }
        #expect(try compareUnnamed(tlcGraph(edgeCount: 1, terminatingStutter: true),
            tlcGraph(edgeCount: 1, actionName: "Next", actionLocation: location)) == nil)
        #expect(try compareUnnamed(tlcGraph(edgeCount: 1, terminatingStutter: true, terminatingTarget: 101),
            tlcGraph(edgeCount: 1, actionName: "Next", actionLocation: location, reverseEdge: true))
            == "complete labeled edge set")
    }

    @Test("substituted TLC actions retain the selected outer label")
    func substitutedActionUsesOuterLabel() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let generated = root.appendingPathComponent("generated.bin")
        let reference = root.appendingPathComponent("reference.bin")
        try tlcGraph(edgeCount: 1).write(to: generated)
        try tlcGraph(edgeCount: 1, actionName: "advance",
            actionLocation: "<Move(0) line 2, col 1 to line 2, col 10 of module Example>")
            .write(to: reference)
        #expect(try ValidationEvidenceComparison.compareTLCGraphs(caseID: "fixture",
            generated: generated, reference: reference, actions: [actions[0]], in: root, maximumGeneratedStates: 2) == nil)
    }

    @Test("upstream action names resolve across generated name allocation")
    func allocatedActionMatchesPublishedSpelling() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let generated = root.appendingPathComponent("generated.bin")
        let reference = root.appendingPathComponent("reference.bin")
        let action = RenderedAction(sourceName: "Next", emittedBaseName: "Next__2",
            arguments: [], renderedName: "Next__2")
        try tlcGraph(edgeCount: 1, actionName: "Next__2", actionLocation: "").write(to: generated)
        try tlcGraph(edgeCount: 1, actionName: "Next", actionLocation: "").write(to: reference)
        #expect(try ValidationEvidenceComparison.compareTLCGraphs(caseID: "fixture",
            generated: generated, reference: reference, actions: [action], in: root, maximumGeneratedStates: 2) == nil)
        #expect(throws: ValidationEvidenceComparisonError.invalidEvidence("undeclared TLC action Next()")) {
            try ValidationEvidenceComparison.compareTLCGraphs(caseID: "fixture",
                generated: reference, reference: generated, actions: [action], in: root, maximumGeneratedStates: 2)
        }
    }

    @Test("substituted TLC leaves remain available when the outer action is not declared")
    func substitutedActionUsesDeclaredLeaf() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let generated = root.appendingPathComponent("generated.bin")
        let reference = root.appendingPathComponent("reference.bin")
        let location = "<Move(0) line 2, col 1 to line 2, col 10 of module Example>"
        try tlcGraph(edgeCount: 1, actionName: "Move", actionLocation: location).write(to: generated)
        try tlcGraph(edgeCount: 1, actionName: "advance", actionLocation: location).write(to: reference)
        let leaf = RenderedAction(sourceName: "Move", arguments: [.int(0)], renderedName: "Move(0)")
        #expect(try ValidationEvidenceComparison.compareTLCGraphs(caseID: "fixture",
            generated: generated, reference: reference, actions: [leaf], in: root, maximumGeneratedStates: 2) == nil)
        #expect(throws: ValidationEvidenceComparisonError.invalidEvidence(
            "ambiguous TLC action advance() or Move(0)")) {
            _ = try ValidationEvidenceComparison.compareTLCGraphs(caseID: "fixture",
                generated: generated, reference: reference, actions: [actions[0], leaf], in: root, maximumGeneratedStates: 2)
        }
    }

    @Test("record-valued action labels preserve field values across TLC print orders")
    func resolvesRecordAction() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let generated = root.appendingPathComponent("generated.bin")
        let reference = root.appendingPathComponent("reference.bin")
        let request = TLAValue.record(["addr": .constant("a1"), "op": .string("Rd")])
        let action = RenderedAction(sourceName: "Issue", arguments: [request], renderedName: "issue")
        func graph(_ fields: String) -> Data {
            tlcGraph(edgeCount: 1, actionName: "Issue",
                actionLocation: "<Issue([\(fields)]) line 1, col 1 to line 1, col 8 of module Example>")
        }
        try graph(#"addr |-> a1, op |-> "Rd""#).write(to: generated)
        try graph(#"op |-> "Rd", addr |-> a1"#).write(to: reference)
        #expect(try ValidationEvidenceComparison.compareTLCGraphs(caseID: "fixture",
            generated: generated, reference: reference, actions: [action], in: root, maximumGeneratedStates: 2) == nil)
        try graph("op |-> Rd, addr |-> a1").write(to: reference)
        #expect(throws: ValidationEvidenceComparisonError.invalidEvidence("undeclared TLC action Issue([addr|->a1,op|->Rd])")) {
            try ValidationEvidenceComparison.compareTLCGraphs(caseID: "fixture",
                generated: generated, reference: reference, actions: [action], in: root, maximumGeneratedStates: 2)
        }
    }

    @Test("an undeclared TLC action identifies the observed invocation")
    func undeclaredTLCActionIdentifiesInvocation() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let generated = root.appendingPathComponent("generated.bin")
        let reference = root.appendingPathComponent("reference.bin")
        try tlcGraph(edgeCount: 1).write(to: generated)
        try tlcGraph(edgeCount: 1, actionName: "Wakeup",
            actionLocation: "<Wakeup(0,1) line 2, col 1 to line 2, col 10 of module Example>")
            .write(to: reference)
        #expect(throws: ValidationEvidenceComparisonError.invalidEvidence(
            "undeclared TLC action Wakeup(0,1)")) {
            _ = try ValidationEvidenceComparison.compareTLCGraphs(caseID: "fixture",
                generated: generated, reference: reference, actions: actions, in: root, maximumGeneratedStates: 2)
        }
    }

    @Test("retained TLC graph replay requires completed runs")
    func retainedGraphReplayRequiresCompletion() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        for (side, source, target) in [("generated", UInt64(101), UInt64(202)),
                                        ("reference", UInt64(303), UInt64(404))] {
            let directory = root.appendingPathComponent("\(side)-graph")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try writeGzip(tlcGraph(edgeCount: 1, source: source, target: target),
                to: directory.appendingPathComponent("graph-events.bin.gz"))
            let process: [String: Any] = ["caseID": "fixture", "invocation": ["exitStatus": 0]]
            try JSONSerialization.data(withJSONObject: process)
                .write(to: directory.appendingPathComponent("tlc-process.json"))
            if side == "reference" {
                let capture = try GeneratedTLCOracleReport.Capture(in: directory)
                let origin = ["key": "original", "files": [
                    "graph-events.bin.gz": capture.graphSHA256, "tlc-process.json": capture.processSHA256
                ]] as [String: Any]
                try JSONSerialization.data(withJSONObject: origin).write(to: directory.appendingPathComponent("reference-origin.json"))
            } else {
                try GeneratedTLCOracleReport.Capture(in: directory).write(to: directory)
            }
        }
        let output = root.appendingPathComponent("replay")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
        #expect(try UpstreamTLCParity.compareRetainedGraphs(
            id: "fixture", actions: actions, maximumStates: 2, in: root, to: output) == nil)

        let reference = root.appendingPathComponent("reference-graph")
        let referenceGraph = reference.appendingPathComponent("graph-events.bin.gz")
        let original = try Data(contentsOf: referenceGraph)
        try writeGzip(tlcGraph(edgeCount: 1, source: 303, target: 404, reverseEdge: true), to: referenceGraph)
        let forged = GeneratedTLCOracleReport(capture: try .init(in: reference),
            schema: "swifttla.generated-tlc-oracle", caseID: "fixture", scenario: "Fixture", maximumStates: 2,
            graphComplete: true, graphInputSHA256: "wrong producer", initialEvaluationFailure: nil,
            properties: [:], deadlock: nil, deadlockSelected: false)
        let forgedReceipt = reference.appendingPathComponent("oracle.json")
        try JSONEncoder().encode(forged).write(to: forgedReceipt)
        #expect(throws: UpstreamTLCParityError.invalidOutcome("retained TLC graph digest: reference-graph")) {
            try UpstreamTLCParity.compareRetainedGraphs(id: "fixture", actions: actions,
                maximumStates: 2, in: root, to: root.appendingPathComponent("forged-reference"))
        }
        try FileManager.default.removeItem(at: forgedReceipt)
        try original.write(to: referenceGraph)

        let referenceProcess = reference.appendingPathComponent("tlc-process.json")
        let incomplete: [String: Any] = ["caseID": "fixture", "invocation": ["exitStatus": 12]]
        try JSONSerialization.data(withJSONObject: incomplete).write(to: referenceProcess)
        #expect(throws: UpstreamTLCParityError.invalidOutcome("retained TLC graph: reference-graph")) {
            try UpstreamTLCParity.compareRetainedGraphs(
                id: "fixture", actions: actions, maximumStates: 2, in: root, to: root.appendingPathComponent("rejected"))
        }
    }

    @Test("paired graph substitutions cannot preserve a cached exact verdict")
    func cachedUpstreamRejectsGraphSubstitutionOnEitherSide() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let sides = ["generated-graph", "reference-graph"]
        var originals: [String: Data] = [:]
        for (index, side) in sides.enumerated() {
            let directory = root.appendingPathComponent(side)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let graph = directory.appendingPathComponent("graph-events.bin.gz")
            try writeGzip(tlcGraph(edgeCount: 1, source: UInt64(101 + index * 202), target: UInt64(202 + index * 202)), to: graph)
            originals[side] = try Data(contentsOf: graph)
            let receipt: [String: Any] = ["caseID": "fixture", "invocation": ["exitStatus": 0]]
            try JSONSerialization.data(withJSONObject: receipt)
                .write(to: directory.appendingPathComponent("tlc-process.json"))
            try GeneratedTLCOracleReport.Capture(in: directory).write(to: directory)
        }
        let prior = UpstreamTLCParityReport(
            schema: "swifttla.upstream-tlc-parity", caseID: "fixture", result: .exact,
            graphCompared: true, difference: nil, generatedProperties: [:], referenceProperties: [:],
            generatedDeadlock: nil, referenceDeadlock: nil, deadlockSelected: false)
        let report = root.appendingPathComponent("comparison.json")
        let priorBytes = try JSONEncoder().encode(prior)
        try priorBytes.write(to: report)
        #expect(try UpstreamTLCParity.recompareCached(
            id: "fixture", decisive: false, actions: actions, maximumStates: 2, in: root).result == .exact)

        // Independently valid graph streams add a reverse edge while retaining case and run ids,
        // state keys, action labels, process inputs, status and the original digests.
        for (index, side) in sides.enumerated() {
            let graph = root.appendingPathComponent("\(side)/graph-events.bin.gz")
            try writeGzip(tlcGraph(edgeCount: 1, source: UInt64(101 + index * 202),
                target: UInt64(202 + index * 202), reverseEdge: true), to: graph)
        }
        for side in sides {
            try priorBytes.write(to: report)
            #expect(throws: UpstreamTLCParityError.invalidOutcome("retained TLC graph digest: \(side)")) {
                _ = try UpstreamTLCParity.recompareCached(
                    id: "fixture", decisive: false, actions: actions, maximumStates: 2, in: root)
            }
            let retained = try JSONDecoder().decode(UpstreamTLCParityReport.self, from: Data(contentsOf: report))
            #expect(retained.result != .exact)
            let original = try #require(originals[side])
            try original.write(to: root.appendingPathComponent("\(side)/graph-events.bin.gz"))
        }

        let reference = root.appendingPathComponent("reference-graph")
        let process = reference.appendingPathComponent("tlc-process.json")
        let unchanged = try Data(contentsOf: process)
        var changed = try #require(JSONSerialization.jsonObject(with: unchanged) as? [String: Any])
        changed["configuration"] = "CHECK_DEADLOCK FALSE"
        try JSONSerialization.data(withJSONObject: changed).write(to: process)
        try priorBytes.write(to: report)
        #expect(throws: UpstreamTLCParityError.invalidOutcome("retained TLC graph digest: reference-graph")) {
            _ = try UpstreamTLCParity.recompareCached(
                id: "fixture", decisive: false, actions: actions, maximumStates: 2, in: root)
        }
        try unchanged.write(to: process)
        try FileManager.default.removeItem(at: reference.appendingPathComponent("graph-capture.json"))
        try priorBytes.write(to: report)
        #expect(throws: UpstreamTLCParityError.invalidOutcome("missing retained TLC graph capture: reference-graph")) {
            _ = try UpstreamTLCParity.recompareCached(
                id: "fixture", decisive: false, actions: actions, maximumStates: 2, in: root)
        }
    }

    @Test("a cached exact verdict is replaced when retained TLC edges no longer match")
    func cachedUpstreamGraphIsRecompared() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let generated = root.appendingPathComponent("generated-graph/graph-events.bin.gz")
        let reference = root.appendingPathComponent("reference-graph/graph-events.bin.gz")
        try FileManager.default.createDirectory(at: generated.deletingLastPathComponent(),
            withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: reference.deletingLastPathComponent(),
            withIntermediateDirectories: true)
        try writeGzip(tlcGraph(edgeCount: 1), to: generated)
        try writeGzip(tlcGraph(edgeCount: 1, source: 303, target: 404), to: reference)
        let completed: [String: Any] = ["caseID": "fixture", "invocation": ["exitStatus": 0]]
        let generatedReceipt = generated.deletingLastPathComponent().appendingPathComponent("tlc-process.json")
        let referenceReceipt = reference.deletingLastPathComponent().appendingPathComponent("tlc-process.json")
        let receipt = try JSONSerialization.data(withJSONObject: completed)
        try receipt.write(to: generatedReceipt)
        try receipt.write(to: referenceReceipt)
        for directory in [generated.deletingLastPathComponent(), reference.deletingLastPathComponent()] {
            try GeneratedTLCOracleReport.Capture(in: directory).write(to: directory)
        }
        let prior = UpstreamTLCParityReport(
            schema: "swifttla.upstream-tlc-parity", caseID: "fixture", result: .exact,
            graphCompared: true, difference: nil,
            generatedProperties: ["Safe": .satisfied], referenceProperties: ["Safe": .satisfied],
            generatedDeadlock: nil, referenceDeadlock: nil, deadlockSelected: false)
        let report = root.appendingPathComponent("comparison.json")
        try JSONEncoder().encode(prior).write(to: report)
        #expect(try UpstreamTLCParity.recompareCached(
            id: "fixture", decisive: false, actions: actions, maximumStates: 2, in: root).result == .exact)

        #expect(throws: ValidationEvidenceComparisonError.generatedTLCStateLimitExceeded(
            maximumStates: 1, observedStates: 2)) {
            _ = try UpstreamTLCParity.recompareCached(
                id: "fixture", decisive: false, actions: actions, maximumStates: 1, in: root)
        }
        let overBudget = try JSONDecoder().decode(UpstreamTLCParityReport.self, from: Data(contentsOf: report))
        #expect(overBudget.result != .exact)

        try JSONEncoder().encode(prior).write(to: report)
        try writeGzip(tlcGraph(edgeCount: 1, source: 303, target: 404, actionName: "Other"), to: reference)
        let referenceDirectory = reference.deletingLastPathComponent()
        try FileManager.default.removeItem(at: referenceDirectory.appendingPathComponent("graph-capture.json"))
        try GeneratedTLCOracleReport.Capture(in: referenceDirectory).write(to: referenceDirectory)
        #expect(try UpstreamTLCParity.recompareCached(
            id: "fixture", decisive: false, actions: actions, maximumStates: 2, in: root).difference
            == "complete labeled edge set")
        let retained = try JSONDecoder().decode(UpstreamTLCParityReport.self, from: Data(contentsOf: report))
        #expect(retained.result == .different)

        try writeGzip(tlcGraph(edgeCount: 1, source: 303, target: 404), to: reference)
        try FileManager.default.removeItem(at: referenceReceipt)
        try JSONEncoder().encode(prior).write(to: report)
        #expect(throws: UpstreamTLCParityError.invalidOutcome("missing retained TLC process: reference-graph")) {
            _ = try UpstreamTLCParity.recompareCached(
                id: "fixture", decisive: false, actions: actions, maximumStates: 2, in: root)
        }
        let missing = try JSONDecoder().decode(UpstreamTLCParityReport.self, from: Data(contentsOf: report))
        #expect(missing.result != .exact)

        var interrupted = completed
        interrupted["invocation"] = ["exitStatus": 12]
        try JSONSerialization.data(withJSONObject: interrupted).write(to: referenceReceipt)
        try JSONEncoder().encode(prior).write(to: report)
        #expect(throws: UpstreamTLCParityError.invalidOutcome("retained TLC graph: reference-graph")) {
            _ = try UpstreamTLCParity.recompareCached(
                id: "fixture", decisive: false, actions: actions, maximumStates: 2, in: root)
        }
        let incomplete = try JSONDecoder().decode(UpstreamTLCParityReport.self, from: Data(contentsOf: report))
        #expect(incomplete.result != .exact)
    }

    private func compare(
        _ root: URL, actions selectedActions: [RenderedAction]? = nil,
        prepared: ValidationEvidenceComparison.GeneratedSpool? = nil) throws -> ValidationEvidenceComparisonReport {
        let report = try JSONDecoder().decode(NativeValidationReport.self,
            from: Data(contentsOf: root.appendingPathComponent("native/report.json")))
        let scenario = try #require(SelectedChecksModel.scenarios().first { $0.name == report.scenario })
        let rendered = try renderCorpusValidation(scenario)
        if let selectedActions {
            return try ValidationEvidenceComparison.compare(scenario: scenario, caseID: "fixture",
                native: root.appendingPathComponent("native"), oracle: root.appendingPathComponent("oracle"),
                actions: selectedActions, rendered: rendered, to: root.appendingPathComponent("comparison"), prepared: prepared)
        }
        return try ScenarioEvidenceComparison.compare(scenario: scenario, caseID: "fixture",
            native: root.appendingPathComponent("native"),
            oracle: root.appendingPathComponent("oracle"), rendered: rendered,
            to: root.appendingPathComponent("comparison"))
    }

    private func coverage(_ root: URL) throws -> ScenarioCheckCoverage {
        let report = try #require(JSONSerialization.jsonObject(with: Data(contentsOf:
            root.appendingPathComponent("comparison/comparison.json"))) as? [String: Any])
        let value = try #require(report["coverage"])
        return try JSONDecoder().decode(ScenarioCheckCoverage.self,
            from: JSONSerialization.data(withJSONObject: value))
    }

    private func fixture(
        nativeTarget: Int = 1, nativeEdgeTarget: UInt64 = 1,
        nativeAction: String = "advance", tlcAction: String = "advance",
        nativeInitial: UInt64 = 0,
        edgeCount: Int = 1, reverseEdge: Bool = false, stateCount: Int = 2, maximumStates: Int = 100,
        graphComplete: Bool = true, tlcExitStatus: Int = 0,
        scenarioName: String? = nil, omitSelectedVerdicts: Bool = false,
        skipCheckedPass: Bool = false, nativeFailureProperty: String = "InitiallyZero",
        nativeEvaluationFailure: NativeMachineEvaluationError? = nil, checked: Bool = true) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let native = root.appendingPathComponent("native")
        let tlc = root.appendingPathComponent("oracle/tlc-graph")
        try FileManager.default.createDirectory(at: native, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: tlc, withIntermediateDirectories: true)
        let name = scenarioName ?? (graphComplete ? "graphOnly" : "All")
        let scenario = try #require(SelectedChecksModel.scenarios().first { $0.name == name })
        let rendered = try renderCorpusValidation(scenario)
        let graphChecks = rendered.checkNames.intersection(
            rendered.invariantNames.union(rendered.reachabilityNames))
        let graphBundle = try rendered.tlaBundle(checking: graphChecks,
            checkDeadlock: rendered.checksDeadlock)
        let retainedCheck = graphComplete && name != "graphOnly" && !skipCheckedPass
        let graphInput = retainedCheck
            ? try rendered.tlaBundle(checking: [], checkDeadlock: false)
            : graphBundle
        let selected = Set(try ScenarioCheckCoverage(scenario).selectedProperties)
        let allVerdicts = ["InitiallyZero": "violated", "Reached": "reached",
            "Safe": "satisfied", "StaysZero": "violated"]
        let verdicts = omitSelectedVerdicts ? [:] : allVerdicts.filter { selected.contains($0.key) }
        let search = NativeValidationSearch.expected(for: scenario, stateComparison: nil)
        var nativeReport: [String: Any] = [
            "schema": "swifttla.native-validation-report", "scenario": name, "maximumStates": maximumStates,
            "search": ["identity": search.identity.rawValue, "comparison": search.comparison.rawValue],
            "graphComplete": graphComplete, "initialStates": 1, "states": stateCount,
            "edges": edgeCount + (reverseEdge ? 1 : 0) + (stateCount > 2 ? 1 : 0), "properties": verdicts,
            "deadlockSelected": scenario.checking.checkDeadlock
        ]
        var oracleReport: [String: Any] = [
            "schema": "swifttla.generated-tlc-oracle", "caseID": "fixture",
            "scenario": name, "maximumStates": maximumStates, "graphComplete": graphComplete,
            "graphInputSHA256": String(repeating: "0", count: 64),
            "properties": verdicts, "deadlockSelected": scenario.checking.checkDeadlock
        ]
        if scenario.checking.checkDeadlock {
            nativeReport["deadlock"] = graphComplete ? "violated" : "unavailable"
            oracleReport["deadlock"] = graphComplete ? "violated" : "unavailable"
        }
        try JSONSerialization.data(withJSONObject: nativeReport).write(to: native.appendingPathComponent("report.json"))
        try JSONSerialization.data(withJSONObject: oracleReport).write(
            to: root.appendingPathComponent("oracle/oracle.json"))
        try JSONSerialization.data(withJSONObject: [
            "caseID": "fixture",
            "invocation": ["exitStatus": tlcExitStatus],
            "inputs": inputHashes(for: graphInput), "configuration": graphInput.cfg
        ])
            .write(to: tlc.appendingPathComponent("tlc-process.json"))
        if retainedCheck {
            let checked = root.appendingPathComponent("oracle/tlc-check")
            try FileManager.default.createDirectory(at: checked.appendingPathComponent("logs"),
                withIntermediateDirectories: true)
            try JSONSerialization.data(withJSONObject: [
                "caseID": "fixture", "invocation": ["exitStatus": 12],
                "inputs": inputHashes(for: graphBundle), "configuration": graphBundle.cfg
            ]).write(to: checked.appendingPathComponent("tlc-process.json"))
            let violated = name == "All" ? "InitiallyZero" : "Reached_unreached"
            try Data("Error: Invariant \(violated) is violated.\n".utf8)
                .write(to: checked.appendingPathComponent("logs/tlc.stdout.log"))
            try counterexample(reaching: 1).write(to: checked.appendingPathComponent("counterexample.json"))
        }
        if !graphComplete {
            try FileManager.default.createDirectory(at: tlc.appendingPathComponent("logs"),
                withIntermediateDirectories: false)
            try Data("Error: Invariant InitiallyZero is violated.\n".utf8)
                .write(to: tlc.appendingPathComponent("logs/tlc.stdout.log"))
            try counterexample(reaching: 1).write(to: tlc.appendingPathComponent("counterexample.json"))
        }
        var writer = try BinaryGraphEvidenceWriter(to: native.appendingPathComponent("machine.bin.gz"),
            caseID: "fixture")
        try writer.action(id: 0, name: nativeAction)
        try writer.state(id: 0, key: key(0), initial: nativeInitial == 0)
        try writer.state(id: 1, key: key(nativeTarget), initial: nativeInitial == 1)
        if stateCount > 2 {
            for id in 2..<stateCount {
                try writer.state(id: UInt64(id), key: key(id), initial: false)
            }
            let last = UInt64(stateCount - 1)
            try writer.edge(source: last, action: 0, target: last)
        }
        for _ in 0..<edgeCount {
            try writer.edge(source: 0, action: 0, target: nativeEdgeTarget)
        }
        if reverseEdge { try writer.edge(source: 1, action: 0, target: 0) }
        if !graphComplete {
            if let nativeEvaluationFailure {
                try writer.evaluationFailure(source: 1, action: 0, reason: nativeEvaluationFailure)
            } else {
                try writer.invariantFailure(property: nativeFailureProperty, key: key(1), predecessor: 0, action: 0)
            }
        }
        try writer.finish(completion: graphComplete ? 0 : nativeEvaluationFailure == nil ? 1 : 3)
        try writeGzip(tlcGraph(edgeCount: edgeCount, actionName: tlcAction,
            reverseEdge: reverseEdge, stateCount: stateCount, checked: checked),
            to: tlc.appendingPathComponent("graph-events.bin.gz"))
        return root
    }

    private func counterexample(reaching target: Int) -> Data {
        // The export retains the fixed position that the generated machine elides.
        Data(#"""
            {
              "vars": ["value", "position"],
              "counterexample": {
                "state": [[1, {"value": 0, "position": "advance"}], [2, {"value": \#(target), "position": "advance"}]],
                "action": [[[1, {"value": 0, "position": "advance"}], {"name": "advance"}, [2, {"value": \#(target), "position": "advance"}]]]
              }
            }
            """#.utf8)
    }

    private func writeGzip(_ bytes: Data, to url: URL) throws {
        let raw = url.appendingPathExtension("raw")
        try bytes.write(to: raw)
        defer { try? FileManager.default.removeItem(at: raw) }
        try runGzip(["-1", "-c", raw.path], output: url)
    }

    private func readGzip(_ url: URL) throws -> Data {
        let raw = url.appendingPathExtension("decoded")
        defer { try? FileManager.default.removeItem(at: raw) }
        try runGzip(["-d", "-c", url.path], output: raw)
        return try Data(contentsOf: raw)
    }

    private func runGzip(_ arguments: [String], output: URL) throws {
        try Data().write(to: output)
        let handle = try FileHandle(forWritingTo: output)
        defer { try? handle.close() }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
        process.arguments = arguments
        process.standardOutput = handle
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw BinaryGraphEvidenceError.invalid("test gzip failed")
        }
    }

    private func inputHashes(for bundle: TLAModuleBundle) -> [[String: String]] {
        bundle.files.map { file in
            ["file": "\(file.name).tla", "sha256": SHA256.hex(Data(file.tla.utf8))]
        } + [["file": "\(bundle.root.name).cfg",
              "sha256": SHA256.hex(Data(bundle.cfg.utf8))]]
    }

    private func key(_ value: Int) throws -> Data {
        let token = try #require(TLAStateProjection.Token(validating: "value"))
        return try CanonicalBinaryState.encode(TLAStateProjection(validating: [
            .init(token: token, value: .int(value))
        ]))
    }

    private func tlcGraph(
        edgeCount: Int, source: UInt64 = 101, target: UInt64 = 202,
        actionName: String = "advance", actionLocation: String = "", reverseEdge: Bool = false,
        stateCount: Int = 2, lastEdgeTarget: Int? = nil, reverseStates: Bool = false,
        viewRepresentativeOffset: Int? = nil, omitViewRepresentative: Bool = false, stateKeys: [Data]? = nil,
        checked: Bool = false, terminatingStutter: Bool = false, terminatingTarget: UInt64? = nil,
        terminatingName: String = "Terminating") -> Data {
        var body = Data("STLAGRF2".utf8)
        body.append(1)
        append("fixture", to: &body)
        append("00000000-0000-4000-8000-000000000001", to: &body)
        var states = [(source, 0, true), (target, 1, false)]
        if reverseStates { states.reverse() }
        for (fingerprint, value, initial) in states {
            body.append(2)
            append(fingerprint, to: &body)
            body.append(initial ? 1 : 0)
            let key = stateKeys?[value] ?? (viewRepresentativeOffset == nil ? tlcKey(value, checked: checked) : tlcViewKey(value))
            append(UInt32(key.count), to: &body)
            body.append(key)
            if let viewRepresentativeOffset, !omitViewRepresentative {
                body.append(9)
                append(fingerprint, to: &body)
                let representative = tlcKey(value + viewRepresentativeOffset)
                append(UInt32(representative.count), to: &body)
                body.append(representative)
            }
        }
        if stateCount > 2 {
            for id in 2..<stateCount {
                body.append(2)
                append(UInt64(1_000 + id), to: &body)
                body.append(0)
                let key = viewRepresentativeOffset == nil ? tlcKey(id, checked: checked) : tlcViewKey(id)
                append(UInt32(key.count), to: &body)
                body.append(key)
                if let viewRepresentativeOffset, !omitViewRepresentative {
                    body.append(9)
                    append(UInt64(1_000 + id), to: &body)
                    let representative = tlcKey(id + viewRepresentativeOffset)
                    append(UInt32(representative.count), to: &body)
                    body.append(representative)
                }
            }
        }
        body.append(1)
        append(UInt32(0), to: &body)
        append(actionName, to: &body)
        append(actionLocation, to: &body)
        if terminatingStutter {
            body.append(1)
            append(UInt32(1), to: &body)
            append(terminatingName, to: &body)
            append("", to: &body)
            body.append(3)
            append(target, to: &body)
            append(UInt32(1), to: &body)
            append(terminatingTarget ?? target, to: &body)
        }
        if reverseEdge {
            body.append(3)
            append(target, to: &body)
            append(UInt32(0), to: &body)
            append(source, to: &body)
        }
        if stateCount > 2 {
            body.append(3)
            append(UInt64(1_000 + stateCount - 1), to: &body)
            append(UInt32(0), to: &body)
            append(UInt64(1_000 + (lastEdgeTarget ?? stateCount - 1)), to: &body)
        }
        for _ in 0..<edgeCount {
            body.append(3)
            append(source, to: &body)
            append(UInt32(0), to: &body)
            append(target, to: &body)
        }
        let digest = Data(Crypto.SHA256.hash(data: body))
        body.append(255)
        let edges = edgeCount + (reverseEdge ? 1 : 0) + (stateCount > 2 ? 1 : 0) + (terminatingStutter ? 1 : 0)
        for count in [stateCount, 1, edges, 0, 0, 0, 0, 0] {
            append(UInt64(count), to: &body)
        }
        body.append(0)
        body.append(digest)
        return body
    }

    private func tlcKey(_ value: Int, checked: Bool = false) -> Data {
        var key = Data("STLASV01".utf8)
        append(UInt32(checked ? 2 : 1), to: &key)
        if checked {
            append("position", to: &key)
            key.append(3)
            append("advance", to: &key)
        }
        append("value", to: &key)
        key.append(1)
        append(UInt32(8), to: &key)
        append(UInt64(bitPattern: Int64(value)), to: &key)
        return key
    }

    private func tlcViewKey(_ value: Int) -> Data {
        var key = Data("STLAVW01".utf8)
        append(UInt32(1), to: &key)
        append("View", to: &key)
        key.append(1)
        append(UInt32(8), to: &key)
        append(UInt64(bitPattern: Int64(value)), to: &key)
        return key
    }

    private func append(_ value: String, to bytes: inout Data) {
        append(UInt32(value.utf8.count), to: &bytes)
        bytes.append(contentsOf: value.utf8)
    }

    private func append(_ value: UInt32, to bytes: inout Data) {
        for shift in stride(from: 24, through: 0, by: -8) {
            bytes.append(UInt8(truncatingIfNeeded: value >> shift))
        }
    }

    private func append(_ value: UInt64, to bytes: inout Data) {
        for shift in stride(from: 56, through: 0, by: -8) {
            bytes.append(UInt8(truncatingIfNeeded: value >> shift))
        }
    }
}
