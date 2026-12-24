@testable import SwiftTLA
import Testing

/// `#check`'s search over a model holding owned members, with its steps taken by the link composer on the author's
/// struct (`_ComposedMachine`), must report what the search over the system machine reports: the same states and
/// edges, the same verdict for every claim, and, for a broken twin, the same counterexample trace.
@Suite("The checker over the composer reports what the checker over the system machine reports")
struct ComposedMachineTests {
    static let shapes: [ComposedCheck] = [
        .init(T_O1_NNN._SwiftTLASystem.self, "T_O1_NNN"), .init(T_O1_NON._SwiftTLASystem.self, "T_O1_NON"),
        .init(T_O1_PNN._SwiftTLASystem.self, "T_O1_PNN"), .init(WO_O1_NNN._SwiftTLASystem.self, "WO_O1_NNN"),
        .init(WO_O1_NON._SwiftTLASystem.self, "WO_O1_NON"), .init(WO_O1_PNN._SwiftTLASystem.self, "WO_O1_PNN"),
        .init(T_O1_NNN_Broken._SwiftTLASystem.self, "T_O1_NNN_Broken"),
        .init(T_O1_NON_Broken._SwiftTLASystem.self, "T_O1_NON_Broken"),
        .init(T_O1_PNN_Broken._SwiftTLASystem.self, "T_O1_PNN_Broken"),
        .init(WO_O1_NNN_Broken._SwiftTLASystem.self, "WO_O1_NNN_Broken"),
        .init(WO_O1_NON_Broken._SwiftTLASystem.self, "WO_O1_NON_Broken"),
        .init(WO_O1_PNN_Broken._SwiftTLASystem.self, "WO_O1_PNN_Broken"),
    ]

    @Test("Both checkers report alike", arguments: shapes)
    func reportsAlike(_ shape: ComposedCheck) throws {
        let (system, composed) = try shape.reports()
        #expect(composed == system, "\(shape.name): system \(system), composer \(composed)")
    }
}

/// What a check reports, as the two checkers are compared: the outcome, the states and edges found, each claim's
/// verdict, and a counterexample's trace.
struct ReportSummary: Equatable, CustomStringConvertible {
    var outcome: String
    var states: Set<SystemSnapshot>
    var edges: Set<[SystemSnapshot]>
    var verdicts: [String: String]
    var trace: [String]

    var description: String {
        "\(outcome), \(states.count) states, \(edges.count) edges, \(verdicts.sorted { $0.key < $1.key }), trace \(trace)"
    }

    init<M: StateMachine>(_ report: CheckReport<M>) where M.Snapshot == SystemSnapshot {
        verdicts = Dictionary(uniqueKeysWithValues: report.propertyResults.map { ("\($0.key)", "\($0.value)") })
        states = []
        edges = []
        trace = []
        switch report.outcome {
        case .exhausted(let graph):
            outcome = "exhausted"
            states.formUnion(graph.initialStates)
            for (source, targets) in graph.transitions {
                states.insert(source)
                for edge in targets {
                    states.insert(edge.target)
                    edges.insert([source, edge.target])
                }
            }
        case .counterexample(let counterexample):
            outcome = "counterexample \(counterexample.violations)"
            trace = counterexample.trace.map { "\(String(describing: $0.action)) -> \($0.state)" }
        case .incomplete:
            outcome = "incomplete"
        }
    }
}

struct ComposedCheck: Sendable, CustomTestStringConvertible {
    let name: String
    let reports: @Sendable () throws -> (system: ReportSummary, composed: ReportSummary)
    var testDescription: String { name }

    init<Spec: SystemSpecification>(_: Spec.Type, _ name: String)
    where Spec.Model: _LinkedModel, Spec.Model._Input == Spec.Action, Spec.Model._Turn == Int,
          Spec.Configuration == EmptyModelConfiguration, Spec.Property: CaseIterable {
        self.name = name
        reports = {
            typealias System = SystemMachine<Spec>
            typealias Composed = _ComposedMachine<Spec>
            let system = try CheckRequest<System>(name, checking: Set(System.Property.allCases), deadlock: nil,
                starts: { _ in .init(states: try System.initialMachines(copies: [:]), failures: []) })
                .checkReport(maximumStates: 100_000)
            let composed = try CheckRequest<Composed>(name, checking: Set(Composed.Property.allCases), deadlock: nil,
                starts: { _ in .init(states: try Composed.initialMachines(), failures: []) })
                .checkReport(maximumStates: 100_000)
            return (ReportSummary(system), ReportSummary(composed))
        }
    }
}
