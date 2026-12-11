import Foundation
import SwiftTLANativeCompiler
import Testing
import UpstreamParity
@testable import SwiftTLA

/// Every module text and every `.cfg` comes from one frame and one configuration writer.
/// The expected texts below are written by hand from the TLA+ module layout.
struct ModuleFrameAssemblyTests {
    @Test("the frame writes the header, both declarations, EXTENDS, the body and appended definitions before one terminator")
    func frameWritesEveryPiece() {
        let encoded = "\"\(FormalStringEncoding.prefix)41\""
        let source = TLAModuleSource(name: "Framed", headerComments: [ConfiguredInt64.declaration],
            extends: ["Integers", "TLC"], body: ["", "X == \(encoded)"]).appending(["Y == X", ""])
        #expect(source.text == """
            ---- MODULE Framed ----
            \(ConfiguredInt64.declaration)
            \(FormalStringEncoding.declaration)
            EXTENDS Integers, TLC

            X == \(encoded)
            Y == X

            ====

            """)
        #expect(TLAModuleSource(name: "Empty", extends: [], body: []).text == "---- MODULE Empty ----\n====\n")
    }

    @Test("configured constant values are definitions the frame writes after the body")
    func frameWritesConfiguredConstants() throws {
        let rendered = try RenderedSpecification(
            _generatedModule: TLAModuleSource(name: "Configured", extends: [], body: ["CONSTANT Input", "Spec == TRUE"]),
            compilationIdentity: "configured", declarations: [], _generatedConstants: [], checkDeadlock: false,
            _generatedIntegerBitWidth: Int.bitWidth, _generatedIntrinsicInvariants: [], invariants: [],
            reachabilityProperties: [], properties: [], refinements: [], symmetry: [], actions: [],
            _generatedParameters: [(name: "Input", value: .tuple([.int(1), .int(2)]))])
        #expect(rendered.tlaBundle.tla == """
            ---- MODULE Configured ----
            CONSTANT Input
            Spec == TRUE
            __SwiftTLAParameter0 == <<1, 2>>
            ====

            """)
        #expect(rendered.tlaBundle.cfg == "SPECIFICATION Spec\nCHECK_DEADLOCK FALSE\nCONSTANT Input <- __SwiftTLAParameter0\n")
    }

    @Test("a linked generated refinement is a definition block the frame writes after the configured constants")
    func frameWritesLinkedRefinement() throws {
        let configuration = try FairRefinementTarget.Configuration(N: 1)
        let concreteField = try #require(ConfiguredCounter.State.fieldIdentities[\ConfiguredCounter.State.value]?.formalName)
        let compiler = try compiledFixture(FairRefinementTarget.self, in: "GeneratedRefinementBehaviorFixtures.swift")
        let source = try compiledFixture(ConfiguredCounter.self, in: "../../Sources/UpstreamParity/ValidationModels/ConfiguredCounter.swift")
            .render(configuration: ConfiguredCounter.Configuration(limit: 1, stopAtLimit: true))
        func linking(_ rendered: RenderedSpecification, as name: String) throws -> RenderedSpecification {
            try rendered.addingGeneratedRefinement(name, instance: "finite", of: FairRefinementTarget.Machine.self,
                compiler: compiler, configuration: configuration, behavior: .initialAndNext,
                parameters: [(\FairRefinementTarget.Configuration.N, "1")],
                state: [(\FairRefinementTarget.State.value, concreteField)])
        }
        let linked = try linking(source, as: "FiniteSafety")
        let repeated = try linking(linked, as: "FiniteSafetyAgain")
        let original = source.tlaBundle.tla
        let opening = String(original.dropLast("====\n".count))
        try #require(original.hasSuffix("\n====\n"))
        let target = try #require(linked.tlaBundle.imports.first { $0.tla.contains("CONSTANTS EnabledValue") }?.name)
        for (bundle, claims) in [(linked.tlaBundle, ["FiniteSafety"]), (repeated.tlaBundle, ["FiniteSafety", "FiniteSafetyAgain"])] {
            #expect(bundle.tla.hasPrefix(opening))
            #expect(bundle.tla.hasSuffix(claims.map { "\($0) == finite!Init /\\ [][finite!Next]_(\(concreteField))\n" }.joined()
                + "__SwiftTLAParameter_6 == -1\n__SwiftTLAParameter_7 == \"a\\\"b\"\n====\n")
                || bundle.tla.contains("\n\(claims.last!) == finite!Init /\\ [][finite!Next]_(\(concreteField))\n"))
            let added = bundle.tla.dropFirst(opening.count).split(separator: "\n", omittingEmptySubsequences: false)
            #expect(added.filter { $0.hasPrefix("finite == INSTANCE \(target) WITH ") }.count == 1)
            #expect(added.last == "" && added.dropLast().last == "====")
            #expect(bundle.tla.components(separatedBy: "\n====\n").count == 2)
        }
    }

    @Test("a temporal obligation is the rendered module with two definitions the frame appends, and its cfg comes from the configuration writer")
    func frameWritesTemporalObligation() throws {
        let rendered = try compiledFixture(TransitionPropertyClaims.self, in: "../../Sources/UpstreamParity/ValidationModels/TransitionPropertyClaims.swift")
            .render(configuration: TransitionPropertyClaims.Configuration(limit: 2))
        let obligations = try #require(rendered.temporalObligations["composed"])
        let bundles = try #require(try rendered.temporalObligationBundles(checking: "composed"))
        let original = rendered.tlaBundle.tla
        try #require(original.hasSuffix("\n====\n"))
        #expect(bundles.map(\.tla) == obligations.map { obligation in
            original.dropLast("====\n".count)
                + "__SwiftTLAObligationBehavior == Spec /\\ (\(obligation.initialCondition))\n"
                + "__SwiftTLAObligationProperty == \(obligation.property)\n\n====\n"
        })
        #expect(bundles.allSatisfy {
            $0.cfg == "SPECIFICATION __SwiftTLAObligationBehavior\nCHECK_DEADLOCK FALSE\nCONSTANT limit = 2\nPROPERTY __SwiftTLAObligationProperty\n"
        })
    }

    @Test("a public action check is a wrapper module the frame writes, with INIT and NEXT first in its cfg")
    func frameWritesPublicActionCheck() throws {
        let scenario = try #require(ConfiguredWideIntegerSuccessModel.Machine.validationScenarios().first { $0.name == "wideSend" })
        let rendered = try compiledFixture(ConfiguredWideIntegerSuccessModel.self, in: "ConfiguredWideIntegerOutcomeFixtures.swift")
            .render(validation: scenario)
        let check = try #require(rendered.publicActionChecks.first)
        let name = check.bundle.root.name
        let lines = check.bundle.tla.split(separator: "\n", omittingEmptySubsequences: false)
        #expect(Array(lines.prefix(4)) == ["---- MODULE \(name) ----", Substring(ConfiguredInt64.declaration),
            "EXTENDS \(rendered.tlaBundle.root.name), TLC", "VARIABLE \(name)Sent"])
        #expect(lines[4].hasPrefix("\(name)Init == ("))
        #expect(Array(lines.suffix(5)).map(String.init).enumerated().allSatisfy { index, line in
            [index == 0 ? line.hasPrefix("\(name)Next == ~\(name)Sent /\\ ") : true,
             index == 1 ? line.hasPrefix("\(check.invariant) == IF \(name)Sent THEN (") : true,
             index == 2 ? line == "\(check.postcondition) == TLCGet(\"stats\").distinct = 2" : true,
             index == 3 ? line == "====" : true, index == 4 ? line.isEmpty : true].allSatisfy { $0 }
        })
        let constants = try #require(rendered.tlaBundle.cfg).split(separator: "\n").filter { $0.hasPrefix("CONSTANT ") }
        #expect(check.bundle.cfg == (["INIT \(name)Init", "NEXT \(name)Next", "CHECK_DEADLOCK FALSE"] + constants.map(String.init)
            + ["INVARIANT \(check.invariant)", "POSTCONDITION \(check.postcondition)"]).joined(separator: "\n") + "\n")
    }

    @Test("an initial-failure probe is a wrapper module the frame writes, with a cfg from the configuration writer")
    func frameWritesInitialFailureProbe() throws {
        let scenario = try #require(try ParameterizedRefinementCounter.Machine.validationScenarios().first)
        let rendered = try renderCorpusValidation(scenario)
        let probe = try #require(try rendered.initialEvaluationFailureBundle())
        let recording = try #require(try rendered.initialEvaluationFailureBundle(capturingRecord: true))
        let base = rendered.tlaBundle.root.name
        let name = base + "__InitialFailureCheck"
        let constants = try #require(rendered.tlaBundle.cfg).split(separator: "\n").filter { $0.hasPrefix("CONSTANT ") }
        #expect(probe.root.name == name)
        #expect(probe.tla == """
            ---- MODULE \(name) ----
            EXTENDS \(base)
            VARIABLE \(name)__ProbeState
            ASSUME ~__SwiftTLAAnyInitialEvaluationFailure
            \(name)__ProbeInit == FALSE /\\ Init /\\ \(name)__ProbeState = 0
            \(name)__ProbeNext == FALSE /\\ \(name)__ProbeState' = \(name)__ProbeState
            ====

            """)
        #expect(recording.tla.hasPrefix("---- MODULE \(name) ----\nEXTENDS \(base), TLC\n"))
        #expect(probe.cfg == (["INIT \(name)__ProbeInit", "NEXT \(name)__ProbeNext", "CHECK_DEADLOCK FALSE"]
            + constants.map(String.init)).joined(separator: "\n") + "\n")
    }
}
