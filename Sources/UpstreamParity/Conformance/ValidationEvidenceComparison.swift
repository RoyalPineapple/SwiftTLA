import Crypto
import Dispatch
import Foundation
import SwiftTLA

package struct ValidationEvidenceComparisonReport: Codable, Sendable {
    package let schema: String
    package let caseID: String
    package let result: ComparisonResult
    package let graphCompared: Bool
    package let nativeSearch: NativeValidationSearch?
    package let difference: String?
    package let initialEvaluationFailure: ValidationVerdict?
    package let properties: [String: ValidationVerdict]
    package let deadlock: ValidationVerdict?
    package let deadlockSelected: Bool
}

package enum ValidationEvidenceComparisonError: Error, Equatable {
    case invalidEvidence(String)
    case generatedTLCStateLimitExceeded(maximumStates: Int, observedStates: Int)
    case sortingFailed(Int32)
    case spoolingFailed(Int32)
}

/// Exact, bounded-memory comparison. State keys are sorted once and assigned
/// common ranks; full edges are then compared as sorted rank/action/rank records.
package enum ValidationEvidenceComparison {
    private static let stateBucketCount = 64
    private static let edgeBucketCount = 64
    private static let unnamedActionLabel = "Next"

    /// How the port's actions are labeled against a reference spec that names some or all of its steps only by
    /// its next-state relation, which TLC reports as one unnamed `Next`.
    private enum ActionNaming: Equatable {
        /// Every action matches by name.
        case named
        /// The reference names no step: every port step but PlusCal's `Terminating` compares as `Next`.
        case unnamed
        /// The reference leaves the listed port actions unnamed: they compare as `Next`, every other action by name.
        case merged(Set<String>)

        /// The label an edge of this port action is compared by.
        func label(_ action: RenderedAction) -> String {
            switch self {
            case .named: action.renderedName
            case .unnamed: action.renderedName == terminatingActionLabel ? action.renderedName : unnamedActionLabel
            case .merged(let names): names.contains(action.sourceName) ? unnamedActionLabel : action.renderedName
            }
        }

        /// Whether the reference must not name this port action.
        func merges(_ action: RenderedAction) -> Bool {
            guard case .merged(let names) = self else { return false }
            return names.contains(action.sourceName)
        }
    }

    /// How the port catalog compares this case's action names with its reference spec's.
    private static func referenceActionNaming(_ caseID: String) throws -> ActionNaming {
        let catalog = PortCatalog.current
        let merged = catalog.mergedReferenceActions[caseID]
        if catalog.unnamedReferenceActions.contains(caseID) {
            guard merged == nil else {
                throw ValidationEvidenceComparisonError.invalidEvidence(
                    "case \(caseID) listed both as unnamed and with merged actions")
            }
            return .unnamed
        }
        guard let merged else { return .named }
        guard !merged.isEmpty else {
            throw ValidationEvidenceComparisonError.invalidEvidence("case \(caseID) lists no merged actions")
        }
        return .merged(merged)
    }

    private static func reportNaming(_ caseID: String, _ naming: ActionNaming) {
        guard case .merged(let names) = naming else { return }
        FileHandle.standardError.write(Data(("comparison: \(caseID) is compared with some step names merged; "
            + "the port actions \(names.sorted().joined(separator: ", ")) compare as the reference's unnamed Next\n").utf8))
    }

    private static func measured<Result>(_ phase: String, _ body: () throws -> Result) rethrows -> Result {
        let started = DispatchTime.now().uptimeNanoseconds
        FileHandle.standardError.write(Data("comparison phase \(phase): started\n".utf8))
        defer {
            let elapsed = Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000_000
            FileHandle.standardError.write(Data("comparison phase \(phase): \(elapsed) s\n".utf8))
        }
        return try body()
    }

    /// The split of upstream's one program counter that the port catalog configures for this case.
    private static func referenceCounter(_ caseID: String, position: PositionProjection?) throws -> CanonicalBinaryState.CounterSplit? {
        guard let counter = PortCatalog.current.referenceCounters[caseID] else { return nil }
        guard let position else {
            throw ValidationEvidenceComparisonError.invalidEvidence("upstream \(counter.field) split without the port's process positions")
        }
        return try position.splitting(counter)
    }

    /// Compare an executable port against an independently captured complete upstream graph.
    package static func compareNativeReferenceGraph(
        caseID: String, native: URL, reference: URL, actions: [RenderedAction], position: PositionProjection? = nil,
        in directory: URL
    ) throws -> String? {
        let fm = FileManager.default
        let swiftRoot = directory.appendingPathComponent("native-spool")
        let tlcRoot = directory.appendingPathComponent("reference-spool")
        try fm.createDirectory(at: swiftRoot, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: swiftRoot) }
        try fm.createDirectory(at: tlcRoot, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: tlcRoot) }
        let naming = try referenceActionNaming(caseID)
        reportNaming(caseID, naming)
        let swift = try readNative(native.appendingPathComponent("machine.bin.gz"), caseID: caseID,
            expectedComplete: true, actions: actions, naming: naming, in: swiftRoot)
        let tlc = try readTLC(reference, caseID: caseID, actions: actions, includeSourceNames: true,
            naming: naming, counter: referenceCounter(caseID, position: position), in: tlcRoot)
        guard swift.stateCount > 0, swift.stateCount == tlc.stateCount else { return "complete state set" }
        return try compareGraph(swiftGraph: swift, tlcGraph: tlc, swiftRoot: swiftRoot, tlcRoot: tlcRoot,
            terminating: try terminatingLabel(actions, naming: naming))
    }

    /// One decoded, immutable generated trace shared by the two comparisons of a local batch.
    package struct GeneratedSpool: Sendable {
        let input: URL
        let caseID: String
        let actions: [RenderedAction]
        let position: PositionProjection?
        let directory: URL
        private let maximumStates: Int
        private let graphSHA256: String

        package init(
            native: URL, oracle: URL, caseID: String, maximumStates: Int,
            actions: [RenderedAction], position: PositionProjection? = nil, directory: URL, executable: URL? = nil
        ) throws {
            self.input = oracle.appendingPathComponent("tlc-graph/graph-events.bin.gz")
            self.caseID = caseID
            self.actions = actions
            self.position = position
            self.directory = directory
            self.maximumStates = maximumStates
            let decoder = JSONDecoder()
            let swift = try decoder.decode(NativeValidationReport.self,
                from: Data(contentsOf: native.appendingPathComponent("report.json")))
            let tlc = try decoder.decode(GeneratedTLCOracleReport.self,
                from: Data(contentsOf: oracle.appendingPathComponent("oracle.json")))
            try Self.requireBudget(native: swift.maximumStates, generated: tlc.maximumStates, maximumStates: maximumStates)
            graphSHA256 = try SHA256.hex(Data(contentsOf: input, options: .mappedIfSafe))
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            try measured("shared generated TLC spool") {
                _ = try spoolTLC(input, caseID: caseID, actions: actions, in: directory, executable: executable, kind: .native, position: position)
            }
            try requireMatchingGraph()
        }

        private func requireMatchingGraph() throws {
            guard try SHA256.hex(Data(contentsOf: input, options: .mappedIfSafe)) == graphSHA256 else {
                throw ValidationEvidenceComparisonError.invalidEvidence("prepared generated graph changed")
            }
        }

        fileprivate func requireBudget(native: Int, generated: Int) throws {
            try Self.requireBudget(native: native, generated: generated, maximumStates: maximumStates)
        }

        private static func requireBudget(native: Int, generated: Int, maximumStates: Int) throws {
            guard native == maximumStates, generated == maximumStates else {
                throw ValidationEvidenceComparisonError.invalidEvidence(
                    "state limit mismatch: requested \(maximumStates), native \(native), generated TLC \(generated)")
            }
        }

        fileprivate func materialize(in destination: URL, consuming: Bool) throws {
            try requireMatchingGraph()
            let fm = FileManager.default
            for file in try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
                let target = destination.appendingPathComponent(file.lastPathComponent)
                if consuming {
                    try fm.moveItem(at: file, to: target)
                } else {
                    try fm.linkItem(at: file, to: target)
                }
            }
        }
    }

    package static func compareTLCGraphs(
        caseID: String, generated: URL, reference: URL,
        actions: [RenderedAction], in directory: URL, maximumGeneratedStates: Int,
        spoolExecutable: URL? = nil, prepared: GeneratedSpool? = nil,
        position: PositionProjection? = nil
    ) throws -> String? {
        let generatedRoot = directory.appendingPathComponent("generated-graph-spool")
        let referenceRoot = directory.appendingPathComponent("reference-graph-spool")
        try FileManager.default.createDirectory(at: generatedRoot, withIntermediateDirectories: false)
        try FileManager.default.createDirectory(at: referenceRoot, withIntermediateDirectories: false)
        defer {
            try? FileManager.default.removeItem(at: generatedRoot)
            try? FileManager.default.removeItem(at: referenceRoot)
        }
        // A reference spec that names all or some steps only by its next-state relation is compared with those
        // steps under one label.
        let naming = try referenceActionNaming(caseID)
        reportNaming(caseID, naming)
        let merged = naming != .named
        let generatedKind = SpoolKind(.upstream, mergedActions: merged)
        let referenceSpoolKind = SpoolKind(.reference, mergedActions: merged)
        let generatedGraph = try measured("generated TLC spool") {
            try spoolTLC(generated, caseID: caseID, actions: actions,
                in: generatedRoot, executable: spoolExecutable, kind: generatedKind, prepared: prepared, position: position)
        }
        try requireGeneratedStateBudget(generatedGraph, maximumStates: maximumGeneratedStates)
        let referenceGraph = try measured("reference TLC spool") {
            try spoolTLC(reference, caseID: caseID, actions: actions,
                in: referenceRoot, executable: spoolExecutable, kind: referenceSpoolKind, position: position)
        }
        var generatedRanks = [UInt32](repeating: .max, count: generatedGraph.stateCount)
        var referenceRanks = [UInt32](repeating: .max, count: referenceGraph.stateCount)
        let equalStates = try matchStates(
            generatedGraph.states, referenceGraph.states,
            expectedCount: generatedGraph.stateCount
        ) { generatedID, referenceID, rank in
            guard generatedID < UInt64(generatedRanks.count),
                  referenceID < UInt64(referenceRanks.count),
                  generatedRanks[Int(generatedID)] == .max,
                  referenceRanks[Int(referenceID)] == .max,
                  let value = UInt32(exactly: rank), value != .max else {
                throw ValidationEvidenceComparisonError.invalidEvidence("duplicate state identity")
            }
            generatedRanks[Int(generatedID)] = value
            referenceRanks[Int(referenceID)] = value
        }
        guard equalStates, generatedGraph.stateCount == referenceGraph.stateCount else {
            return "complete state set"
        }
        try removeMatchedStateBuckets(generatedGraph.states, referenceGraph.states)
        let generatedInitial = try rankInitials(generatedGraph.initial, ranks: generatedRanks, in: generatedRoot)
        let referenceInitial = try rankInitials(referenceGraph.initial, ranks: referenceRanks, in: referenceRoot)
        if try firstDifference(generatedInitial, referenceInitial) != nil { return "initial state set" }
        let terminating = try terminatingLabel(actions, naming: naming)
        guard let ended = try compareBinaryEdges(generatedGraph.edges, referenceGraph.edges,
            stateCount: generatedGraph.stateCount,
            leftEdgeCount: generatedGraph.edgeCount, rightEdgeCount: referenceGraph.edgeCount,
            leftRank: { try Self.rank($0, in: generatedRanks) },
            rightRank: { try Self.rank($0, in: referenceRanks) },
            leftTerminating: terminating) else { return "complete labeled edge set" }
        reportEnded(ended)
        return nil
    }

    package static func compare<Scenario: ModelValidationScenario>(
        scenario: Scenario, caseID: String, native: URL, oracle: URL,
        actions: [RenderedAction], rendered supplied: (any GraphSpecification)? = nil, to directory: URL, spoolExecutable: URL? = nil,
        prepared: GeneratedSpool? = nil, stateComparison: NativeStateComparison? = nil
    ) throws -> ValidationEvidenceComparisonReport {
        let decoder = JSONDecoder()
        let swift = try decoder.decode(NativeValidationReport.self,
            from: Data(contentsOf: native.appendingPathComponent("report.json")))
        let tlc = try decoder.decode(GeneratedTLCOracleReport.self,
            from: Data(contentsOf: oracle.appendingPathComponent("oracle.json")))
        if case .simulation = scenario.checkingMode {
            throw ValidationEvidenceComparisonError.invalidEvidence("sampled scenario requires trace evidence")
        }
        guard swift.search == NativeValidationSearch.expected(for: scenario, stateComparison: stateComparison) else {
            throw ValidationEvidenceComparisonError.invalidEvidence("native search scope")
        }
        try prepared?.requireBudget(native: swift.maximumStates, generated: tlc.maximumStates)
        guard swift.schema == "swifttla.native-validation-report",
              tlc.schema == "swifttla.generated-tlc-oracle",
              tlc.caseID == caseID, swift.scenario == scenario.name, swift.scenario == tlc.scenario,
              Set((swift.publicActions ?? []).map(\.name)) == Set((tlc.publicActions ?? [:]).keys),
              swift.maximumStates > 0, swift.maximumStates == tlc.maximumStates,
              swift.deadlockSelected == tlc.deadlockSelected else {
            throw ValidationEvidenceComparisonError.invalidEvidence("report identity")
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        var spoolDirectories: [URL] = []
        defer {
            for spool in spoolDirectories { try? FileManager.default.removeItem(at: spool) }
        }
        var difference: String?
        if let failure = swift.publicActions?.first(where: { $0.verdict != .passed }) {
            difference = "public action \(failure.name): \(failure.detail)"
        } else if let failure = tlc.publicActions?.first(where: { $0.value != .satisfied }) {
            difference = "TLC public action \(failure.key): \(failure.value)"
        } else if swift.graphComplete != tlc.graphComplete {
            difference = "exploration completion"
        } else if swift.initialEvaluationFailure != tlc.initialEvaluationFailure {
            difference = "initial evaluation failure verdict"
        } else if swift.properties != tlc.properties || swift.deadlock != tlc.deadlock {
            difference = "selected property or deadlock verdict"
        }
        let terminal = swift.initialFault != nil || swift.startupInput != nil || tlc.startupCapture != nil
            || swift.initialEvaluationFailure == .violated || tlc.initialEvaluationFailure == .violated
        if terminal {
            guard let rendered = supplied, swift.initialFault != nil, swift.scenario == scenario.name,
                  swift.maximumStates == tlc.maximumStates,
                  swift.initialEvaluationFailure == .violated, tlc.initialEvaluationFailure == .violated,
                  !swift.graphComplete, !tlc.graphComplete, swift.states == 0, swift.edges == 0, swift.initialStates == 0,
                  swift.publicActions == nil, tlc.publicActions == nil, tlc.capture == nil,
                  swift.properties == Dictionary(uniqueKeysWithValues: rendered.checkNames.map { ($0, ValidationVerdict.unavailable) }),
                  swift.properties == tlc.properties, swift.deadlockSelected == rendered.checksDeadlock,
                  swift.deadlock == (rendered.checksDeadlock ? .unavailable : nil), swift.deadlock == tlc.deadlock,
                  !FileManager.default.fileExists(atPath: native.appendingPathComponent("machine.bin.gz").path),
                  !FileManager.default.fileExists(atPath: oracle.appendingPathComponent("tlc-graph").path) else {
                throw ValidationEvidenceComparisonError.invalidEvidence("terminal initial failure scope")
            }
            try ScenarioEvidenceComparison.verifyInitialEvaluationFailure(
                rendered: renderCorpusValidation(scenario, rendered: rendered), caseID: caseID, swift: swift,
                tlc: tlc, oracle: oracle, graphProcess: nil)
        }
        let compareGraph = swift.graphComplete && tlc.graphComplete
        if difference == nil && !terminal {
            let swiftRoot = directory.appendingPathComponent("swift")
            try FileManager.default.createDirectory(at: swiftRoot, withIntermediateDirectories: false)
            spoolDirectories.append(swiftRoot)
            let swiftGraph = try measured("native spool") {
                try spoolNative(native.appendingPathComponent("machine.bin.gz"),
                    caseID: caseID, expectedComplete: swift.graphComplete, actions: actions,
                    in: swiftRoot, executable: spoolExecutable)
            }
            guard swiftGraph.stateCount == swift.states,
                  swiftGraph.initialCount == swift.initialStates,
                  swiftGraph.edgeCount == swift.edges else {
                throw ValidationEvidenceComparisonError.invalidEvidence("native report counts")
            }
            let tlcExitStatus = try verifyTLCProcess(
                oracle.appendingPathComponent("tlc-graph/tlc-process.json"), report: tlc)
            if compareGraph {
                if FileManager.default.fileExists(atPath: oracle.appendingPathComponent("tlc-check").path) {
                    try TLCWitnessVerification.verifyChecked(scenario: scenario, report: tlc,
                        caseID: caseID, oracle: oracle, rendered: renderCorpusValidation(scenario, rendered: supplied))
                }
                let tlcRoot = directory.appendingPathComponent("tlc")
                try FileManager.default.createDirectory(at: tlcRoot, withIntermediateDirectories: false)
                spoolDirectories.append(tlcRoot)
                let tlcGraph = try measured("TLC spool") {
                    try spoolTLC(
                        oracle.appendingPathComponent("tlc-graph/graph-events.bin.gz"),
                        caseID: caseID, actions: actions, in: tlcRoot,
                        executable: spoolExecutable, kind: .native, prepared: prepared, position: supplied?.positionProjection)
                }
                try requireGeneratedStateBudget(tlcGraph, maximumStates: tlc.maximumStates)
                difference = try measured("complete graph") {
                    try Self.compareGraph(swiftGraph: swiftGraph, tlcGraph: tlcGraph,
                        swiftRoot: swiftRoot, tlcRoot: tlcRoot)
                }
            } else {
                guard let witness = swiftGraph.witness else {
                    throw ValidationEvidenceComparisonError.invalidEvidence("native decisive witness")
                }
                let (nativeVerdict, reported): (ValidationVerdict, ValidationVerdict?) = switch witness.kind {
                case .violation: (.violated, swift.properties[witness.property])
                case .reachability: (.reached, swift.properties[witness.property])
                case .deadlock: (.violated, swift.deadlock)
                }
                guard reported == nativeVerdict else {
                    throw ValidationEvidenceComparisonError.invalidEvidence("native decisive witness")
                }
                let tlcWitnessStates = try TLCWitnessVerification.verifyPartial(scenario: scenario, report: tlc,
                    exitStatus: tlcExitStatus, oracle: oracle, rendered: renderCorpusValidation(scenario, rendered: supplied))
                if scenario.checkingMode == .decisiveCounterexample && witness.states != tlcWitnessStates {
                    difference = "shortest decisive witness length"
                }
            }
        }
        let report = ValidationEvidenceComparisonReport(
            schema: "swifttla.validation-evidence-comparison", caseID: caseID,
            result: ComparisonResult(difference: difference), graphCompared: compareGraph, nativeSearch: swift.search,
            difference: difference, initialEvaluationFailure: swift.initialEvaluationFailure,
            properties: swift.properties, deadlock: swift.deadlock,
            deadlockSelected: swift.deadlockSelected)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        try encoder.encode(report).write(to: directory.appendingPathComponent("comparison.json"), options: .atomic)
        return report
    }

    private static func compareGraph(
        swiftGraph: Spool, tlcGraph: Spool, swiftRoot: URL, tlcRoot: URL, terminating: UInt32? = nil
    ) throws -> String? {
        guard swiftGraph.stateCount <= Int(UInt32.max) else {
            throw ValidationEvidenceComparisonError.invalidEvidence("native state count")
        }
        var swiftRanks = [UInt32](repeating: .max, count: swiftGraph.stateCount)
        var tlcRanks = [UInt32](repeating: .max, count: tlcGraph.stateCount)
        let equalStates = try matchStates(
            swiftGraph.states, tlcGraph.states,
            expectedCount: swiftGraph.stateCount
        ) { nativeID, tlcID, rank in
            guard nativeID < UInt64(swiftRanks.count),
                  tlcID < UInt64(tlcRanks.count),
                  swiftRanks[Int(nativeID)] == .max,
                  tlcRanks[Int(tlcID)] == .max,
                  let value = UInt32(exactly: rank), value != .max else {
                throw ValidationEvidenceComparisonError.invalidEvidence("duplicate state identity")
            }
            swiftRanks[Int(nativeID)] = value
            tlcRanks[Int(tlcID)] = value
        }
        guard equalStates, swiftGraph.stateCount == tlcGraph.stateCount else {
            return "complete state set"
        }
        try removeMatchedStateBuckets(swiftGraph.states, tlcGraph.states)
        let swiftInitial = try rankInitials(swiftGraph.initial, ranks: swiftRanks, in: swiftRoot)
        let tlcInitial = try rankInitials(tlcGraph.initial, ranks: tlcRanks, in: tlcRoot)
        if try firstDifference(swiftInitial, tlcInitial) != nil { return "initial state set" }
        guard let ended = try compareBinaryEdges(swiftGraph.edges, tlcGraph.edges,
            stateCount: swiftGraph.stateCount,
            leftEdgeCount: swiftGraph.edgeCount, rightEdgeCount: tlcGraph.edgeCount,
            leftRank: { try Self.rank($0, in: swiftRanks) },
            rightRank: { try Self.rank($0, in: tlcRanks) },
            leftTerminating: terminating) else { return "complete labeled edge set" }
        reportEnded(ended)
        return nil
    }

    private struct StateRecord {
        let key: Data
        let id: UInt64
        let sortKey: UInt64
    }

    private static func matchStates(
        _ leftBuckets: [URL], _ rightBuckets: [URL],
        expectedCount: Int, assign: (UInt64, UInt64, Int) throws -> Void
    ) throws -> Bool {
        guard leftBuckets.count == rightBuckets.count else {
            throw ValidationEvidenceComparisonError.invalidEvidence("state bucket count")
        }
        return try measured("state sort and match") {
            var rank = 0
            for index in leftBuckets.indices {
                let lhs = try stateRecords(leftBuckets[index])
                let rhs = try stateRecords(rightBuckets[index])
                guard lhs.count == rhs.count else { return false }
                var previous: Data?
                for offset in lhs.indices {
                    guard lhs[offset].key == rhs[offset].key,
                          previous != lhs[offset].key else { return false }
                    try assign(lhs[offset].id, rhs[offset].id, rank)
                    previous = lhs[offset].key
                    rank += 1
                }
            }
            return rank == expectedCount
        }
    }

    private static func removeMatchedStateBuckets(_ left: [URL], _ right: [URL]) throws {
        for file in left + right {
            try FileManager.default.removeItem(at: file)
        }
    }

    private static func stateBucketURLs(in directory: URL) -> [URL] {
        (0..<stateBucketCount).map {
            directory.appendingPathComponent("state-bucket-\($0).bin")
        }
    }

    private static func stateRecords(_ input: URL) throws -> [StateRecord] {
        var reader = try BinaryGraphEvidenceReader(input)
        defer { reader.close() }
        var records: [StateRecord] = []
        while try !reader.isAtEnd() {
            let key = try reader.bytes(Int(reader.uint32()))
            let id = try reader.uint64()
            let sortKey = try reader.uint64()
            records.append(StateRecord(key: key, id: id, sortKey: sortKey))
        }
        records.sort {
            if $0.sortKey != $1.sortKey { return $0.sortKey < $1.sortKey }
            return $0.key.lexicographicallyPrecedes($1.key)
        }
        return records
    }

    private struct Spool {
        let states: [URL]
        let initial: URL
        let edges: URL
        let stateCount: Int
        let initialCount: Int
        let edgeCount: Int
        let binaryEdges: Bool
        let witness: NativeDecisiveWitness?

        init(states: [URL], initial: URL, edges: URL, stateCount: Int,
            initialCount: Int = 0, edgeCount: Int = 0, binaryEdges: Bool = false,
            witness: NativeDecisiveWitness? = nil) {
            self.states = states
            self.initial = initial
            self.edges = edges
            self.stateCount = stateCount
            self.initialCount = initialCount
            self.edgeCount = edgeCount
            self.binaryEdges = binaryEdges
            self.witness = witness
        }
    }

    private static func requireGeneratedStateBudget(_ graph: Spool, maximumStates: Int) throws {
        guard graph.stateCount <= maximumStates else {
            throw ValidationEvidenceComparisonError.generatedTLCStateLimitExceeded(
                maximumStates: maximumStates, observedStates: graph.stateCount)
        }
    }

    private struct NativeDecisiveWitness: Codable {
        enum Kind: String, Codable {
            case violation
            case reachability
            case deadlock
        }

        let kind: Kind
        /// The claim the witness reaches or violates; empty for a deadlock.
        let property: String
        let states: Int
    }

    private struct SpoolManifest: Codable {
        let schema: String
        let stateCount: Int
        let initialCount: Int
        let edgeCount: Int
        let binaryEdges: Bool
        let witness: NativeDecisiveWitness?
    }

    package static func writeTLCSpool(
        _ input: URL, caseID: String, actions: [RenderedAction], kind: SpoolKind = .upstream, position: PositionProjection? = nil, in directory: URL
    ) throws {
        let reference = kind.source == .reference
        let spool = try readTLC(input, caseID: caseID, actions: actions,
            includeSourceNames: reference, naming: kind.mergedActions ? referenceActionNaming(caseID) : .named,
            position: reference ? nil : position,
            counter: reference ? referenceCounter(caseID, position: position) : nil, in: directory)
        try writeManifest(spool, in: directory)
    }

    package static func writeNativeSpool(_ input: URL, caseID: String, expectedComplete: Bool,
        actions: [RenderedAction], in directory: URL) throws {
        let spool = try readNative(input, caseID: caseID, expectedComplete: expectedComplete,
            actions: actions, in: directory)
        try writeManifest(spool, in: directory)
    }

    private static func writeManifest(_ spool: Spool, in directory: URL) throws {
        let manifest = SpoolManifest(schema: "swifttla.validation-spool-v7",
            stateCount: spool.stateCount, initialCount: spool.initialCount,
            edgeCount: spool.edgeCount, binaryEdges: spool.binaryEdges, witness: spool.witness)
        try JSONEncoder().encode(manifest).write(
            to: directory.appendingPathComponent("spool.json"), options: .atomic)
    }

    private static func readManifest(in directory: URL) throws -> Spool {
        let manifest = try JSONDecoder().decode(SpoolManifest.self,
            from: Data(contentsOf: directory.appendingPathComponent("spool.json")))
        guard manifest.schema == "swifttla.validation-spool-v7", manifest.binaryEdges,
              manifest.stateCount >= 0, manifest.initialCount >= 0,
              manifest.edgeCount >= 0 else {
            throw ValidationEvidenceComparisonError.invalidEvidence("spool manifest")
        }
        let states = stateBucketURLs(in: directory)
        let initial = directory.appendingPathComponent("initial.raw")
        let edges = directory.appendingPathComponent("edges.raw")
        let files = states + [initial, edges]
        for file in files {
            let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else {
                throw ValidationEvidenceComparisonError.invalidEvidence("spool file")
            }
        }
        return Spool(states: states, initial: initial, edges: edges,
            stateCount: manifest.stateCount, initialCount: manifest.initialCount,
            edgeCount: manifest.edgeCount, binaryEdges: manifest.binaryEdges,
            witness: manifest.witness)
    }

    private static func readBinary(
        _ url: URL, caseID: String, actions: [RenderedAction], producer: UInt8, expectedComplete: Bool,
        includeSourceNames: Bool = false, naming: ActionNaming = .named, position: PositionProjection? = nil,
        counter: CanonicalBinaryState.CounterSplit? = nil, in directory: URL
    ) throws -> Spool {
        let states = stateBucketURLs(in: directory)
        let initial = directory.appendingPathComponent("initial.raw")
        let edges = directory.appendingPathComponent("edges.raw")
        var stateOut = try states.map(BinaryStateWriter.init)
        var initialOut = try ValidationLineWriter(initial)
        var edgeOut = try BinaryEdgeWriter(edges)
        defer {
            for index in stateOut.indices { try? stateOut[index].close() }
            try? initialOut.close()
            try? edgeOut.close()
        }
        let footerLength: UInt64 = 1 + 8 * 8 + 1 + 32
        let referenceRecord = includeSourceNames ? PortCatalog.current.referenceRecords[caseID] : nil
        let referenceTuples = includeSourceNames ? PortCatalog.current.referenceTuples[caseID] ?? [:] : [:]
        let referenceConstants = includeSourceNames ? PortCatalog.current.referenceConstants[caseID] ?? [] : []
        let referenceVariants = includeSourceNames ? PortCatalog.current.referenceVariants[caseID] ?? [:] : [:]
        let referenceValues = includeSourceNames ? PortCatalog.current.referenceValues[caseID] ?? [:] : [:]
        var reader = try BinaryGraphEvidenceReader(url, checksumFooterLength: footerLength)
        defer { reader.close() }
        guard try reader.bytes(8) == Data("STLAGRF2".utf8),
              try reader.byte() == producer,
              try reader.string() == caseID else {
            throw ValidationEvidenceComparisonError.invalidEvidence("binary graph header")
        }
        let runID = try reader.string()
        guard producer == 1 ? UUID(uuidString: runID) != nil : runID.isEmpty else {
            throw ValidationEvidenceComparisonError.invalidEvidence("binary graph run ID")
        }
        let declaredNative = Dictionary(uniqueKeysWithValues: actions.map {
            ($0.emittedInvocationName, $0.renderedName)
        })
        var declaredTLC: [String: Set<String>] = [:]
        for action in actions {
            let arguments = action.arguments.map(\.description)
            let names = includeSourceNames ? [action.emittedBaseName, action.sourceName] : [action.emittedBaseName]
            for name in names {
                let key = tlaInvocationLocationIdentity(action: name, arguments: arguments)
                declaredTLC[key, default: []].insert(action.renderedName)
            }
        }
        let labels = try comparisonLabels(actions, naming: naming)
        let labelIDs = Dictionary(uniqueKeysWithValues: labels.enumerated().map {
            ($0.element, UInt32($0.offset))
        })
        let portActions = Dictionary(actions.map { ($0.renderedName, $0) }, uniquingKeysWith: { first, _ in first })
        let referenceNext = tlaInvocationLocationIdentity(action: unnamedActionLabel, arguments: [])
        var actionIDs: [UInt32] = []
        // The port action each binary action resolves to, and whether an edge takes it.
        var resolvedActions: [RenderedAction?] = []
        var actionTaken: [Bool] = []
        var fingerprintIDs: [UInt64: UInt32] = [:]
        var stateCount = 0
        var initialCount = 0
        var edgeCount = 0
        var excludedCount = 0
        var unsupportedCount = 0
        var violationCount = 0
        var deadlockCount = 0
        var reachabilityCount = 0
        var evaluationFailureSeen = false
        var depths: [Int?] = []
        var witness: NativeDecisiveWitness?
        var pendingRepresentative: UInt64?
        var pendingPropertyRepresentative = false
        while true {
            let footerOffset = reader.offset
            let tag = try reader.byte()
            if pendingRepresentative != nil && tag != 9 {
                throw ValidationEvidenceComparisonError.invalidEvidence("missing view representative")
            }
            if pendingPropertyRepresentative && tag != 10 {
                throw ValidationEvidenceComparisonError.invalidEvidence("missing view property representative")
            }
            switch tag {
            case 1:
                let id = try reader.uint32()
                guard UInt64(id) == UInt64(actionIDs.count) else {
                    throw ValidationEvidenceComparisonError.invalidEvidence("binary action order")
                }
                let name = try reader.string()
                let location = try reader.string()
                // TLC names every step of a one-conjunct next-state relation after it: usually Next, HNext for HDiskSynod.
                let nextName = PortCatalog.current.referenceNextNames[caseID] ?? unnamedActionLabel
                let unnamedNext = name == nextName && (location.isEmpty || location.hasPrefix("<\(nextName) line "))
                let resolved: String?
                if producer == 1 {
                    if includeSourceNames, naming == .unnamed {
                        guard unnamedNext else {
                            throw ValidationEvidenceComparisonError.invalidEvidence(
                                "named action \(name) in a reference listed as unnamed")
                        }
                        resolved = nil
                    } else if includeSourceNames, unnamedNext, case .merged = naming {
                        resolved = nil
                    } else if includeSourceNames, unnamedNext, declaredTLC[referenceNext] == nil {
                        throw ValidationEvidenceComparisonError.invalidEvidence(
                            "unnamed TLC action Next in a reference whose case lists no merged actions")
                    } else {
                        resolved = try resolvedAction(name: name, location: location, declared: declaredTLC)
                    }
                } else {
                    guard location.isEmpty, let native = declaredNative[name] else {
                        throw ValidationEvidenceComparisonError.invalidEvidence("native action")
                    }
                    resolved = native
                }
                let action = try resolved.map { rendered in
                    guard let action = portActions[rendered] else {
                        throw ValidationEvidenceComparisonError.invalidEvidence("binary action label")
                    }
                    return action
                }
                if includeSourceNames, let action, naming.merges(action) {
                    throw ValidationEvidenceComparisonError.invalidEvidence(
                        "TLC names merged action \(action.sourceName) as \(name)")
                }
                guard let labelID = labelIDs[action.map(naming.label) ?? unnamedActionLabel] else {
                    throw ValidationEvidenceComparisonError.invalidEvidence("binary action label")
                }
                actionIDs.append(labelID)
                resolvedActions.append(action)
                actionTaken.append(false)
            case 2:
                let identity = try reader.uint64()
                let initialFlag = try reader.byte()
                guard initialFlag <= 1 else {
                    throw ValidationEvidenceComparisonError.invalidEvidence("binary initial flag")
                }
                let localID: UInt64
                if producer == 1 {
                    guard stateCount < Int(UInt32.max),
                          fingerprintIDs.updateValue(UInt32(stateCount), forKey: identity) == nil else {
                        throw ValidationEvidenceComparisonError.invalidEvidence("TLC state identity")
                    }
                    localID = UInt64(stateCount)
                } else {
                    guard identity == UInt64(stateCount) else {
                        throw ValidationEvidenceComparisonError.invalidEvidence("native state identity")
                    }
                    localID = identity
                }
                let input = try reader.bytes(Int(reader.uint32()))
                let key: Data
                var mapped: Data
                do {
                    try CanonicalBinaryState.validate(input)
                    mapped = try CanonicalBinaryState.mappingUpstreamValues(
                        CanonicalBinaryState.mappingUpstreamTuples(input, layouts: referenceTuples),
                        constants: referenceConstants, variants: referenceVariants, values: referenceValues)
                } catch { throw ValidationEvidenceComparisonError.invalidEvidence("binary state key") }
                if let counter { mapped = try CanonicalBinaryState.splittingCounter(mapped, counter) }
                do {
                    if let position {
                        key = try CanonicalBinaryState.mappingPosition(mapped, position)
                    } else {
                        key = try referenceRecord.map { try CanonicalBinaryState.wrappingIndexedField(in: mapped, layout: $0) } ?? mapped
                    }
                } catch { throw ValidationEvidenceComparisonError.invalidEvidence("binary state key") }
                pendingRepresentative = CanonicalBinaryState.isView(key) ? identity : nil
                let digest = Crypto.SHA256.hash(data: key)
                let bucket = digest.withUnsafeBytes { Int($0[0]) & (stateBucketCount - 1) }
                let sortKey = digest.prefix(8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
                try stateOut[bucket].append(key: key, id: localID, sortKey: sortKey)
                stateCount += 1
                if producer == 2 && !expectedComplete { depths.append(initialFlag == 1 ? 0 : nil) }
                if initialFlag == 1 {
                    initialCount += 1
                    try initialOut.append(String(localID))
                }
            case 3:
                let source = try reader.uint64()
                let action = try reader.uint32()
                let target = try reader.uint64()
                let sourceID: UInt64
                let targetID: UInt64
                if producer == 1 {
                    guard let sourceIndex = fingerprintIDs[source],
                          let targetIndex = fingerprintIDs[target] else {
                        throw ValidationEvidenceComparisonError.invalidEvidence("binary edge identity")
                    }
                    sourceID = UInt64(sourceIndex)
                    targetID = UInt64(targetIndex)
                } else {
                    guard source < UInt64(stateCount), target < UInt64(stateCount) else {
                        throw ValidationEvidenceComparisonError.invalidEvidence("binary edge identity")
                    }
                    sourceID = source
                    targetID = target
                }
                guard UInt64(action) < UInt64(actionIDs.count) else {
                    throw ValidationEvidenceComparisonError.invalidEvidence("binary edge identity")
                }
                try edgeOut.append(source: sourceID, action: actionIDs[Int(action)], target: targetID)
                actionTaken[Int(action)] = true
                if producer == 2 && !expectedComplete && depths[Int(target)] == nil {
                    guard let sourceDepth = depths[Int(source)] else {
                        throw ValidationEvidenceComparisonError.invalidEvidence("native witness path")
                    }
                    depths[Int(target)] = sourceDepth + 1
                }
                edgeCount += 1
            case 4:
                let source = try reader.uint64()
                _ = try reader.uint64()
                let flags = try reader.uint16()
                let predicate = try reader.string()
                guard producer == 1, fingerprintIDs[source] != nil, flags == 2,
                      !predicate.isEmpty else {
                    throw ValidationEvidenceComparisonError.invalidEvidence("TLC excluded transition")
                }
                excludedCount += 1
            case 5:
                let callback = try reader.string()
                let reason = try reader.string()
                guard producer == 1, callback == "writeState.visualization",
                      reason == "callback has no Action identity: STUTTERING" else {
                    throw ValidationEvidenceComparisonError.invalidEvidence("unsupported TLC callback")
                }
                unsupportedCount += 1
            case 6, 8:
                guard producer == 2 else {
                    throw ValidationEvidenceComparisonError.invalidEvidence("TLC property event")
                }
                let property = try reader.string()
                let key = try reader.bytes(Int(reader.uint32()))
                let predecessor = try reader.uint64()
                let action = try reader.uint32()
                do { try CanonicalBinaryState.validate(key) }
                catch { throw ValidationEvidenceComparisonError.invalidEvidence("native property state") }
                pendingPropertyRepresentative = CanonicalBinaryState.isView(key)
                guard !property.isEmpty,
                      predecessor == UInt64.max || predecessor < UInt64(stateCount),
                      action == UInt32.max || UInt64(action) < UInt64(actionIDs.count) else {
                    throw ValidationEvidenceComparisonError.invalidEvidence("native property event")
                }
                if tag == 6 { violationCount += 1 }
                else { reachabilityCount += 1 }
                if !expectedComplete {
                    guard witness == nil,
                          (predecessor == UInt64.max) == (action == UInt32.max) else {
                        throw ValidationEvidenceComparisonError.invalidEvidence("native decisive witness")
                    }
                    let length: Int
                    if predecessor == UInt64.max { length = 1 }
                    else {
                        guard let predecessorDepth = depths[Int(predecessor)] else {
                            throw ValidationEvidenceComparisonError.invalidEvidence("native witness path")
                        }
                        length = predecessorDepth + 2
                    }
                    witness = NativeDecisiveWitness(kind: tag == 6 ? .violation : .reachability,
                        property: property, states: length)
                }
            case 7:
                let state = try reader.uint64()
                guard producer == 2, state < UInt64(stateCount) else {
                    throw ValidationEvidenceComparisonError.invalidEvidence("native deadlock event")
                }
                deadlockCount += 1
                if !expectedComplete {
                    guard witness == nil, let depth = depths[Int(state)] else {
                        throw ValidationEvidenceComparisonError.invalidEvidence("native decisive witness")
                    }
                    witness = NativeDecisiveWitness(kind: .deadlock, property: "", states: depth + 1)
                }
            case 9:
                let identity = try reader.uint64()
                let representative = try reader.bytes(Int(reader.uint32()))
                guard pendingRepresentative == identity,
                      !CanonicalBinaryState.isView(representative) else {
                    throw ValidationEvidenceComparisonError.invalidEvidence("view representative identity")
                }
                do { try CanonicalBinaryState.validate(representative) }
                catch { throw ValidationEvidenceComparisonError.invalidEvidence("view representative value") }
                pendingRepresentative = nil
            case 10:
                guard pendingPropertyRepresentative else {
                    throw ValidationEvidenceComparisonError.invalidEvidence("unexpected property representative")
                }
                let representative = try reader.bytes(Int(reader.uint32()))
                guard !CanonicalBinaryState.isView(representative) else {
                    throw ValidationEvidenceComparisonError.invalidEvidence("view property representative value")
                }
                do { try CanonicalBinaryState.validate(representative) }
                catch { throw ValidationEvidenceComparisonError.invalidEvidence("view property representative value") }
                pendingPropertyRepresentative = false
            case 11:
                let source = try reader.uint64()
                let action = try reader.uint32()
                guard producer == 2, !expectedComplete, !evaluationFailureSeen,
                      source < UInt64(stateCount), UInt64(action) < UInt64(actionIDs.count) else {
                    throw ValidationEvidenceComparisonError.invalidEvidence("native evaluation failure identity")
                }
                _ = try BinaryEvaluationFailure.read(from: &reader)
                evaluationFailureSeen = true
            case 255:
                let counts = try (0..<8).map { _ in try reader.uint64() }
                let completion = try reader.byte()
                let checksum = try reader.bytes(32)
                let expectedCompletion = producer == 1 ? completion == 0
                    : expectedComplete ? completion == 0 && !evaluationFailureSeen
                    : completion == 3 ? evaluationFailureSeen
                    : (completion == 1 || completion == 2) && !evaluationFailureSeen
                guard counts == [stateCount, initialCount, edgeCount, excludedCount,
                    unsupportedCount, violationCount, deadlockCount, reachabilityCount].map(UInt64.init),
                    expectedCompletion, try reader.isAtEnd(),
                    checksum == (try reader.sha256Prefix(endingAt: footerOffset)) else {
                    throw ValidationEvidenceComparisonError.invalidEvidence("binary graph footer")
                }
                if evaluationFailureSeen {
                    throw ValidationEvidenceComparisonError.invalidEvidence("unmatched native evaluation failure")
                }
                if !includeSourceNames, case .merged(let names) = naming {
                    let taken = Set(zip(resolvedActions, actionTaken).compactMap { $1 ? $0?.sourceName : nil })
                    if let missing = names.subtracting(taken).sorted().first {
                        throw ValidationEvidenceComparisonError.invalidEvidence(
                            "merged action \(missing) never occurs in the port graph")
                    }
                }
                if producer == 2 && !expectedComplete {
                    guard let witness,
                          (completion == 1 && witness.kind != .reachability)
                            || (completion == 2 && witness.kind == .reachability) else {
                        throw ValidationEvidenceComparisonError.invalidEvidence("native decisive witness")
                    }
                }
                for index in stateOut.indices { try stateOut[index].close() }
                try initialOut.close()
                try edgeOut.close()
                return Spool(states: states, initial: initial, edges: edges,
                    stateCount: stateCount, initialCount: initialCount,
                    edgeCount: edgeCount, binaryEdges: true, witness: witness)
            default:
                throw ValidationEvidenceComparisonError.invalidEvidence("binary graph event")
            }
        }
    }

    private static func spoolTLC(
        _ input: URL, caseID: String, actions: [RenderedAction],
        in directory: URL, executable: URL?, kind: SpoolKind, prepared: GeneratedSpool? = nil, position: PositionProjection? = nil) throws -> Spool {
        if let prepared, kind.source != .reference, !kind.mergedActions, prepared.input == input,
           prepared.caseID == caseID, prepared.actions == actions, prepared.position == position {
            try prepared.materialize(in: directory, consuming: kind.source == .upstream)
            return try readManifest(in: directory)
        }
        if let executable {
            try runSpool(executable, arguments: ["compare", "spool-tlc", "--kind", kind.argument,
                "--case", caseID, "--input", input.path, "--output", directory.path])
        } else {
            try writeTLCSpool(input, caseID: caseID, actions: actions, kind: kind, position: position, in: directory)
        }
        return try readManifest(in: directory)
    }

    private static func spoolNative(_ input: URL, caseID: String, expectedComplete: Bool,
        actions: [RenderedAction], in directory: URL, executable: URL?) throws -> Spool {
        guard let executable else {
            return try readNative(input, caseID: caseID, expectedComplete: expectedComplete,
                actions: actions, in: directory)
        }
        try runSpool(executable, arguments: ["compare", "spool-native", "--case", caseID,
            "--input", input.path, "--complete", expectedComplete ? "true" : "false",
            "--output", directory.path])
        return try readManifest(in: directory)
    }

    private static func runSpool(_ executable: URL, arguments: [String]) throws {
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw ValidationEvidenceComparisonError.invalidEvidence("spool executable")
        }
        let process = Process()
        let time = URL(fileURLWithPath: "/usr/bin/time")
        #if canImport(Darwin)
        let timingArguments = ["-l"]
        #else
        let timingArguments = ["-v"]
        #endif
        if FileManager.default.isExecutableFile(atPath: time.path) {
            process.executableURL = time
            process.arguments = timingArguments + [executable.path] + arguments
        } else {
            process.executableURL = executable
            process.arguments = arguments
        }
        process.standardOutput = FileHandle.standardOutput
        process.standardError = FileHandle.standardError
        try process.run()
        process.waitUntilExit()
        guard process.terminationReason == .exit, process.terminationStatus == 0 else {
            throw ValidationEvidenceComparisonError.spoolingFailed(process.terminationStatus)
        }
    }

    private static func readNative(
        _ url: URL, caseID: String, expectedComplete: Bool,
        actions: [RenderedAction], naming: ActionNaming = .named, in directory: URL
    ) throws -> Spool {
        guard url.pathExtension == "bin" || url.lastPathComponent.hasSuffix(".bin.gz") else {
            throw ValidationEvidenceComparisonError.invalidEvidence("native binary evidence required")
        }
        return try readBinary(url, caseID: caseID, actions: actions,
            producer: 2, expectedComplete: expectedComplete, naming: naming, in: directory)
    }

    private static func readTLC(
        _ url: URL, caseID: String, actions: [RenderedAction],
        includeSourceNames: Bool, naming: ActionNaming = .named, position: PositionProjection? = nil,
        counter: CanonicalBinaryState.CounterSplit? = nil, in directory: URL
    ) throws -> Spool {
        guard url.pathExtension == "bin" || url.lastPathComponent.hasSuffix(".bin.gz") else {
            throw ValidationEvidenceComparisonError.invalidEvidence("TLC binary evidence required")
        }
        return try readBinary(url, caseID: caseID, actions: actions,
            producer: 1, expectedComplete: true, includeSourceNames: includeSourceNames,
            naming: naming, position: position, counter: counter, in: directory)
    }
    private static func resolvedAction(name: String, location: String,
        declared: [String: Set<String>]) throws -> String {
        let direct = tlaInvocationLocationIdentity(action: name, arguments: [])
        func declaredLabel(_ key: String) throws -> String? {
            guard let labels = declared[key] else { return nil }
            guard labels.count == 1 else {
                throw ValidationEvidenceComparisonError.invalidEvidence("ambiguous TLC action \(key)")
            }
            return labels.first
        }
        if location.isEmpty {
            guard let label = try declaredLabel(direct) else {
                throw ValidationEvidenceComparisonError.invalidEvidence("undeclared TLC action \(direct)")
            }
            return label
        }
        guard location.hasPrefix("<") else {
            throw ValidationEvidenceComparisonError.invalidEvidence("TLC action location")
        }
        let end: String.Index
        if let suffix = location.range(of: ") line ", options: .backwards) {
            end = location.index(after: suffix.lowerBound)
        } else if let suffix = location.range(of: " line ") {
            end = suffix.lowerBound
        } else {
            throw ValidationEvidenceComparisonError.invalidEvidence("TLC action location")
        }
        let invocation = String(location[location.index(after: location.startIndex)..<end])
        let identity: String
        if let opening = invocation.firstIndex(of: "(") {
            guard invocation.last == ")", opening > invocation.startIndex else {
                throw ValidationEvidenceComparisonError.invalidEvidence("TLC action location")
            }
            let arguments = String(invocation[invocation.index(after: opening)..<invocation.index(before: invocation.endIndex)])
            identity = tlaInvocationLocationIdentity(action: String(invocation[..<opening]),
                arguments: try TLCValueParser.components(arguments))
        } else {
            guard !invocation.isEmpty else {
                throw ValidationEvidenceComparisonError.invalidEvidence("TLC action location")
            }
            identity = tlaInvocationLocationIdentity(action: invocation, arguments: [])
        }
        let outer = try declaredLabel(direct)
        let inner = try declaredLabel(identity)
        if let outer, let inner, outer != inner {
            throw ValidationEvidenceComparisonError.invalidEvidence("ambiguous TLC action \(direct) or \(identity)")
        }
        guard let label = outer ?? inner else {
            throw ValidationEvidenceComparisonError.invalidEvidence("undeclared TLC action \(identity)")
        }
        return label
    }

    private static func rankInitials(_ raw: URL, ranks: [UInt32], in directory: URL) throws -> URL {
        try rewrite(raw, in: directory) { fields in
            guard fields.count == 1, let id = Int(fields[0]), id >= 0, id < ranks.count,
                  ranks[id] != .max else { throw ValidationEvidenceComparisonError.invalidEvidence("initial state ID") }
            return String(ranks[id])
        }
    }

    private static func rank(_ id: UInt64, in ranks: [UInt32]) throws -> UInt32 {
        guard id < UInt64(ranks.count), ranks[Int(id)] != .max else {
            throw ValidationEvidenceComparisonError.invalidEvidence("edge rank")
        }
        return ranks[Int(id)]
    }

    private struct RankedAdjacency {
        let offsets: [Int]
        let pairs: [UInt64]
    }

    private struct RankedEdgeBuckets {
        let files: [URL]
        let counts: [Int]
    }

    private static let terminatingActionLabel = "Terminating"

    /// The labels edges are compared by. Against a reference that names no actions, every port step is one `Next`,
    /// except PlusCal's `Terminating`, which stays apart so the edge match can tell it from a real step. Against a
    /// reference that leaves some steps unnamed, the listed actions are one `Next` and the others keep their names.
    private static func comparisonLabels(_ actions: [RenderedAction], naming: ActionNaming) throws -> [String] {
        if case .merged = naming,
           actions.contains(where: { !naming.merges($0) && $0.renderedName == unnamedActionLabel }) {
            throw ValidationEvidenceComparisonError.invalidEvidence("port action Next is not one of the merged actions")
        }
        return Set(actions.map(naming.label)).sorted()
    }

    /// The label of PlusCal's `Terminating` step, when the port has one.
    private static func terminatingLabel(_ actions: [RenderedAction], naming: ActionNaming) throws -> UInt32? {
        try comparisonLabels(actions, naming: naming).firstIndex(of: terminatingActionLabel).map(UInt32.init)
    }

    private static func reportEnded(_ count: Int) {
        guard count > 0 else { return }
        FileHandle.standardError.write(Data(
            "comparison: \(count) final states end with Terminating where the reference stops\n".utf8))
    }

    /// Compares two ranked edge sets, and returns how many left edges were accepted as a finished behavior's end, or
    /// nil when the sets differ.
    ///
    /// PlusCal ends a finished algorithm with `Terminating`, a step that changes nothing, so TLC does not report the
    /// final state as a deadlock. A spec written without PlusCal simply stops there. In TLA, a behavior that stops
    /// and one that stutters forever are the same behavior. So one left edge has no right twin and still matches:
    /// a `Terminating` self-loop (`leftTerminating`) from a state where the right side has no step at all. Every other
    /// edge, a `Terminating` that moves or one beside a right step included, must match exactly.
    private static func compareBinaryEdges(
        _ left: URL, _ right: URL, stateCount: Int, leftEdgeCount: Int, rightEdgeCount: Int,
        leftRank: (UInt64) throws -> UInt32, rightRank: (UInt64) throws -> UInt32, leftTerminating: UInt32? = nil
    ) throws -> Int? {
        let lhs = try measured("left edge ranking") {
            try rankEdgeBuckets(left, stateCount: stateCount,
                edgeCount: leftEdgeCount, rank: leftRank)
        }
        try FileManager.default.removeItem(at: left)
        let rhs = try measured("right edge ranking") {
            try rankEdgeBuckets(right, stateCount: stateCount,
                edgeCount: rightEdgeCount, rank: rightRank)
        }
        try FileManager.default.removeItem(at: right)
        return try measured("edge match") {
            var ended = 0
            for bucket in 0..<edgeBucketCount {
                let left = try rankedAdjacency(lhs.files[bucket], stateCount: stateCount,
                    bucket: bucket, edgeCount: lhs.counts[bucket])
                let right = try rankedAdjacency(rhs.files[bucket], stateCount: stateCount,
                    bucket: bucket, edgeCount: rhs.counts[bucket])
                for source in 0..<(left.offsets.count - 1) {
                    var leftIndex = left.offsets[source]
                    var rightIndex = right.offsets[source]
                    let leftEnd = left.offsets[source + 1]
                    let rightEnd = right.offsets[source + 1]
                    if let leftTerminating, rightIndex == rightEnd, leftIndex < leftEnd {
                        let stutter = UInt64(leftTerminating) << 32 | UInt64(source * edgeBucketCount + bucket)
                        guard left.pairs[leftIndex..<leftEnd].allSatisfy({ $0 == stutter }) else { return nil }
                        ended += 1
                        continue
                    }
                    while leftIndex < leftEnd && rightIndex < rightEnd {
                        let pair = left.pairs[leftIndex]
                        if pair != right.pairs[rightIndex] { return nil }
                        repeat { leftIndex += 1 } while leftIndex < leftEnd && left.pairs[leftIndex] == pair
                        repeat { rightIndex += 1 } while rightIndex < rightEnd && right.pairs[rightIndex] == pair
                    }
                    if leftIndex != leftEnd || rightIndex != rightEnd { return nil }
                }
            }
            return ended
        }
    }

    private static func rankEdgeBuckets(_ input: URL, stateCount: Int, edgeCount: Int,
        rank: (UInt64) throws -> UInt32) throws -> RankedEdgeBuckets {
        let bytes = try Data(contentsOf: input, options: .mappedIfSafe)
        guard stateCount >= 0, edgeCount >= 0, edgeCount <= Int.max / 12,
              bytes.count == edgeCount * 12 else {
            throw ValidationEvidenceComparisonError.invalidEvidence("raw edge length")
        }
        let directory = input.deletingLastPathComponent().appendingPathComponent("ranked-edge-buckets")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let files = (0..<edgeBucketCount).map {
            directory.appendingPathComponent("bucket-\($0).bin")
        }
        var writers = try files.map(RankedEdgeBucketWriter.init)
        var closed = false
        defer {
            if !closed {
                for index in writers.indices { try? writers[index].close() }
            }
        }
        var counts = [Int](repeating: 0, count: edgeBucketCount)
        var previousSourceID: UInt64?
        var previousSourceRank: UInt32 = 0
        try bytes.withUnsafeBytes { raw in
            for edge in 0..<edgeCount {
                let base = edge * 12
                let sourceID = UInt64(UInt32(bigEndian: raw.loadUnaligned(fromByteOffset: base, as: UInt32.self)))
                let action = UInt32(bigEndian: raw.loadUnaligned(fromByteOffset: base + 4, as: UInt32.self))
                let targetID = UInt64(UInt32(bigEndian: raw.loadUnaligned(fromByteOffset: base + 8, as: UInt32.self)))
                let source: UInt32
                if previousSourceID == sourceID {
                    source = previousSourceRank
                } else {
                    source = try rank(sourceID)
                    previousSourceID = sourceID
                    previousSourceRank = source
                }
                let target = try rank(targetID)
                guard UInt64(source) < UInt64(stateCount), UInt64(target) < UInt64(stateCount) else {
                    throw ValidationEvidenceComparisonError.invalidEvidence("edge rank")
                }
                let bucket = Int(source) % edgeBucketCount
                try writers[bucket].append(source: source, action: action, target: target)
                counts[bucket] += 1
            }
        }
        for index in writers.indices { try writers[index].close() }
        closed = true
        return RankedEdgeBuckets(files: files, counts: counts)
    }

    private static func rankedAdjacency(_ input: URL, stateCount: Int,
        bucket: Int, edgeCount: Int) throws -> RankedAdjacency {
        let bytes = try Data(contentsOf: input, options: .mappedIfSafe)
        guard edgeCount >= 0, edgeCount <= Int.max / 12,
              bytes.count == edgeCount * 12 else {
            throw ValidationEvidenceComparisonError.invalidEvidence("ranked edge length")
        }
        let localSources = stateCount / edgeBucketCount
            + (bucket < stateCount % edgeBucketCount ? 1 : 0)
        var offsets = [Int](repeating: 0, count: localSources + 1)
        try bytes.withUnsafeBytes { raw in
            for edge in 0..<edgeCount {
                let base = edge * 12
                let source = UInt32(bigEndian: raw.loadUnaligned(fromByteOffset: base, as: UInt32.self))
                guard UInt64(source) < UInt64(stateCount), Int(source) % edgeBucketCount == bucket else {
                    throw ValidationEvidenceComparisonError.invalidEvidence("source edge rank")
                }
                offsets[Int(source) / edgeBucketCount + 1] += 1
            }
        }
        for index in 1..<offsets.count { offsets[index] += offsets[index - 1] }
        var cursors = offsets
        var pairs = [UInt64](repeating: 0, count: edgeCount)
        try bytes.withUnsafeBytes { raw in
            for edge in 0..<edgeCount {
                let base = edge * 12
                let source = UInt32(bigEndian: raw.loadUnaligned(fromByteOffset: base, as: UInt32.self))
                let action = UInt32(bigEndian: raw.loadUnaligned(fromByteOffset: base + 4, as: UInt32.self))
                let target = UInt32(bigEndian: raw.loadUnaligned(fromByteOffset: base + 8, as: UInt32.self))
                guard UInt64(target) < UInt64(stateCount) else {
                    throw ValidationEvidenceComparisonError.invalidEvidence("target edge rank")
                }
                let localSource = Int(source) / edgeBucketCount
                pairs[cursors[localSource]] = (UInt64(action) << 32) | UInt64(target)
                cursors[localSource] += 1
            }
        }
        pairs.withUnsafeMutableBufferPointer { buffer in
            for source in 0..<localSources {
                let start = offsets[source]
                let end = offsets[source + 1]
                if end - start > 1 {
                    var segment = UnsafeMutableBufferPointer(rebasing: buffer[start..<end])
                    segment.sort()
                }
            }
        }
        return RankedAdjacency(offsets: offsets, pairs: pairs)
    }

    private static func rewrite(_ raw: URL, in directory: URL,
        transform: ([String]) throws -> String) throws -> URL {
        var reader = try ValidationLineReader(raw)
        defer { reader.close() }
        let ranked = directory.appendingPathComponent(raw.lastPathComponent + ".ranked")
        var writer = try ValidationLineWriter(ranked)
        defer { try? writer.close() }
        try consumeValidationLines(&reader) { line in
            let fields = String(decoding: line, as: UTF8.self).split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            try writer.append(transform(fields))
        }
        try writer.close()
        return try sorted(ranked, in: directory, unique: true)
    }

    private static func sorted(_ input: URL, in directory: URL, unique: Bool = false) throws -> URL {
        let output = directory.appendingPathComponent(input.lastPathComponent + ".sorted")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sort")
        process.arguments = (unique ? ["-u"] : []) + ["-o", output.path, input.path]
        var environment = ProcessInfo.processInfo.environment
        environment["LC_ALL"] = "C"
        process.environment = environment
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw ValidationEvidenceComparisonError.sortingFailed(process.terminationStatus)
        }
        return output
    }

    private static func firstDifference(_ left: URL, _ right: URL) throws -> String? {
        var lhs = try ValidationLineReader(left)
        var rhs = try ValidationLineReader(right)
        defer { lhs.close(); rhs.close() }
        while true {
            let a = try lhs.next()
            let b = try rhs.next()
            if a != b { return "records differ" }
            if a == nil { return nil }
        }
    }

    private static func verifyTLCProcess(_ url: URL, report: GeneratedTLCOracleReport) throws -> Int {
        let data = try Data(contentsOf: url)
        guard let process = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let invocation = process["invocation"] as? [String: Any],
              let status = invocation["exitStatus"] as? Int else {
            throw ValidationEvidenceComparisonError.invalidEvidence("TLC process outcome")
        }
        let decisiveSafety = report.properties.values.contains { $0 == .violated || $0 == .reached }
        guard (report.graphComplete && status == 0)
            || (!report.graphComplete && status == 11 && report.deadlock == .violated)
            || (!report.graphComplete && status == 12 && decisiveSafety
                && (!report.deadlockSelected || report.deadlock == .unavailable)) else {
            throw ValidationEvidenceComparisonError.invalidEvidence("TLC process outcome")
        }
        return status
    }
}

