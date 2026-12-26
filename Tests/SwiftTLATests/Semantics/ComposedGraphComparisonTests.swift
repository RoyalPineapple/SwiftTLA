import Foundation
@_spi(Checking) @testable import SwiftTLA
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing
@testable import UpstreamParity

/// The Swift checker's graph of a composed model is the graph TLC finds for its export: every
/// state and every labeled edge, using the export's declared names. TLC's graph is
/// held to the same files in Tests/GateTests (`CheckedOutputTLCTests`), so the two agree.
struct ComposedGraphComparisonTests {
    @Test("The Swift checker's linked doorbell is TLC's, state for state and edge for edge")
    func linked() throws {
        try compare(LinkedDoorbell.Machine.self, "LinkedDoorbell", in: "LinkedMemberFixtures.swift")
        try compare(RoomyLinkedDoorbell.Machine.self, "RoomyLinkedDoorbell", in: "LinkedMemberFixtures.swift")
    }

    @Test("A linked member that holds a link takes a message between its process steps, as TLC finds")
    func nestedLinkInterleaves() throws {
        try compare(ClerkCaller.Machine.self, "ClerkCaller", in: "NestedLinkFixtures.swift")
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

    @Test("The call router agrees with the independent graph for both slots and every retired delivery")
    func callRouting() throws {
        let files = ["Sources/EngineModels/AdmissionRules.swift", "Tests/SwiftTLATests/Engine/CallSlotFixtures.swift",
                     "Tests/SwiftTLATests/Engine/CallRoutingFixtures.swift"]
        let sources = try files.map { path in
            let file = packageRoot().appendingPathComponent(path)
            return (file: file.path, source: try String(contentsOf: file, encoding: .utf8))
        }
        try compare(CallRouting.Machine.self, "CallRouting", result: Gate.check(sources: sources), copies: [:])
    }

    /// TLC can print a member's record in declaration order. Match the checker's field order without
    /// rearranging any sequence inside a field. The held graphs separate each endpoint and label by spaces.
    private func orderMemberFields(_ line: String) throws -> String {
        try line.components(separatedBy: " ").map { part in
            guard part.contains("=[") else { return part }
            return try TLCValueParser.components(part).map { binding in
                guard let equal = binding.firstIndex(of: "=") else { return binding }
                let value = binding[binding.index(after: equal)...]
                guard value.first == "[", value.last == "]" else { return binding }
                let fields = try TLCValueParser.components(String(value.dropFirst().dropLast()))
                return String(binding[...equal]) + "[" + fields.sorted().joined(separator: ",") + "]"
            }.joined(separator: ",")
        }.joined(separator: " ")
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
        // TLC writes a stutter at a state where every process has finished; the checker records no step there.
        let held = try String(contentsOf: expected, encoding: .utf8).split(separator: "\n").map(String.init)
            .filter { !$0.contains(" -Terminating-> ") }
            .map(orderMemberFields)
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
                    return "<<" + (try messages.map { try sent ? inbox($0, role) : outbox($0) }).joined(separator: ",") + ">>"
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
                text = "[" + (try record.fields.enumerated().map { index, part in
                    let isPosition = model.processes.contains { model.fields[$0.position.index].name.swift == swift && $0.path == [index] }
                    return "\(part.name)|->" + (try memberField(role: role, part.name, isPosition: isPosition, take: take))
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

    /// A field of a member's record. A member that holds members of its own keeps its own fields under `Self`
    /// (`clerkSelfRung`), its process position as `Pc` and its process's locals as `Process_answer`; the export writes
    /// `rung`, `position` and `answer`, and a local not yet set as `None`.
    func memberField(role: String, _ name: String, isPosition: Bool,
                     take: (String) throws -> TLAValue) throws -> String {
        let field = isPosition ? CompilerControlSymbol.programCounter.rawValue : name
        for token in [name, field].flatMap({ [SystemFormalNames.variableName(role: role, field: $0),
                SystemFormalNames.variableName(role: role, field: SystemFormalNames.variableName(role: "self", field: $0))] }) {
            if let value = try? take(token) { return render(value) }
        }
        let local = SystemFormalNames.variableName(role: role, field: SystemFormalNames.variableName(role: "self", field: "process_" + name))
        guard case .tuple(let items) = try take(local), items.count <= 1 else { throw Unmapped(description: "the local `\(local)`") }
        return items.first.map(render) ?? "None"
    }

    /// `[_send_chime |-> [action |-> "hear"]]`, as the export writes a message: `[hear |-> <<>>]`. A call a process
    /// awaits carries its caller: `[ask |-> [_caller |-> [caller0 |-> [site |-> 0, retired |-> FALSE]]]]`.
    func inbox(_ message: TLAValue, _ role: String) throws -> String {
        guard case .record(let outer) = message, outer.fields.count == 1, outer.fields[0].name == "_send_" + role,
            case .record(let inner) = outer.fields[0].value,
            case .string(let action)? = inner.fields.first(where: { $0.name == "action" })?.value
        else { throw Unmapped(description: "a message with values is not compared yet: \(message)") }
        let rest = inner.fields.filter { $0.name != "action" }
        if rest.isEmpty { return "[\(action)|-><<>>]" }
        guard rest.count == 1, rest[0].name == "_caller" else { throw Unmapped(description: "a message with values: \(message)") }
        return "[\(action)|->[_caller|->\(try caller(rest[0].value))]]"
    }

    /// An awaited call's caller, as the export writes the one process that awaits: its call site and whether it retired.
    func caller(_ value: TLAValue) throws -> String {
        guard case .record(let record) = value, case .tuple(let path)? = record.fields.first(where: { $0.name == "path" })?.value,
              path.count == 1, let site = record.fields.first(where: { $0.name == "site" })?.value,
              let retired = record.fields.first(where: { $0.name == "retired" })?.value
        else { throw Unmapped(description: "a caller the comparison does not read: \(value)") }
        return "[caller0|->[site|->\(render(site)),retired|->\(render(retired))]]"
    }

    /// An output in a member's outbox. An answer to an awaited call carries its caller, which the export writes as
    /// `caller`, then the result.
    func outbox(_ message: TLAValue) throws -> String {
        guard case .record(let outer) = message, outer.fields.count == 1, outer.fields[0].name.hasPrefix("_return_"),
              case .record(let inner) = outer.fields[0].value,
              let from = inner.fields.first(where: { $0.name == "_caller" })?.value,
              let result = inner.fields.first(where: { $0.name == "result" })?.value, inner.fields.count == 2
        else { return render(message) }
        return "[\(outer.fields[0].name)|->[_caller|->\(try caller(from)),result|->\(render(result))]]"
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
            // A step of a member that holds members of its own is its own part's: `clerk_self_finish`.
            let nested = swift.split(separator: ".").count == 2
                ? SystemFormalNames.stepName(role: String(swift.prefix { $0 != "." }),
                                             label: SystemFormalNames.stepName(role: "self", label: String(swift.drop { $0 != "." }.dropFirst())))
                : nil
            if checker == label || nested == label { return tla.text }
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
