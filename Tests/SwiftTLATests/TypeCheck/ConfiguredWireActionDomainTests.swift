import SwiftTLA
import Testing
import UpstreamParity

extension ExecutableFieldIdentityTests {
    @Test("TLC checks signed and cross-limb wire ranges and explores the emitted Next",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredWireActionDomains() throws {
        try checkEmittedDomains()

        let bundle = try CheckedTurn(machine: ParameterizedWrites.Machine.self, in: "ParameterizedWriteIdentityFixtures.swift").bundle
        try #require(bundle.usesConfiguredInt64)
        let zero = word(0, 0, 0, 0)
        let one = word(0, 0, 0, 1)
        let two = word(0, 0, 0, 2)
        let three = word(0, 0, 0, 3)
        let five = word(0, 0, 0, 5)
        let probe = "ConfiguredWireActionDomainProbe"
        let source = #"""
            ---- MODULE \#(probe) ----
            EXTENDS \#(bundle.root.name), TLC
            First == x' = \#(two) /\ y' = \#(one) /\ z' = \#(zero)
            Second == x' = \#(three) /\ y' = \#(two) /\ z' = \#(zero)
            Third == x' = \#(five) /\ y' = \#(three) /\ z' = \#(zero)
            ExpectedNext ==
                /\ ENABLED (Next /\ First)
                /\ ENABLED (Next /\ Second)
                /\ ENABLED (Next /\ Third)
                /\ ~ENABLED (Next /\ ~(First \/ Second \/ Third))
            ExpectedTotal == TLCGet("stats").distinct = 4
            ====
            """#
        let cfg = """
            INIT Init
            NEXT Next
            CHECK_DEADLOCK FALSE
            INVARIANT ExpectedNext
            POSTCONDITION ExpectedTotal
            """
        let run = try runProbe(bundle: bundle, root: bundle.root.tla, name: probe, probe: source,
            cfg: cfg, id: "configured-wire-action-domains")
        try #require(run.outcome == .completed, "\(run.output)")
    }

    private func checkEmittedDomains() throws {
        let model = """
            @TLAModel struct WideDomainProbe {
                private(set) var chosen = 0
                private(set) var kind = 0

                @Action mutating func crossing(@In(-2...1) candidate: Int) {
                    chosen = candidate
                    kind = 1
                }
                @Action mutating func carry(@In(65535...65536) candidate: Int) {
                    chosen = candidate
                    kind = 2
                }
                @Action mutating func maximum(@In(9223372036854775806...9223372036854775807) candidate: Int) {
                    chosen = candidate
                    kind = 3
                }
                @Action mutating func endpoint(@In(9223372036854775807...9223372036854775807) candidate: Int) {
                    chosen = candidate
                    kind = 4
                }
                @Action mutating func empty(@In(2..<2) candidate: Int) {
                    chosen = candidate
                    kind = 5
                }
            }
            """
        let bundle = try CheckedTurn(source: model, declaration: "WideDomainProbe").bundle
        try #require(bundle.usesConfiguredInt64)
        let one = word(0, 0, 0, 1)
        let two = word(0, 0, 0, 2)
        let three = word(0, 0, 0, 3)
        let four = word(0, 0, 0, 4)
        let five = word(0, 0, 0, 5)
        let probe = "EmittedWideDomains"
        // Observe the actual emitted Next. Each expected value must enable an
        // edge for its action, and every other successor must be disabled.
        let source = #"""
            ---- MODULE \#(probe) ----
            EXTENDS \#(bundle.root.name), TLC
            Crossing == {\#(word(-1, 65535, 65535, 65534)), \#(word(-1, 65535, 65535, 65535)), \#(word(0, 0, 0, 0)), \#(one)}
            Carry == {\#(word(0, 0, 0, 65535)), \#(word(0, 0, 1, 0))}
            Maximum == {\#(word(32767, 65535, 65535, 65534)), \#(word(32767, 65535, 65535, 65535))}
            Endpoint == {\#(word(32767, 65535, 65535, 65535))}
            ExpectedNext ==
                \/ (kind' = \#(one) /\ chosen' \in Crossing)
                \/ (kind' = \#(two) /\ chosen' \in Carry)
                \/ (kind' = \#(three) /\ chosen' \in Maximum)
                \/ (kind' = \#(four) /\ chosen' \in Endpoint)
            Words ==
                /\ (\A candidate \in Crossing : ENABLED (Next /\ kind' = \#(one) /\ chosen' = candidate))
                /\ (\A candidate \in Carry : ENABLED (Next /\ kind' = \#(two) /\ chosen' = candidate))
                /\ (\A candidate \in Maximum : ENABLED (Next /\ kind' = \#(three) /\ chosen' = candidate))
                /\ (\A candidate \in Endpoint : ENABLED (Next /\ kind' = \#(four) /\ chosen' = candidate))
                /\ ~ENABLED (Next /\ kind' = \#(five))
                /\ ~ENABLED (Next /\ ~ExpectedNext)
            ExpectedTotal == TLCGet("stats").distinct = 10
            ====
            """#
        let cfg = """
            INIT Init
            NEXT Next
            CHECK_DEADLOCK FALSE
            INVARIANT Words
            POSTCONDITION ExpectedTotal
            """
        let run = try runProbe(bundle: bundle, root: bundle.root.tla, name: probe, probe: source,
            cfg: cfg, id: "emitted-wide-domains")
        try #require(run.outcome == .completed, "\(run.output)")
    }

    private func word(_ high: Int, _ first: Int, _ second: Int, _ low: Int) -> String {
        #"<<"__SwiftTLA_UTF8_V1__INT64", \#(high), \#(first), \#(second), \#(low)>>"#
    }
}