private struct RankedEdgeBucketWriter {
    private let handle: FileHandle
    private var buffer = Data()

    init(_ url: URL) throws {
        try Data().write(to: url, options: .withoutOverwriting)
        handle = try FileHandle(forWritingTo: url)
        buffer.reserveCapacity(262_144)
    }

    mutating func append(source: UInt32, action: UInt32, target: UInt32) throws {
        uint32(source)
        uint32(action)
        uint32(target)
        if buffer.count >= 262_144 { try flush() }
    }

    mutating func close() throws {
        try flush()
        try handle.close()
    }

    private mutating func uint32(_ value: UInt32) {
        var encoded = value.bigEndian
        withUnsafeBytes(of: &encoded) { buffer.append(contentsOf: $0) }
    }

    private mutating func flush() throws {
        guard !buffer.isEmpty else { return }
        try handle.writeEvidenceChunk(buffer)
        buffer.removeAll(keepingCapacity: true)
    }
}

func withEvidenceAutoreleasePool<Result>(_ body: () throws -> Result) rethrows -> Result {
    #if canImport(Darwin)
    return try autoreleasepool(invoking: body)
    #else
    return try body()
    #endif
}

private func consumeValidationLines(_ reader: inout ValidationLineReader,
    _ consume: (Data) throws -> Void) throws {
    var finished = false
    while !finished {
        try withEvidenceAutoreleasePool {
            for _ in 0..<1_024 {
                guard let line = try reader.next() else {
                    finished = true
                    break
                }
                try consume(line)
            }
        }
    }
}

