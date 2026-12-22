import Foundation
@testable import SwiftTLA
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

/// The Swift checker's graph of a composed model is the graph TLC finds for its export: every
/// state and every labeled edge, using the export's declared names. TLC's graph is
/// held to the same files in Tests/GateTests (`CheckedOutputTLCTests`), so the two agree.
struct ComposedGraphComparisonTests {
    @Test("The Swift checker's linked doorbell is TLC's, state for state and edge for edge")
    func linked() throws {
        try compare(LinkedDoorbell.Machine.self, "LinkedDoorbell", in: "LinkedMemberFixtures.swift")
        try compare(RoomyLinkedDoorbell.Machine.self, "RoomyLinkedDoorbell", in: "LinkedMemberFixtures.swift")
    }

    @Test("Each linked copy owns the messages for its id")
    func linkedCopies() throws {
        try compare(LinkedHub.Machine.self, "LinkedHub", in: "LinkedHubFixtures.swift", copies: ["lights": 2])
    }

    @Test("Each worker advances at its own position in the exported graph")
    func processCopies() throws {
        try compare(OwnedShift.Machine.self, "OwnedShift", in: "ProcessCopiesFixtures.swift", copies: ["workers": 2])
        try compare(LinkedShift.Machine.self, "LinkedShift", in: "ProcessCopiesFixtures.swift", copies: ["workers": 2])
    }

    @Test("The Swift checker's hub of two lights, held in copies, is TLC's")
    func copies() throws {
        try compare(ExportHub.Machine.self, "ExportHub", in: "OwnedMemberExportFixtures.swift", copies: ["lights": 2])
    }

    @Test("The Swift checker's owned doorbell and tally watcher are TLC's")
    func owned() throws {
        try compare(ExportDoorbell.Machine.self, "ExportDoorbell", in: "OwnedMemberExportFixtures.swift")
        try compare(TallyWatcher.Machine.self, "TallyWatcher", in: "OwnedMemberExportFixtures.swift")
    }

    @Test("A request whose argument an earlier `if` writes has the states TLC finds for the export")
    func scopedRequest() throws {
        typealias M = ScopedRequestOwner.Machine
        let report = try CheckRequest<M>("ScopedRequestOwner", checking: Set(M.Property.allCases), deadlock: nil,
            starts: { _ in .init(states: try M.initialMachines(), failures: []) }).checkReport(maximumStates: 1_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("\(report)")
            return
        }
        // TLC's graph of the export, in Tests/Fixtures/ComposedGraphs/ScopedRequestOwner.graph, has five states and
        // four edges, besides the stutter TLC writes at the finished state.
        #expect(graph.states.count == 5)
        #expect(graph.transitions.values.reduce(0) { $0 + $1.count } == 4)
    }

    @Test("Notes sent by nested handlers and then by the step reach the inbox in the order TLC finds")
    func handlerRequestOrder() throws {
        typealias M = OrderChainPanel.Machine
        let report = try CheckRequest<M>("OrderChainPanel", checking: Set(M.Property.allCases), deadlock: nil,
            starts: { _ in .init(states: try M.initialMachines(), failures: []) }).checkReport(maximumStates: 1_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("\(report)")
            return
        }
        // TLC finds 11 states and 13 edges for the export, and `inOrder` holds there too.
        #expect(graph.states.count == 11)
        #expect(graph.transitions.values.reduce(0) { $0 + $1.count } == 13)
    }

    @Test("Fair copies satisfy their liveness claim natively, as TLC finds for the export")
    func fairCopies() throws {
        typealias M = FairShift.Machine
        let report = try CheckRequest<M>("FairShift", checking: Set(M.Property.allCases), deadlock: nil,
            starts: { _ in .init(states: try M.initialMachines(copies: ["workers": 2]), failures: []) }).checkReport(maximumStates: 1_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("\(report)")
            return
        }
        // TLC finds 6 distinct states for the export with two workers.
        #expect(graph.states.count == 6)
    }

    @Test("The production claim review agrees with the exported protocol on every incoming edge")
    func claimReview() throws {
        let directory = packageRoot().appendingPathComponent("Sources/EngineModels")
        let sources = try ["AdmissionRules", "ClaimInspection", "ClaimResolution", "ClaimReview"].map { name in
            let file = directory.appendingPathComponent(name + ".swift")
            return (file: file.path, source: try String(contentsOf: file, encoding: .utf8))
        }
        try compare(ClaimReview.Machine.self, "ClaimReview", result: Gate.check(sources: sources), copies: [:])
    }

