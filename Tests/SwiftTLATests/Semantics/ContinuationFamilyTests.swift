import Foundation
import SwiftTLA
import SwiftTLACompiler
import Testing
import UpstreamParity

struct ContinuationFamilyTests {
    @Test("Live generated continuations match every authored start, labelled edge, and public send")
    func liveGeneratedContinuations() throws {
        let cases = ContinuationFamilyFixtures.cases
        let rows = try ContinuationFamilyProbe.nativeRows(cases)
        #expect(Set(rows.compactMap { $0.split(separator: "|").first.map(String.init) }) == Set(cases.map(\.id)))
        for input in cases {
            let actual = rows.filter { $0.hasPrefix("\(input.id)|") }
            #expect(actual == ContinuationFamilyProbe.expectedRows(input), "\(input.id) seed \(ContinuationFamilyFixtures.seed)")
        }
        for pendingTurns in 0...2 {
            let pair = cases.filter { $0.pendingTurns == pendingTurns }
            try #require(pair.count == 2)
            func normalized(_ input: ContinuationFamilyFixtures.Case) -> [String] {
                rows.filter { $0.hasPrefix("\(input.id)|") }.map { String($0.dropFirst(input.id.count + 1)) }
            }
            #expect(normalized(pair[0]) == normalized(pair[1]))
        }
    }

    @Test("Configured TLC checks the exact labelled step relation of each continuation variant",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredContinuations() throws {
        for input in ContinuationFamilyFixtures.cases {
            let model = try CompiledModel(source: input.source, declarationNamed: input.modelName)
            let result = try ContinuationFamilyProbe.configured(input, rendered: model.render())
            try #require(result.outcome == .completed, "\(input.id): \(result.output)")
        }
        let seed = String(ContinuationFamilyFixtures.seed, radix: 16)
        print("Semantic probe · continuation-family · seed=0x\(seed) · TLC=all six exact labelled step relations")
    }
}

enum ContinuationFamilyProbe {
    typealias Case = ContinuationFamilyFixtures.Case
    typealias Expected = ContinuationFamilyExpectations
    private enum ProbeError: Error { case missingCompilationProvenance }

    static func nativeRows(_ inputs: [Case], overridingSources: [String: String] = [:]) throws -> [String] {
        let runs = inputs.map { input in
            """
            try run(\(String(reflecting: input.id)), starts: \(input.modelName).Machine.initialMachines(),
                live: \(input.modelName).Machine.makeMachine(),
                publicValues: { ($0.state.count, $0.state.receipt, $0.state.finished) }, actions: [
                    ("collect", .collect), ("accept", .accept), ("finish", .finish), ("Terminating", .Terminating)
                ])
            """
        }.joined(separator: "\n")
        let models = inputs.map { ("\($0.modelName).swift", overridingSources[$0.id] ?? $0.source) }
        let client = nativeClient.replacingOccurrences(of: "// RUN_CASES", with: runs)
        let result = try runExternalGeneratedConsumer(files: models + [("ReadContinuations.swift", client)])
        try #require(result.status == 0, "\(result.output)")
        return result.output.split(whereSeparator: \.isNewline).map(String.init).sorted()
    }

    static func expectedRows(_ input: Case) -> [String] {
        let outcome = Expected.expected(input)
        let states = outcome.states.map { "\($0.position),\($0.count),\($0.receipt),\($0.finished),\($0.saved)" }
        var rows = states.map { "\(input.id)|state|\($0)" }
        rows.append("\(input.id)|start|\(states[0])")
        for (index, edge) in outcome.edges.enumerated() {
            let step = "\(states[edge.source])|\(edge.action)|\(states[edge.target])"
            rows.append("\(input.id)|edge|\(step)")
            rows.append("\(input.id)|public|\(index + 1)|\(step)")
        }
        return rows.sorted()
    }

