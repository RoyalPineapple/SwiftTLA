import enum SwiftTLAGateCore.Gate
import Foundation
import SwiftTLAMacros
@testable import SwiftTLACompiler
import Testing
import TLAPlusParser
import TLAPlusSyntax
import UpstreamParity
@testable import SwiftTLA

/// Every module text and every `.cfg` comes from one frame and one configuration writer.
/// The expected texts below are written by hand from the TLA+ module layout.
struct ModuleFrameAssemblyTests {
    @Test("a linked generated refinement is a definition block the module frame writes before its terminator")
    func frameWritesLinkedRefinement() throws {
        let configuration = LinkedFrameTarget.Configuration(N: 1, enabled: true, allowedValues: [1, 2], minimum: -1)
        let concreteField = try #require(ConfiguredCounter.State.fieldIdentities[\ConfiguredCounter.State.value]?.formalName)
        let renderedTarget = try compiledFixture(LinkedFrameTarget.self, in: "ModuleFrameAssemblyTests.swift")
            .render(configuration: configuration)
        let source = try compiledFixture(ConfiguredCounter.self, in: "../../Sources/UpstreamParity/ValidationModels/ConfiguredCounter.swift")
            .render(configuration: ConfiguredCounter.Configuration(limit: 1, stopAtLimit: true))
        let targetField = \LinkedFrameTarget.State.value
        let targetName = try #require(LinkedFrameTarget.State.fieldIdentities[targetField]?.formalName)
        #expect(targetName == "value")
        func linking(_ rendered: RenderedSpecification, as name: String) throws -> RenderedSpecification {
            try rendered.linkingGeneratedRefinement(name, instance: "finite", target: renderedTarget,
                behavior: .initialAndNext, parameters: [("N", "1")], state: [(targetName, concreteField)])
        }
        func claim(_ name: String) -> String { "\(name) == finite!Init /\\ [][finite!Next]_(\(concreteField))" }
        /// The lines a link adds to `before`: everything between its body and the terminator.
        func added(to before: TLAModuleBundle, in after: TLAModuleBundle) throws -> [Substring] {
            let opening = before.tla.dropLast("====\n".count)
            try #require(before.tla.hasSuffix("\n====\n") && after.tla.hasPrefix(opening) && after.tla.hasSuffix("\n====\n"))
            return after.tla.dropFirst(opening.count).dropLast("====\n".count).split(separator: "\n", omittingEmptySubsequences: false).dropLast()
        }
        let linked = try linking(source, as: "FiniteSafety")
        let repeated = try linking(linked, as: "FiniteSafetyAgain")
        let target = try #require(linked.tlaBundle.imports.first { $0.name.hasPrefix("LinkedFrameTarget") }?.name)
        let first = try added(to: source.tlaBundle, in: linked.tlaBundle)
        #expect(first.count >= 3)
        #expect(first.first?.hasPrefix("CONSTANTS ") == true)
        #expect(first.dropFirst().first?.hasPrefix("finite == INSTANCE \(target) WITH ") == true)
        #expect(first.dropFirst().first?.contains("\(targetName) <- (\(concreteField))") == true)
        #expect(first.dropFirst(2).first.map(String.init) == claim("FiniteSafety"))
        #expect(first.dropFirst(3).allSatisfy { $0.hasPrefix("__SwiftTLAParameter") })
        let second = try added(to: linked.tlaBundle, in: repeated.tlaBundle)
        #expect(second.first.map(String.init) == claim("FiniteSafetyAgain"))
        #expect(second.dropFirst().allSatisfy { $0.hasPrefix("__SwiftTLAParameter") })
    }