    @Test("The production call router agrees with the independent graph for both slots and every retired delivery")
    func callRouting() throws {
        let directory = packageRoot().appendingPathComponent("Sources/EngineModels")
        let sources = try ["AdmissionRules", "CallSlot", "CallRouting"].map { name in
            let file = directory.appendingPathComponent(name + ".swift")
            return (file: file.path, source: try String(contentsOf: file, encoding: .utf8))
        }
        try compare(CallRouting.Machine.self, "CallRouting", result: Gate.check(sources: sources), copies: [:])
    }

    func compare<Spec: SystemSpecification>(
        _ machine: SystemMachine<Spec>.Type, _ name: String, in fixture: String, copies: [String: Int] = [:]
    ) throws
    where SystemMachine<Spec>.Property: CaseIterable, Spec.Configuration == EmptyModelConfiguration {
        let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let source = here.appendingPathComponent(fixture)
        let result = Gate.check(source: try String(contentsOf: source, encoding: .utf8), file: source.path, copies: copies)
        try compare(machine, name, result: result, copies: copies)
    }

    func compare<Spec: SystemSpecification>(
        _ machine: SystemMachine<Spec>.Type, _ name: String, result: Gate.Result, copies: [String: Int]
    ) throws
    where SystemMachine<Spec>.Property: CaseIterable, Spec.Configuration == EmptyModelConfiguration {
        typealias M = SystemMachine<Spec>
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first { $0.name.swift == name })
        let names = try model.exported().identifiers
        let report = try CheckRequest<M>(name, checking: Set(M.Property.allCases), deadlock: nil,
            starts: { _ in .init(states: try M.initialMachines(copies: copies), failures: []) }).checkReport(maximumStates: 1_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("\(report)")
            return
        }
        let rendering = Rendering(model: model, names: names)
        var lines: Set<String> = []
        for (source, edges) in graph.transitions {
            let from = try rendering.state(graph.formalProjection(of: source))
            if graph.initialStates.contains(source) { lines.insert(from) }
            let current = M(members: source.members, queues: source.queues, configuration: source.configuration)
            for edge in edges {
                let label = try rendering.action(current.formalCall(for: edge.action).name)
                lines.insert("\(from) -\(label)-> \(try rendering.state(graph.formalProjection(of: edge.target)))")
            }
        }
        let expected = packageRoot().appendingPathComponent("Tests")
            .appendingPathComponent("Fixtures/ComposedGraphs/\(name).graph")
        let held = try String(contentsOf: expected, encoding: .utf8).split(separator: "\n").map(String.init)
        #expect(lines == Set(held), "Swift's graph:\n\(lines.sorted().joined(separator: "\n"))")
    }
}

/// The Swift checker's states and steps, written as the export writes them.
struct Rendering {
    let model: SwiftTLACheckedModel.Model
    let names: ExportedNames

    struct Unmapped: Error, CustomStringConvertible { let description: String }

