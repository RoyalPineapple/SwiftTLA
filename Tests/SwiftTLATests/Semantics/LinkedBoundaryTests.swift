import Foundation
@_spi(Checking) @testable import SwiftTLA
import SwiftTLACheckedModel
import struct SwiftTLACheckedModel.Model
import SwiftTLAExport
import SwiftTLAGateCore
import UpstreamParity
import Testing
import TLAPlusSyntax

struct LinkedBoundaryTests {
    typealias Machine = BoundaryRequester.Machine

    @Test("The receiver returns both batches for each destination before routing")
    func alternatives() throws {
        let child = try BoundaryResponder.Machine.makeMachine()
        let outcomes = try child.inputBindings(for: .ask)
        #expect(outcomes.count == 4)
        for bit in 0...1 {
            let matching = outcomes.filter { $0.member.state.unused == bit }
            let batches = try matching.map { try $0.requests.map { try $0.value(as: BoundaryResponder.Output.self) } }
            #expect(Set(batches) == [[.answer(number: 1)], [.answer(number: 2)]])
        }
    }

    struct Edge: Hashable {
        let source: SystemSnapshot
        let action: Machine.Action
        let target: SystemSnapshot
    }

    @Test("Every projected start, labelled edge and goal is present in both directions")
    func correspondence() throws {
        let initial = try Machine.initialMachines()
        let request = CheckRequest<Machine>("BoundaryRequester", checking: Set(Machine.Property.allCases), deadlock: nil)
        let plan = try request.linkedSearch(initial: initial, maximumStates: 1_000_000)
        #expect(plan.roles.first?.states == 2)
        #expect(plan.roles.first?.classes == 1)
        #expect(plan.roles.first?.edges == 8)
        let concrete = try request.checkReport(maximumStates: 1_000)
        let reduced = try request.checkReport(initial: initial, maximumStates: 1_000_000, plan: plan)
        guard case .exhausted(let full) = concrete.outcome, case .exhausted(let small) = reduced.outcome else {
            Issue.record("Both searches must finish")
            return
        }
        #expect(full.states.count == 10)
        #expect(small.states.count == 6)
        func project(_ graph: ReachabilityGraph<Machine>) throws -> Set<Edge> {
            var result: Set<Edge> = []
            for (source, edges) in graph.transitions {
                for edge in edges {
                    result.insert(Edge(source: try plan.key(source), action: edge.action, target: try plan.key(edge.target)))
                }
            }
            return result
        }
        #expect(try Set(full.initialStates.map(plan.key)) == Set(small.initialStates.map(plan.key)))
        #expect(try project(full) == project(small))
        #expect(try project(small).count == 5)
        #expect(concrete.propertyResults[.received]?.observed == .satisfied)
        #expect(reduced.propertyResults[.received]?.observed == .satisfied)
    }

    @Test("The comparison writer stores a class and keeps the concrete scheduler and refusal probes")
    func export() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("LinkedBoundaryFixtures.swift")
        let result = Gate.check(source: try String(contentsOf: url, encoding: .utf8), file: url.path)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first { $0.name.swift == "BoundaryRequester" })
        let concrete = try model.exported()
        let export = try result.comparisonExport(for: Machine.self)
        #expect(export.concreteReason == nil)
        let reduced = export.module
        #expect(reduced.tla != concrete.tla)
        #expect(reduced.tla.contains("Linked state outside validated relation"))
        #expect(reduced.tla.contains("NoQueueOverfill"))
        #expect(reduced.tla.contains("NoUnacceptedMessage"))
        #expect(reduced.tla.contains("WF_vars(peer_receive)"))
        #expect(reduced.configuration == concrete.configuration)
    }
}

extension LinkedBoundaryTests {
    private func refusalBody(_ tree: TLAModule) throws -> String {
        let operators = tree.syntax.units.compactMap { $0.as(OperatorDeclSyntax.self) }
        let refusal = try #require(operators.first { $0.definedName == "NoUnacceptedMessage" })
        return refusal.body.trimmedDescription.filter { !$0.isWhitespace }
    }

