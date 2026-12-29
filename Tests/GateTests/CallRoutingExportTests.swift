import Foundation
import SwiftTLACheckedModel
import SwiftTLAGateCore
import Testing

extension CheckedOutputTLCTests {
    private func callRouting(mutatingParent mutate: (String) throws -> String = { $0 }) throws -> Model {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let files = ["Sources/EngineModels/AdmissionRules.swift", "Sources/EngineModels/SelfChecks/CallSlotFixtures.swift",
                     "Sources/EngineModels/SelfChecks/CallRoutingFixtures.swift"]
        let sources = try files.map { path in
            let file = root.appendingPathComponent(path)
            let name = file.deletingPathExtension().lastPathComponent
            let source = try String(contentsOf: file, encoding: .utf8)
            return (file: file.path, source: name == "CallRoutingFixtures" ? try mutate(source) : source)
        }
        let result = Gate.check(sources: sources)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        return try #require(result.models.first { $0.name.swift == "CallRouting" })
    }

    /// TLC's record field order can vary between modules. Preserve each named
    /// value while sorting record fields, and keep the inbox sequence in order.
    private static func callRoutingState(_ state: Event.State) throws -> String {
        func normalizeRecord(_ value: String) throws -> String {
            guard value.hasPrefix("[") else { return value }
            let fields = try DirectedStoreGraphTests.record(value).mapValues(normalizeRecord)
            return "[" + fields.sorted { $0.key < $1.key }.map { "\($0.key)|->\($0.value)" }.joined(separator: ",") + "]"
        }
        return try state.bindings.sorted { $0.name < $1.name }.map { binding in
            let value = try normalizeRecord(binding.tla.filter { !$0.isWhitespace })
            return binding.name + "=" + value
        }.joined(separator: ",")
    }

    @Test func callRoutingMatchesIndependentGraph() throws {
        let expected = try composed("CallRouting", [])
        // Independent fixture: one initial row, 52 distinct states and 75 labeled arcs.
        let lines = try graph(callRouting(), count: 52, projecting: Self.callRoutingState)
        #expect(lines.count == 76)
        #expect(lines == expected)
    }

    @Test func callRoutingWrongRecipient() throws {
        let mutant = try callRouting { source in
            let original = "if reply == 1 {"
            let changed = "if reply == 2 {"
            let deliver = try #require(source.range(of: "func deliver("))
            let site = try #require(source.range(of: original, range: deliver.upperBound..<source.endIndex))
            try #require(source.components(separatedBy: original).count == 2)
            var mutation = source
            mutation.replaceSubrange(site, with: changed)
            return mutation
        }
        let expected = try composed("CallRouting", [])
        let originalDeliveries = Set(expected.filter { line in
            let source = line.components(separatedBy: " -deliver-> ").first
            return line.contains(" -deliver-> ") && source?.contains("reply=1,") == true
        })
        try #require(!originalDeliveries.isEmpty)

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let result = try runTLC(mutant, in: directory)
        if result.status != 0 {
            // A compiler error or a tool failure is not evidence that the mutant
            // was rejected by the modeled behavior.
            let invariants = mutant.claims.filter { $0.role == .invariant }
            #expect(invariants.contains { claim in
                result.stdout.contains("Invariant \(claim.name.tla ?? claim.name.swift) is violated")
            }, "\(result.stdout)")
            return
        }

        // If selecting the wrong slot is refused, there is no corresponding
        // delivery arc. Compare the completed mutant graph with the independent
        // original graph instead of treating a missing transition as a crash.
        try #require(result.stdout.contains("distinct states found"), "\(result.stdout)")
        var observed: Set<String> = []
        var states: Set<String> = []
        for line in try Data(contentsOf: result.events).split(separator: 10) {
            let event = try JSONDecoder().decode(Event.self, from: Data(line))
            switch event.type {
            case "initial":
                let state = try #require(event.state)
                let initial = try Self.callRoutingState(state)
                states.insert(initial)
                observed.insert(initial)
            case "transition":
                let source = try #require(event.source)
                let target = try #require(event.target)
                let from = try Self.callRoutingState(source)
                let to = try Self.callRoutingState(target)
                let action = try #require(event.action).name
                states.formUnion([from, to])
                observed.insert("\(from) -\(action)-> \(to)")
            default: break
            }
        }
        #expect(observed != expected)
        let missing = originalDeliveries.subtracting(observed).filter { line in
            guard let source = line.components(separatedBy: " -deliver-> ").first else { return false }
            return states.contains(source)
        }
        #expect(!missing.isEmpty, "A reached source must lose its expected first-slot delivery.")
    }
}
