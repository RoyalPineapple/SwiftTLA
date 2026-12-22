import Foundation
import SwiftTLA
import SwiftTLACheckedModel
import Testing
@testable import SwiftTLACompiler

extension ExecutableFieldIdentityTests {
    @Test("Export retains the failed operation and writes before the failing assignment")
    func checkedFieldFailures() throws {
        let nested = NestedFieldIdentityProbeFixtures.self
        let signed = try CheckedTurn(source: nested.signedModel, declaration: nested.signedName)
        let before = try signed.before("division")
        #expect(signed.bundle.tla.contains("\(before) == <<29, x + 1>>"))
        #expect(signed.bundle.tla.contains("<<\"divisionByZero\", <<zero>>>>"))
        #expect(try signed.arithmetic("division") == [.intAdd, .intAdd, .intDivide, .intAdd])
        let wide = try CheckedTurn(source: nested.wideModel, declaration: nested.wideName)
        #expect(try wide.before("overflow") != wide.failure("overflow"))
        #expect(try wide.arithmetic("overflow") == [.intAdd, .intMultiply, .intAdd])
        let collection = try CheckedTurn(source: CollectionFieldIdentityFixtures.model, declaration: CollectionFieldIdentityFixtures.modelName)
        for action in ["appendThenFail", "removeThenFail"] {
            #expect(try collection.arithmetic(action) == [.intAdd])
            #expect(try collection.safety(action) != "TRUE")
            #expect(try collection.before(action) != collection.failure(action))
        }
    }

    @Test("Pinned TLC checks signed quotient and remainder, skipped division, and the reached divisor",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredSignedNestedOperands() throws {
        let fixture = NestedFieldIdentityProbeFixtures.self
        let turn = try CheckedTurn(source: fixture.signedModel, declaration: fixture.signedName)
        let bundle = turn.bundle
        try #require(!bundle.usesConfiguredInt64)
        let combine = try turn.action("combine")
        let compare = try turn.action("compare")
        let lazy = try turn.action("lazy")
        let division = try turn.action("division")
        let lazySafe = try turn.safety("lazy")
        let safe = try turn.safety("division")
        let failure = try turn.failure("division")
        let before = try turn.before("division")
        try #require(try turn.arithmetic("division") == [.intAdd, .intAdd, .intDivide, .intAdd])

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
                /\ ~(ENABLED \#(division))
                /\ \#(lazySafe)
                /\ (~\#(safe)) = ready
                /\ (ready => /\ \#(before) = <<29, x + 1>>
                             /\ x + 1 \in Int /\ x + 1 + 1 \in Int
                             /\ \#(failure) = <<"divisionByZero", <<0>>>>)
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
        let turn = try CheckedTurn(source: fixture.wideModel, declaration: fixture.wideName)
        let bundle = turn.bundle
        try #require(bundle.usesConfiguredInt64)
        let lazy = try turn.action("lazy")
        let overflow = try turn.action("overflow")
        let lazyOverflow = try turn.action("lazyOverflow")
        let skipped = try turn.safety("lazy")
        let safe = try turn.safety("overflow")
        let lazySafe = try turn.safety("lazyOverflow")
        let first = try turn.failure("overflow")
        let reached = try turn.failure("lazyOverflow")
        let prefix = try turn.before("overflow")
        try #require(try turn.arithmetic("overflow") == [.intAdd, .intMultiply, .intAdd])
        try #require(try turn.arithmetic("lazyOverflow") == [.intAdd])

        func n(_ value: Int) -> String { ConfiguredInt64.literal(value) }

        let name = "FieldIdentityWideNestedProbe"
        let probe = #"""
            ---- MODULE \#(name) ----
            EXTENDS \#(bundle.root.name), TLC
            ExpectedSnapshot ==
                /\ y \in {\#(n(2)), \#(n(5))}
                /\ x = \#(n(6)) /\ unread = \#(n(17)) /\ maximum = \#(n(Int.max)) /\ sum = \#(n(0))
                /\ ~decoy /\ either = (~ready) /\ both = ready
                /\ (ENABLED \#(lazy)) = ready
            ExpectedFailure ==
                /\ ~(ENABLED \#(overflow))
                /\ ~(ENABLED \#(lazyOverflow))
                /\ \#(skipped)
                /\ (~\#(safe)) = ready
                /\ (~\#(lazySafe)) = ready
                /\ (ready => /\ \#(first)[1] /= "integerOverflow.multiplication"
                             /\ \#(first) = <<"integerOverflow.addition", <<\#(n(Int.max)), \#(n(1))>>>>
                             /\ \#(prefix) = <<\#(n(23)), \#(n(Int.max))>>
                             /\ \#(reached) = <<"integerOverflow.addition", <<\#(n(Int.max)), \#(n(1))>>>>)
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
        let turn = try CheckedTurn(source: fixture.model, declaration: fixture.modelName)
        let bundle = turn.bundle
        try #require(bundle.usesConfiguredInt64)
        #expect(throws: SourceParseDiagnostic.self) {
            try CompiledModel(source: fixture.model + "\n\n" + fixture.overloads, declarationNamed: fixture.modelName)
        }
        let removal = try turn.action("removeMember")
        let insertion = try turn.action("appendValue")

        func n(_ value: Int) -> String { bundle.usesConfiguredInt64 ? ConfiguredInt64.literal(value) : String(value) }

        let failures = try ["removeThenFail", "appendThenFail"].flatMap { label in
            let action = try turn.action(label)
            let safe = try turn.safety(label)
            let failure = try turn.failure(label)
            try #require(try turn.arithmetic(label) == [.intAdd])
            return [
                #"/\ ~ENABLED \#(action)"#,
                #"/\ (~\#(safe)) = ready"#,
                #"/\ (ready => \#(failure) = <<"integerOverflow.addition", <<\#(n(Int.max)), \#(n(1))>>>>)"#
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
