import SwiftTLA
import Testing
import UpstreamParity
@testable import SwiftTLACompiler

extension ExecutableFieldIdentityTests {
    @Test("TLC checks signed and cross-limb wire ranges and explores the emitted Next",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredWireActionDomains() throws {
        let model = try compiledFixture(ParameterizedWrites.self, in: "ParameterizedWriteIdentityFixtures.swift")
        let bundle = try model.render().tlaBundle
        try #require(bundle.usesConfiguredInt64)

        func word(_ high: Int, _ first: Int, _ second: Int, _ low: Int) -> String {
            #"<<"__SwiftTLA_UTF8_V1__INT64", \#(high), \#(first), \#(second), \#(low)>>"#
        }
        let zero = word(0, 0, 0, 0)
        let one = word(0, 0, 0, 1)
        let two = word(0, 0, 0, 2)
        let three = word(0, 0, 0, 3)
        let five = word(0, 0, 0, 5)
        let crossing = try ConfiguredInt64.actionDomain(-2, 1).description
        let carry = try ConfiguredInt64.actionDomain(65_535, 65_536).description
        let maximum = try ConfiguredInt64.actionDomain(Int.max - 1, Int.max).description
        let singleton = try ConfiguredInt64.actionDomain(Int.max, Int.max).description
        let empty = try ConfiguredInt64.actionDomain(2, 1).description
        let probe = "ConfiguredWireActionDomainProbe"
        let source = #"""
            ---- MODULE \#(probe) ----
            EXTENDS \#(bundle.root.name), TLC
            Words ==
                /\ \#(crossing) = {\#(word(-1, 65535, 65535, 65534)), \#(word(-1, 65535, 65535, 65535)), \#(zero), \#(one)}
                /\ \#(carry) = {\#(word(0, 0, 0, 65535)), \#(word(0, 0, 1, 0))}
                /\ \#(maximum) = {\#(word(32767, 65535, 65535, 65534)), \#(word(32767, 65535, 65535, 65535))}
                /\ \#(singleton) = {\#(word(32767, 65535, 65535, 65535))}
                /\ \#(empty) = {}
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
            INVARIANTS Words ExpectedNext
            POSTCONDITION ExpectedTotal
            """
        let run = try runProbe(bundle: bundle, root: bundle.root.tla, name: probe, probe: source,
            cfg: cfg, id: "configured-wire-action-domains")
        try #require(run.outcome == .completed, "\(run.output)")
    }
}
