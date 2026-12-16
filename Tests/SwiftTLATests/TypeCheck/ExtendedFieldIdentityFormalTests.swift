import Foundation
import SwiftTLA
import Testing
@testable import SwiftTLACompiler

extension ExecutableFieldIdentityTests {
    @Test("Pinned TLC agrees with all three labeled nested operations and stops at the inner overflow",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredNestedOperands() throws {
        let fixture = NestedFieldIdentityFixtures.self
        let model = try CompiledModel(source: fixture.model, declarationNamed: fixture.modelName)
        let rendered = try model.render()
        let bundle = rendered.tlaBundle
        let formal = try model.program.renderModule()
        let combine = try action("combine", in: rendered).emittedInvocationName
        let compare = try action("compare", in: rendered).emittedInvocationName
        let lazy = try action("lazy", in: rendered).emittedInvocationName
        let overflow = try action("overflow", in: rendered)
        let lazyOverflow = try action("lazyOverflow", in: rendered)
        let lazyFailure = try #require(formal.actionFailureOperators[lazy])
        let strictSites = try #require(formal.orderedActionFailures[overflow.emittedBaseName])
        let reachedLazySites = try #require(formal.orderedActionFailures[lazyOverflow.emittedBaseName])
        let strict = try #require(strictSites.first)
        let reachedLazy = try #require(reachedLazySites.first)
        let operands = try #require(strict.operands)
        let lazyOperands = try #require(reachedLazy.operands)
        try #require(strict.operation == "addition" && reachedLazy.operation == "addition")
        let before = strict.predicate.replacingOccurrences(of: "OverflowFailure", with: "OverflowBefore")
        try #require(before != strict.predicate)
        let division = try #require(strictSites.first { $0.predicate.contains("DivisionByZeroFailure") })

        func n(_ value: Int) -> String { bundle.usesConfiguredInt64 ? ConfiguredInt64.literal(value) : String(value) }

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
                /\ ~ENABLED \#(overflow.emittedInvocationName)
                /\ ~ENABLED \#(lazyOverflow.emittedInvocationName)
                /\ ~\#(lazyFailure)
                /\ \#(strict.predicate) = ready
                /\ \#(reachedLazy.predicate) = ready
                /\ ~\#(division.predicate)
                /\ (ready => /\ \#(operands) = <<\#(n(Int.max)), \#(n(1))>>
                             /\ \#(before) = <<\#(n(23)), \#(n(Int.max))>>
                             /\ \#(lazyOperands) = <<\#(n(Int.max)), \#(n(1))>>)
            ExpectedTotal == TLCGet("stats").distinct = 8
            ====
            """#
        let result = try runProbe(bundle: bundle, root: bundle.root.tla, name: name, probe: probe, cfg: extendedConfig,
                                  id: "field-identity-nested")
        try #require(result.outcome == .completed, "\(result.output)")
        print("Semantic probe · field-identity-nested · TLC=two starts, six labeled outcomes, inner overflow without a successor")
    }

    @Test("Pinned TLC checks Set removal and Array append, including the first error after each attempted mutation",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredRemovalAndAppend() throws {
        let fixture = CollectionFieldIdentityFixtures.self
        let model = try CompiledModel(source: fixture.model, declarationNamed: fixture.modelName)
        let rendered = try model.render()
        let bundle = rendered.tlaBundle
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