    @Test("The declared state order and typed substitutions survive independent module construction")
    func declarationIdentity() throws {
        func module(_ operand: String) throws -> TLAModuleSource {
            let frame = TLAModuleSource.Declarations(wire: nil, constants: ["Limit"],
                assumptions: [.init("Limit", .int(2))], symmetry: [], variables: ["z", "a"])
            let instance = try TLAModuleSource.Section.instance("Copy", of: "Model",
                bindings: [("Source", .reference(operand)), ("Maximum", .reference("Limit"))])
            guard case .syntax(let nodes) = instance, let copy = nodes.first.flatMap({ $0.as(ModuleDefinitionDeclSyntax.self) }),
                  let substitutions = copy.instantiation.withClause?.substitutions else {
                Issue.record("Expected a typed INSTANCE")
                throw CancellationError()
            }
            #expect(substitutions.map(\.target.trimmedDescription) == ["Source", "Maximum"])
            return TLAModuleSource(name: "Host", headerComments: [], extends: ["Naturals"], declarations: frame,
                body: [instance, try instance.forwarding("Spec", as: "Preserved", through: "Copy")])
        }
        let source = try module("z")
        #expect(source.variableNames == ["z", "a"])
        #expect(try Set([source, module("z"), module("a")]).count == 2)
        #expect(source.text == """
            ---- MODULE Host ----
            EXTENDS Naturals

            CONSTANTS Limit
            ASSUME Limit = 2

            VARIABLES z, a

            Copy == INSTANCE Model WITH Source <- z, Maximum <- Limit
            Preserved == Copy!Spec
            ====

            """)
    }

    @Test("the frame writes the header, both declarations, EXTENDS, the body and appended definitions before one terminator")
    func frameWritesEveryPiece() throws {
        let encoded = "\"\(FormalStringEncoding.prefix)41\""
        let source = try TLAModuleSource(name: "Framed", headerComments: [ConfiguredInt64.declaration, "\\* model header"],
            extends: ["Integers", "TLC"], body: ["", "X == \(encoded)"]).appending(["Y == X", ""])
        let frame = Parser.parse(source: source.text)
        #expect(!frame.hasError)
        #expect(frame.module.header.name.text == "Framed")
        #expect(frame.module.extendsClause?.modules.map(\.name.text) == ["Integers", "TLC"])
        #expect(frame.module.moduleEnd.text == "====")
        #expect(source.text == """
            ---- MODULE Framed ----
            \(ConfiguredInt64.declaration)
            \\* model header
            \(FormalStringEncoding.declaration)
            EXTENDS Integers, TLC

            X == \(encoded)
            Y == X

            ====

            """)
        #expect(TLAModuleSource(name: "Empty", extends: [], body: []).text == "---- MODULE Empty ----\n====\n")
        #expect(TLAModuleSource(name: "Empty", extends: ["TLC"], body: [""]).text
            == "---- MODULE Empty ----\nEXTENDS TLC\n\n====\n")
    }

    @Test("the frame preserves mixed source sections and spellings outside the syntax identifier grammar")
    func framePreservesLegacySectionsAndNames() throws {
        let header = "\\* e\u{301}"
        let comment = "(* legacy\r\n====\n*)"
        let instance = try TLAModuleSource.Section.instance("Copy", of: "Target", bindings: [])
        let mixed = try TLAModuleSource(name: "Mixed", headerComments: [header], extends: ["TLC", "WF_Legacy"],
            sections: [.rendered(comment), instance, .rendered("")]).appending(["After == TRUE"])
        let expected = "---- MODULE Mixed ----\n\(header)\nEXTENDS TLC, WF_Legacy\n\(comment)\n"
            + "Copy == INSTANCE Target\n\nAfter == TRUE\n====\n"
        #expect(mixed.text.utf8.elementsEqual(expected.utf8))

        let rawName = TLAModuleSource(name: "WF_Host", extends: ["TLC"], body: [])
        #expect(!Gate.validModuleName("WF_Host"))
        #expect(rawName.text == "---- MODULE WF_Host ----\nEXTENDS TLC\n====\n")
    }

    @Test("checking views retain ordered imports when the helper block is removed", arguments: ["WithImports", "DOMAIN"])
    func checkingViewKeepsImports(module: String) throws {
        let wire = ConfiguredInt64(prefix: "__Frame")
        let source = TLAModuleSource(name: module, headerComments: [ConfiguredInt64.declaration],
            extends: ["Integers", "TLCExtra"], body: [try wire.definitions, "Ready == TRUE"])
        let view = try source.checkingView()
        #expect(view.extends("Integers"))
        #expect(!view.extends("TLC"))
        let extended = view.extending("TLC")
        #expect(extended.extending("TLC") == extended)
        #expect(extended.text == "---- MODULE \(module) ----\nEXTENDS Integers, TLCExtra, TLC\n\nReady == TRUE\n====\n")
        #expect(!source.extends("TLC"))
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
        let scenario = try #require(ConfiguredWideIntegerSuccessModel.scenarios().first { $0.name == "wideSend" })
        let rendered = try checkedPublicActions(scenario, in: "ConfiguredWideIntegerOutcomeFixtures.swift")
        let check = try #require(rendered.publicActionChecks.first)
        let name = check.bundle.root.name
        let lines = check.bundle.tla.split(separator: "\n").map(String.init)
        try #require(lines.count == 16)
        #expect(Array(lines.prefix(5)) == ["---- MODULE \(name) ----", FormalStringEncoding.declaration,
            ConfiguredInt64.declaration, "EXTENDS \(rendered.tlaBundle.root.name), TLC", "VARIABLE \(name)Sent"])
        #expect(lines[5] == "\(name)Init ==")
        #expect(lines[6].hasPrefix("    /\\ TRUE /\\ committed = FALSE /\\ maximum = "))
        #expect(lines[7] == "    /\\ Init")
        #expect(lines[8] == "    /\\ \(name)Sent = FALSE")
        #expect(Array(lines[9...12]) == ["\(name)Next ==", "    /\\ ~\(name)Sent", "    /\\ add", "    /\\ \(name)Sent' = TRUE"])
        #expect(lines[13].hasPrefix("\(check.invariant) == IF \(name)Sent THEN TRUE /\\ committed = TRUE"))
        #expect(lines[14] == "\(check.postcondition) == TLCGet(\"stats\").distinct = 2")
        #expect(lines[15] == "====")
        #expect(check.bundle.tla.hasSuffix("====\n"))
        let constants = rendered.tlaBundle.cfg.split(separator: "\n").filter { $0.hasPrefix("CONSTANT ") }
        #expect(check.bundle.cfg == (["INIT \(name)Init", "NEXT \(name)Next"] + constants.map(String.init)
            + ["CHECK_DEADLOCK FALSE", "INVARIANT \(check.invariant)", "POSTCONDITION \(check.postcondition)"]).joined(separator: "\n") + "\n")
    }

    @Test("an initial-failure probe is a wrapper module the frame writes, with a cfg from the configuration writer")
    func frameWritesInitialFailureProbe() throws {
        let scenario = try #require(ParameterizedRefinementCounter.scenarios().first)
        let rendered = try renderCorpusValidation(scenario)
        let probe = try #require(try rendered.initialEvaluationFailureBundle())
        let recording = try #require(try rendered.initialEvaluationFailureBundle(capturingRecord: true))
        let base = rendered.tlaBundle.root.name
        let name = base + "__InitialFailureCheck"
        let constants = rendered.tlaBundle.cfg.split(separator: "\n").filter { $0.hasPrefix("CONSTANT ") }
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
        #expect(recording.tla.contains("ASSUME PrintT(__SwiftTLASelectedInitialFailureRecord) /\\ ~__SwiftTLAAnyInitialEvaluationFailure"))
        #expect(probe.cfg == (["INIT \(name)__ProbeInit", "NEXT \(name)__ProbeNext"] + constants.map(String.init)
            + ["CHECK_DEADLOCK FALSE"]).joined(separator: "\n") + "\n")
        #expect(recording.cfg == probe.cfg)
        try recording.validateDeclaredClosure()
    }
}

/// A fair one-step target: `value` moves once from 0 to the configured `N`. A link binds only `N`, so the
/// linking module declares the other three configuration inputs as its own constants.
@TLAModel
struct LinkedFrameTarget {
    let N: Int
    let enabled: Bool
    let allowedValues: Set<Int>
    let minimum: Int

    private(set) var value = 0

    @Fair @Action mutating func advance() throws {
        try #when(value == 0 && enabled && allowedValues.contains(N) && minimum < N)
        value = N
    }
}