    /// ThreeLevels as the gate reads it, after `edit` changes its file, and its relay's eleven rows in four classes.
    private func threeLevels(_ edit: (String) -> String = { $0 }) throws -> (model: Model, rows: [LinkedEncoding.Row]) {
        let directory = packageRoot().appendingPathComponent("Tests/CheckFixtures")
        let sources = try ["LinkedReductionFixtures.swift", "LinkedOwnershipFixtures.swift"].map { name in
            let file = directory.appendingPathComponent(name)
            let source = try String(contentsOf: file, encoding: .utf8)
            return (file: file.path, source: name == "LinkedOwnershipFixtures.swift" ? edit(source) : source)
        }
        let result = Gate.check(sources: sources)
        // The file also holds RetryAndCount, whose separate dependencies are
        // unnecessary to ThreeLevels. Require all three actual declarations
        // of this composition, irrespective of diagnostics in unrelated models.
        for name in ["FiniteChime", "CountRelay", "ThreeLevels"] {
            try #require(result.models.contains { $0.name.swift == name }, "\(result.diagnostics)")
        }
        let model = try #require(result.models.first { $0.name.swift == "ThreeLevels" })
        let relay = try #require(model.fields.first { $0.name.swift == "$relay" })
        guard case .record(let schema) = relay.type,
              let chime = schema.fields.first(where: { $0.name == "chime" }),
              case .record(let childSchema) = chime.type else {
            Issue.record("The existing ThreeLevels fixture must contain its actual relay and chime state")
            throw CancellationError()
        }
        try #require(Set(schema.fields.map(\.name)) == ["chime", "chime_inbox", "chime_outbox", "sent", "debug"])
        try #require(Set(childSchema.fields.map(\.name)) == ["count", "debug"])
        typealias Scalar = LinkedEncoding.Scalar

        // Once started, the relay accepts one request and sends one ring. Its
        // four distinct phases are idle, awaiting the chime, awaiting the reply
        // handler, and replied. The two independent unused bits vary only once
        // their respective actions have run. Every private queue is kept in
        // the concrete records; the 11 rows map to four classes.
        var rows: [LinkedEncoding.Row] = []
        for phase in 0..<4 {
            for relayBit in phase == 0 ? [0] : [0, 1] {
                for chimeBit in phase < 2 ? [0] : [0, 1] {
                    let child: [String: Scalar] = [
                        "count": .int(phase < 2 ? 0 : 1),
                        "debug": .int(chimeBit)
                    ]
                    let childValues = try childSchema.fields.map { field in
                        try #require(child[field.name])
                    }
                    let fields: [String: Scalar] = [
                        "chime": .record(childValues),
                        "chime_inbox": .sequence(phase == 1 ? [.message("ring", [])] : []),
                        "chime_outbox": .sequence(phase == 2 ? [.message("counted", [.int(1)])] : []),
                        "sent": .bool(phase != 0),
                        "debug": .int(relayBit)
                    ]
                    let values = try schema.fields.map { field in
                        try #require(fields[field.name])
                    }
                    rows.append(.init(values: values, block: phase))
                }
            }
        }
        try #require(rows.count == 11)
        return (model, rows)
    }

    @Test("A model whose integers are words refuses the class encoding, which writes TLC integers")
    func wordsRefuseClassEncoding() throws {
        let (model, rows) = try threeLevels {
            $0.replacingOccurrences(of: "    private(set) var answer = 0\n", with: "    private(set) var answer = 0\n    private(set) var total = 3_000_000_000\n")
        }
        try #require(model.fields.contains { $0.name.swift == "total" })
        let encoding = try #require(LinkedEncoding(model: model, rows: ["relay": rows]))
        #expect(throws: ExportDefect.self) { try model.exported(linked: encoding) }
    }

    private func reducedRelay() throws -> (model: Model, projected: TLAModule, reduced: ExportedModule) {
        let (model, rows) = try threeLevels()
        let table = LinkedEncoding(model: model, rows: ["relay": rows])
        let encoding = try #require(table, "Every independently listed relay state has the checked record shape")
        let (projectedTree, reduced) = try model.structuredExport(linked: encoding)
        return (model, projectedTree, reduced)
    }

    @Test("The reduced relay's nested refusal checks decode the member before reading its queues")
    func nestedRefusalExport() throws {
        let (model, projectedTree, reduced) = try reducedRelay()
        let (originalTree, concrete) = try model.structuredExport()
        // The carried chime handler is called receive. It is a different step
        // from the outer relay's inbox, even though both prefer relay_receive.
        for module in [concrete, reduced] {
            let names = module.identifiers.actions
            let handler = try #require(names.first { $0.value == "relay.$chime.outputs" }?.key)
            let input = try #require(names.first { $0.value == "$relay.receive" }?.key)
            #expect(handler.text == "relay_receive")
            #expect(input != handler)
        }
        try #require(reduced.tla != concrete.tla)
        #expect(reduced.configuration.contains("INVARIANT NoUnacceptedMessage\n"))

        let original = try refusalBody(originalTree)
        #expect(original.contains("relay.chime_inbox"))
        #expect(original.contains("relay.chime_outbox"))
        let projected = try refusalBody(projectedTree)
        #expect(!projected.contains("relay.chime_inbox"))
        #expect(!projected.contains("relay.chime_outbox"))
        #expect(projected.contains("IFrelay=0THEN"))
        #expect(projected.contains(").chime_inbox"))
        #expect(projected.contains(").chime_outbox"))
    }

    @Test("Pinned TLC checks the reduced relay's refusal invariant in all six states", .enabled(if: pinnedTLCIsInstalled))
    func nestedRefusalExportTLC() throws {
        let reduced = try reducedRelay().reduced
        try #require(reduced.configuration.contains("INVARIANT NoUnacceptedMessage\n"))
        // Check the reduced module itself, including its enabledness-based
        // refusal invariant. The independently enumerated outer schedule is:
        // initial, begin queued, ring queued, count queued, relay reply queued,
        // and reply delivered.
        let check = try pinnedTLCRun(modules: [(name: "ThreeLevels", tla: reduced.tla)],
                                     root: "ThreeLevels", cfg: reduced.configuration,
                                     id: "reduced-nested-relay-refusal")
        #expect(check.outcome == .completed, "\(check.output)")
        #expect(check.output.contains(" 6 distinct states found"), "\(check.output)")
    }
}