    static func configured(
        _ input: Case, rendered: RenderedSpecification, rootText: String? = nil, id: String? = nil
    ) throws -> (outcome: TLCExecutionOutcome, output: String) {
        let bundle = try rendered.tlaBundle(checking: [], checkDeadlock: false)
        guard case let .compiled(_, _, imports) = bundle.provenance else {
            throw ProbeError.missingCompilationProvenance
        }
        let outcome = Expected.expected(input)
        func integer(_ value: Int) -> String {
            bundle.usesConfiguredInt64 ? ConfiguredInt64.literal(value) : String(value)
        }
        func state(_ snapshot: Expected.Snapshot, prime: String = "") -> String {
            let fields: [(String, String)] = [
                ("pc", String(reflecting: snapshot.position)), ("count", integer(snapshot.count)),
                ("receipt", integer(snapshot.receipt)), ("finished", snapshot.finished ? "TRUE" : "FALSE"),
                ("saved", integer(snapshot.saved))
            ]
            return "(" + fields.map { "\($0.0)\(prime) = \($0.1)" }.joined(separator: " /\\ ") + ")"
        }
        let sources = outcome.states.map { state($0) }
        let targets = outcome.states.map { state($0, prime: "'") }
        let actions = try Set(outcome.edges.map(\.action)).sorted().map { label in
            let action = try #require(rendered.actions.first { $0.sourceName == label && $0.arguments.isEmpty })
            return (label, action.emittedInvocationName)
        }
        let allowed = outcome.edges.map { "(\(sources[$0.source]) /\\ \(targets[$0.target]))" }
        var obligations = ["(Init <=> \(sources[0]))", "(" + sources.joined(separator: " \\/ ") + ")",
                           "~ENABLED (Next /\\ ~AllowedContinuation)"]
        for (label, invocation) in actions {
            let edges = outcome.edges.filter { $0.action == label }
            let allowedByLabel = edges.map { "(\(sources[$0.source]) /\\ \(targets[$0.target]))" }.joined(separator: " \\/ ")
            obligations.append("~ENABLED (\(invocation) /\\ ~(\(allowedByLabel)))")
            obligations += edges.map { "(\(sources[$0.source]) => ENABLED (Next /\\ \(invocation) /\\ \(targets[$0.target])))" }
        }
        let probe = "ContinuationFamilyProbe"
        let predicate = obligations.map { "    /\\ " + $0 }.joined(separator: "\n")
        let assignments = allowed.map { "    \\/ " + $0 }.joined(separator: "\n")
        let source = """
            ---- MODULE \(probe) ----
            EXTENDS \(bundle.root.name), TLC
            AllowedContinuation ==
            \(assignments)
            AuthoredContinuation ==
            \(predicate)
            ExpectedPopulation == TLCGet("stats").distinct = \(outcome.states.count)
            ====
            """
        let cfg = """
            INIT Init
            NEXT Next
            CHECK_DEADLOCK FALSE
            INVARIANT AuthoredContinuation
            POSTCONDITION ExpectedPopulation
            """
        let modules = bundle.files.map { ($0.name, $0.name == bundle.root.name ? rootText ?? $0.tla : $0.tla) }
        return try pinnedTLCRun(modules: modules + [(probe, source)], root: probe, cfg: cfg, id: id ?? input.id,
            dependencies: imports + [.init(importingModule: probe, importedModule: bundle.root.name, structuralPath: [])])
    }

    private static let nativeClient = #"""
        import SwiftTLA

        @main struct ReadContinuations {
            enum Unexpected: Error {
                case missingProjection, publicProjectionMismatch, unknownAction, refusedMutation, invalidPublicStep, boundedPublicPath
            }

            static func main() throws {
                // RUN_CASES
            }

            static func run<Machine: PublicDispatchMachine>(
                _ id: String, starts: [Machine], live: Machine, publicValues: (Machine) -> (Int, Int, Bool),
                actions: [(String, Machine.Action)]
            ) throws {
                func row(_ snapshot: Machine.Snapshot, agreeingWith values: (Int, Int, Bool)? = nil) throws -> String {
                    let projection = try live.formalProjection(of: snapshot)
                    func value(_ name: String) throws -> TLAValue? {
                        guard let token = TLAStateProjection.Token(validating: name) else { throw Unexpected.missingProjection }
                        return projection.value(for: token)
                    }
                    guard case .string(let position)? = try value("pc"), case .int(let count)? = try value("count"),
                          case .int(let receipt)? = try value("receipt"), case .bool(let finished)? = try value("finished"),
                          case .int(let saved)? = try value("saved") else { throw Unexpected.missingProjection }
                    if let values, (count, receipt, finished) != values { throw Unexpected.publicProjectionMismatch }
                    return "\#(position),\#(count),\#(receipt),\#(finished),\#(saved)"
                }

                let graph = try ReachabilityGraph(initialMachines: starts, maximumStates: 16,
                    checking: .init(properties: [], checkDeadlock: false, stateComparison: .exact))
                for start in graph.initialStates { print("\#(id)|start|\#(try row(start))") }
                let names = Dictionary(uniqueKeysWithValues: actions.map { ($0.1, $0.0) })
                for (source, edges) in graph.transitions {
                    let before = try row(source)
                    print("\#(id)|state|\#(before)")
                    for edge in edges {
                        guard let name = names[edge.action] else { throw Unexpected.unknownAction }
                        print("\#(id)|edge|\#(before)|\#(name)|\#(try row(edge.target))")
                    }
                }

                var current = live
                for step in 1...16 {
                    var accepted: [(String, Machine)] = []
                    for (label, action) in actions {
                        var candidate = current
                        do {
                            try candidate.send(action)
                            accepted.append((label, candidate))
                        } catch GeneratedMachineError.noMatchingSuccessor {
                            guard candidate.snapshot == current.snapshot else { throw Unexpected.refusedMutation }
                        }
                    }
                    guard accepted.count == 1, let (label, next) = accepted.first else { throw Unexpected.invalidPublicStep }
                    let before = try row(current.snapshot, agreeingWith: publicValues(current))
                    let after = try row(next.snapshot, agreeingWith: publicValues(next))
                    print("\#(id)|public|\#(step)|\#(before)|\#(label)|\#(after)")
                    if next.snapshot == current.snapshot { return }
                    current = next
                }
                throw Unexpected.boundedPublicPath
            }
        }
        """#
}
