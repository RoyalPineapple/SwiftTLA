import Foundation
import SwiftTLA
import Testing
@testable import SwiftTLACompiler

extension ExecutableFieldIdentityTests {
    @Test("Pinned TLC checks signed quotient and remainder, skipped division, and the reached divisor",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredSignedNestedOperands() throws {
        let fixture = NestedFieldIdentityProbeFixtures.self
        let model = try CompiledModel(source: fixture.signedModel, declarationNamed: fixture.signedName)
        let rendered = try model.render()
        let bundle = rendered.tlaBundle
        try #require(!bundle.usesConfiguredInt64)
        let formal = try model.program.renderModule()
        let combine = try action("combine", in: rendered).emittedInvocationName
        let compare = try action("compare", in: rendered).emittedInvocationName
        let lazy = try action("lazy", in: rendered).emittedInvocationName
        let division = try action("division", in: rendered)
        let lazyFailure = try #require(formal.actionFailureOperators[lazy])
        let sites = try #require(formal.orderedActionFailures[division.emittedBaseName])
        let reached = try #require(sites.first { $0.predicate.contains("DivisionByZeroFailure") })
        let divisor = try #require(reached.operands)
        let earlier = sites.prefix(while: { $0 != reached })
        try #require(earlier.count == 2 && earlier.allSatisfy { $0.operation == "addition" })
        let noEarlierFailure = earlier.map { #"~\#($0.predicate)"# }.joined(separator: #" /\ "#)

        func n(_ value: Int) -> String { String(value) }

        let name = "FieldIdentityNestedProbe"
        let probe = #"""
            ---- MODULE \#(name) ----
            EXTENDS \#(bundle.root.name), TLC
            VARIABLES arrived, entryY
            ProbeInit == Init /\ arrived = "entry" /\ entryY = y
            ProbeNext ==
                /\ arrived = "entry"
                /\ UNCHANGED entryY
                /\ \/ (\#(combine) /\ arrived' = "combine")
                   \/ (\#(compare) /\ arrived' = "compare")
                   \/ (\#(lazy) /\ arrived' = "lazy")
            ExpectedSnapshot ==
                /\ entryY \in {\#(n(2)), \#(n(5))}
                /\ y = entryY
                /\ delta = \#(n(3)) /\ divisor = \#(n(3)) /\ zero = \#(n(0)) /\ unread = \#(n(17))
                /\ ~decoy /\ ready = (arrived = "entry")
                /\ (IF arrived = "combine"
                   THEN /\ x = \#(n(5))
                        /\ sum = (IF y = \#(n(2)) THEN \#(n(11)) ELSE \#(n(14)))
                        /\ product = (IF y = \#(n(2)) THEN \#(n(-22)) ELSE \#(n(-70)))
                        /\ quotient = (IF y = \#(n(2)) THEN \#(n(-7)) ELSE \#(n(-23)))
                        /\ remainder = \#(n(-1))
                   ELSE /\ x = \#(n(6)) /\ sum = \#(n(0)) /\ product = \#(n(0))
                        /\ quotient = \#(n(0)) /\ remainder = \#(n(0)))
                /\ (IF arrived = "compare"
                   THEN /\ ~lt /\ le = (y = \#(n(5))) /\ gt /\ ge = (y = \#(n(5)))
                        /\ eq /\ ~ne /\ inverted = (y = \#(n(2)))
                   ELSE /\ lt /\ ~le /\ ~gt /\ ~ge /\ ~eq /\ ne /\ ~inverted)
                /\ either = (arrived = "lazy") /\ both = (arrived # "lazy")
            ExpectedFailure ==
                /\ ~(ENABLED \#(division.emittedInvocationName))
                /\ ~\#(lazyFailure)
                /\ \#(noEarlierFailure)
                /\ \#(reached.predicate) = ready
                /\ (ready => \#(divisor) = 0)
            ExpectedTotal == TLCGet("stats").distinct = 8
            ====
            """#
        let result = try runProbe(bundle: bundle, root: bundle.root.tla, name: name, probe: probe, cfg: extendedConfig,
                                  id: "field-identity-signed-nested")
        try #require(result.outcome == .completed, "\(result.output)")
        print("Semantic probe · field-identity-signed-nested · TLC=two starts, six labeled outcomes, division by zero without a successor")
    }

    @Test("Pinned TLC keeps wide nested failure order, both preceding writes, and both lazy paths",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredWideNestedOperands() throws {
        let fixture = NestedFieldIdentityProbeFixtures.self
        let model = try CompiledModel(source: fixture.wideModel, declarationNamed: fixture.wideName)
        let rendered = try model.render()
        let bundle = rendered.tlaBundle
        try #require(bundle.usesConfiguredInt64)
        let formal = try model.program.renderModule()
        let lazy = try action("lazy", in: rendered)
        let overflow = try action("overflow", in: rendered)
        let lazyOverflow = try action("lazyOverflow", in: rendered)
        let skipped = try #require(formal.actionFailureOperators[lazy.emittedBaseName])
        let strictSites = try #require(formal.orderedActionFailures[overflow.emittedBaseName])
        let lazySites = try #require(formal.orderedActionFailures[lazyOverflow.emittedBaseName])
        let first = try #require(strictSites.first)
        let multiply = try #require(strictSites.first { $0.operation == "multiplication" })
        let reached = try #require(lazySites.first)
        try #require(first.operation == "addition" && reached.operation == "addition")
        let operands = try #require(first.operands)
        let lazyOperands = try #require(reached.operands)
        let prefix = first.predicate.replacingOccurrences(of: "OverflowFailure", with: "OverflowBefore")
        try #require(prefix != first.predicate)

        func n(_ value: Int) -> String { ConfiguredInt64.literal(value) }

        let name = "FieldIdentityWideNestedProbe"
        let probe = #"""
            ---- MODULE \#(name) ----
            EXTENDS \#(bundle.root.name), TLC
            ExpectedSnapshot ==
                /\ y \in {\#(n(2)), \#(n(5))}
                /\ x = \#(n(6)) /\ unread = \#(n(17)) /\ maximum = \#(n(Int.max)) /\ sum = \#(n(0))
                /\ ~decoy /\ either = (~ready) /\ both = ready
                /\ (ENABLED \#(lazy.emittedInvocationName)) = ready
            ExpectedFailure ==
                /\ ~(ENABLED \#(overflow.emittedInvocationName))
                /\ ~(ENABLED \#(lazyOverflow.emittedInvocationName))
                /\ ~\#(skipped)
                /\ \#(first.predicate) = ready
                /\ \#(reached.predicate) = ready
                /\ ~\#(multiply.predicate)
                /\ (ready => /\ \#(operands) = <<\#(n(Int.max)), \#(n(1))>>
                             /\ \#(prefix) = <<\#(n(23)), \#(n(Int.max))>>
                             /\ \#(lazyOperands) = <<\#(n(Int.max)), \#(n(1))>>)
            ExpectedTotal == TLCGet("stats").distinct = 4
            ====
            """#
        let cfg = """
            INIT Init
            NEXT Next
            CHECK_DEADLOCK FALSE
            INVARIANT ExpectedSnapshot
            INVARIANT ExpectedFailure
            POSTCONDITION ExpectedTotal
            """
        let result = try runProbe(bundle: bundle, root: bundle.root.tla, name: name, probe: probe, cfg: cfg,
                                  id: "field-identity-wide-nested")
        try #require(result.outcome == .completed, "\(result.output)")
        print("Semantic probe · field-identity-wide-nested · TLC=two starts, two labeled outcomes, strict and lazy overflow without successors")
    }

    @Test("Pinned TLC checks Set removal and Array append, including the first error after each attempted mutation",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredRemovalAndAppend() throws {
        let fixture = CollectionFieldIdentityFixtures.self
        let model = try CompiledModel(source: fixture.model, declarationNamed: fixture.modelName)
        let rendered = try model.render()
        let bundle = rendered.tlaBundle
        try #require(bundle.usesConfiguredInt64)
        let hostile = try CompiledModel(source: fixture.model + "\n\n" + fixture.overloads,
                                       declarationNamed: fixture.modelName).render().tlaBundle
        #expect(bundle.root == hostile.root && bundle.imports == hostile.imports && bundle.cfg == hostile.cfg)
        let formal = try model.program.renderModule()
        let removal = try action("removeMember", in: rendered).emittedInvocationName
        let insertion = try action("appendValue", in: rendered).emittedInvocationName

        func n(_ value: Int) -> String { bundle.usesConfiguredInt64 ? ConfiguredInt64.literal(value) : String(value) }

        let failures = try ["removeThenFail", "appendThenFail"].flatMap { label in
            let failureAction = try action(label, in: rendered)
            let sites = try #require(formal.orderedActionFailures[failureAction.emittedBaseName])
            try #require(sites.count == 1)
            let first = try #require(sites.first)
            let operands = try #require(first.operands)
            try #require(first.operation == "addition")
            return [
                #"/\ ~ENABLED \#(failureAction.emittedInvocationName)"#,
                #"/\ \#(first.predicate) = ready"#,
                #"/\ (ready => \#(operands) = <<\#(n(Int.max)), \#(n(1))>>)"#
            ]
        }.joined(separator: "\n    ")

        let name = "FieldIdentityRemoveAppendProbe"
        let probe = #"""
            ---- MODULE \#(name) ----
            EXTENDS \#(bundle.root.name), TLC
            VARIABLES arrived, entryCursor
            ProbeInit == Init /\ arrived = "entry" /\ entryCursor = cursor
            ProbeNext ==
                /\ arrived = "entry"
                /\ UNCHANGED entryCursor
                /\ \/ (\#(removal) /\ arrived' = "remove")
                   \/ (\#(insertion) /\ arrived' = "append")
            ExpectedSnapshot ==
                /\ entryCursor \in {\#(n(1)), \#(n(3))}
                /\ spare = \#(n(1)) /\ maximum = \#(n(Int.max)) /\ ready = (arrived = "entry")
                /\ observed = (IF ready THEN \#(n(0)) ELSE \#(n(1)))
                /\ members = (IF arrived = "remove" /\ entryCursor = \#(n(1))
                              THEN {\#(n(4))} ELSE {\#(n(1)), \#(n(4))})
                /\ (IF arrived = "append"
                   THEN /\ cursor = (IF entryCursor = \#(n(1)) THEN \#(n(2)) ELSE \#(n(4)))
                        /\ values = <<\#(n(2)), \#(n(2)), cursor>>
                   ELSE /\ cursor = entryCursor /\ values = <<\#(n(2)), \#(n(2))>>)
            ExpectedFailure ==
                \#(failures)
            ExpectedTotal == TLCGet("stats").distinct = 6
            ====
            """#
        let result = try runProbe(bundle: bundle, root: bundle.root.tla, name: name, probe: probe, cfg: extendedConfig,
                                  id: "field-identity-remove-append")
        try #require(result.outcome == .completed, "\(result.output)")
        print("Semantic probe · field-identity-remove-append · TLC=two starts, four labeled outcomes, two failing actions without successors")
    }

    private var extendedConfig: String {
        """
        INIT ProbeInit
        NEXT ProbeNext
        CHECK_DEADLOCK FALSE
        INVARIANT ExpectedSnapshot
        INVARIANT ExpectedFailure
        POSTCONDITION ExpectedTotal
        """
    }
}
