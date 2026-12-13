import Testing
import UpstreamParity

struct TemporalFairLassoGraphTLCTests {
    @Test("pinned TLC agrees on intermittent progress under weak and strong fairness",
          .enabled(if: pinnedTLCIsInstalled), arguments: [false, true])
    func intermittentProgress(strong: Bool) throws {
        let graph = FairnessTestGraph.intermittentProgress(explicitStutters: false)
        let violates = graph.admitsViolation(of: .eventually, hits: [2], start: 0,
            fairness: [(.motion, false), (.progress, strong)], admittedEnabledness: nil)
        #expect(violates == !strong)

        // This reference specifies the topology directly, independently of the edge-table adapter.
        let progressFairness = strong ? "SF_node(Progress)" : "WF_node(Progress)"
        let tla = #"""
            ---- MODULE IntermittentProgress ----
            VARIABLE node
            Init == node = 0
            Progress == /\ node = 0
                        /\ node' = 2
            Motion == \/ /\ node = 0
                         /\ node' = 1
                      \/ /\ node = 1
                         /\ node' = 0
            Next == Progress \/ Motion
            Spec == /\ Init
                    /\ [][Next]_node
                    /\ WF_node(Motion)
                    /\ \#(progressFairness)
            ReachesTerminal == <>(node = 2)
            ====
            """#
        let cfg = """
            SPECIFICATION Spec
            PROPERTY ReachesTerminal
            CHECK_DEADLOCK FALSE
            """
        let (outcome, output) = try pinnedTLCRun(modules: [(name: "IntermittentProgress", tla: tla)],
            root: "IntermittentProgress", cfg: cfg, id: strong ? "intermittent-sf" : "intermittent-wf")
        #expect(outcome == (violates ? .livenessViolation : .completed), "\(output)")
    }
}