private struct ValidationLineReader {
    private let handle: FileHandle
    private var buffer = Data()
    private var cursor = 0

    init(_ url: URL) throws {
        handle = try FileHandle(forReadingFrom: url)
    }
    mutating func next() throws -> Data? {
        while true {
            if let newline = buffer[cursor...].firstIndex(of: 10) {
                let line = buffer.subdata(in: cursor..<newline)
                cursor = newline + 1
                return line
            }
            let chunk = try handle.read(upToCount: 1_048_576) ?? Data()
            if chunk.isEmpty {
                guard cursor == buffer.count else {
                    throw ValidationEvidenceComparisonError.invalidEvidence("unterminated line")
                }
                return nil
            }
            if cursor > 0 {
                buffer.removeSubrange(0..<cursor)
                cursor = 0
            }
            buffer.append(chunk)
        }
    }
    func close() {
        try? handle.close()
    }
}

private struct ValidationLineWriter {
    private let handle: FileHandle
    private var buffer = Data()

    init(_ url: URL) throws {
        try Data().write(to: url, options: .withoutOverwriting)
        handle = try FileHandle(forWritingTo: url)
        buffer.reserveCapacity(1_048_576)
    }
    mutating func append(_ line: String) throws {
        let size = line.utf8.count + 1
        if buffer.count + size > 1_048_576 { try flush() }
        buffer.append(contentsOf: line.utf8)
        buffer.append(10)
    }
    mutating func close() throws {
        try flush()
        try handle.close()
    }
    private mutating func flush() throws {
        guard !buffer.isEmpty else { return }
        try handle.writeEvidenceChunk(buffer)
        buffer.removeAll(keepingCapacity: true)
    }
}