    func state(_ projection: TLAStateProjection) throws -> String {
        var values: [String: TLAValue] = [:]
        for entry in projection.entries { values[entry.token.description] = entry.value }
        var used: Set<String> = []
        func take(_ token: String) throws -> TLAValue {
            guard let value = values[token] else { throw Unmapped(description: "no `\(token)` in \(projection)") }
            used.insert(token)
            return value
        }
        var parts: [String] = []
        for (variable, swift) in names.variables.sorted(by: { $0.key.text < $1.key.text }) {
            guard let field = model.fields.first(where: { $0.name.swift == swift }) else { throw Unmapped(description: swift) }
            let role = swift.hasPrefix("$") ? String(swift.dropFirst().prefix { $0 != "." }) : swift
            let text: String
            if swift.hasSuffix(".inbox") || swift.hasSuffix(".outbox") {
                let sent = swift.hasSuffix(".inbox")
                let token = sent ? "_queue_self__send_" + role : "_queue_" + role + "_outputs"
                func queue(_ value: TLAValue) throws -> String {
                    guard case .tuple(let messages) = value else { throw Unmapped(description: swift) }
                    return "<<" + (try messages.map { try sent ? inbox($0, role) : render($0) }).joined(separator: ",") + ">>"
                }
                let value = try take(token)
                if case .function(let lists) = value {
                    let entries = try lists.map { render($0.key) + ":>" + (try queue($0.value)) }.sorted()
                    text = entries.isEmpty ? "<<>>" : "(" + entries.joined(separator: "@@") + ")"
                } else { text = try queue(value) }
            } else if case .dictionary(.identifier, .record(let record)) = field.type {
                // Copies: one function per property of the member, from each id held to that copy's value.
                var copies: [String: [String]] = [:]
                for (index, part) in record.fields.enumerated() {
                    let isPosition = model.processes.contains { model.fields[$0.position.index].name.swift == swift && $0.path == [index] }
                    let field = isPosition ? CompilerControlSymbol.programCounter.rawValue : part.name
                    guard case .function(let values) = try take(SystemFormalNames.variableName(role: role, field: field)) else {
                        throw Unmapped(description: "copies of `\(swift).\(part.name)` are not a function")
                    }
                    for (id, value) in values {
                        copies[render(id), default: []].append("\(part.name)|->" + render(value))
                    }
                }
                text = copies.isEmpty ? "<<>>"
                    : "(" + copies.keys.sorted().map { "\($0):>[" + copies[$0]!.sorted().joined(separator: ",") + "]" }.joined(separator: "@@") + ")"
            } else if case .record(let record) = field.type {
                text = "[" + (try record.fields.map { part in
                    "\(part.name)|->" + render(try take(SystemFormalNames.variableName(role: role, field: part.name)))
                }).sorted().joined(separator: ",") + "]"
            } else {
                text = render(try take(SystemFormalNames.variableName(role: "self", field: swift)))
            }
            parts.append("\(variable.text)=\(text)")
        }
        // Whatever else the Swift checker holds must be what the export leaves out: outputs, and
        // none are waiting between steps.
        for (token, value) in values where !used.contains(token) {
            // Copies keep one list per id.
            var empty = value == .tuple([])
            if case .function(let lists) = value { empty = lists.values.allSatisfy { $0 == .tuple([]) } }
            guard token.hasSuffix("RequestedEffects"), empty else {
                throw Unmapped(description: "the Swift state holds `\(token) = \(value)`, which the export does not")
            }
        }
        return parts.joined(separator: ",")
    }

    /// `[_send_chime |-> [action |-> "hear"]]`, as the export writes a message: `[hear |-> <<>>]`.
    func inbox(_ message: TLAValue, _ role: String) throws -> String {
        guard case .record(let outer) = message, outer.fields.count == 1, outer.fields[0].name == "_send_" + role,
            case .record(let inner) = outer.fields[0].value, inner.fields.count == 1, inner.fields[0].name == "action",
            case .string(let action) = inner.fields[0].value
        else { throw Unmapped(description: "a message with values is not compared yet: \(message)") }
        return "[\(action)|-><<>>]"
    }

    func action(_ label: String) throws -> String {
        for (tla, swift) in names.actions {
            let checker: String
            if swift.hasSuffix(".receive"), swift.hasPrefix("$") {
                checker = SystemFormalNames.deliveryStepName(from: "self", effect: "_send_" + swift.dropFirst().prefix { $0 != "." })
            } else if swift.hasSuffix(".outputs"), swift.hasPrefix("$") {
                checker = SystemFormalNames.deliveryStepName(from: String(swift.dropFirst().prefix { $0 != "." }), effect: "outputs")
            } else {
                checker = swift.replacingOccurrences(of: ".", with: "_")
            }
            if checker == label { return tla.text }
        }
        throw Unmapped(description: "no TLA+ action for the Swift step `\(label)`")
    }

    func render(_ value: TLAValue) -> String {
        switch value {
        case .int(let number): "\(number)"
        case .bool(let truth): truth ? "TRUE" : "FALSE"
        case .string(let text): "\"\(text)\""
        case .constant(let name): name
        case .tuple(let items): "<<" + items.map(render).joined(separator: ",") + ">>"
        case .record(let record): "[" + record.fields.map { "\($0.name)|->" + render($0.value) }.joined(separator: ",") + "]"
        default: "\(value)".filter { !$0.isWhitespace }
        }
    }
}
