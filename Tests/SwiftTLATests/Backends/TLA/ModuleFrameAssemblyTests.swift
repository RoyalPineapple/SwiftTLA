@testable import CheckFixtures
import Foundation
@testable import SwiftTLAExport
import enum SwiftTLAFormalStrings.ConfiguredInt64Header
import enum SwiftTLAGateCore.Gate
import SwiftTLAIntegerEncoding
import Testing
import TLAPlusParser
import TLAPlusSyntax
@testable import UpstreamParity
@testable import SwiftTLA

/// The expected texts below are written by hand from the TLA+ module layout.
struct ModuleFrameAssemblyTests {
    @Test("linked refinements share the target and settings but keep separate claims")
    func frameWritesLinkedRefinement() throws {
        let target = LinkedFrameTarget.Configuration(N: 1, enabled: true, allowedValues: [1, 2], minimum: -1)
        let additional = try target.formalParameters().entries.filter { $0.token.description != "N" }
        let sourceField = try #require(ConfiguredCounter.fieldIdentities[\ConfiguredCounter.value]?.formalName)
        let targetField = try #require(LinkedFrameTarget.fieldIdentities[\LinkedFrameTarget.value]?.formalName)
        #expect(targetField == "value")
        func linked(_ names: [String]) throws -> TLAModuleBundle {
            let properties = names.map { name in
                """
                @Refinement(behavior: .initialAndNext) var \(name): LinkedFrameTarget {
                    LinkedFrameTarget(N: 1, enabled: enabled, allowedValues: allowedValues, minimum: minimum, value: value)
                }
                """
            }.joined(separator: "\n")
            return try checkedMapping("ConfiguredCounter", in: "../../Sources/UpstreamParity/ValidationModels/ConfiguredCounter.swift",
                configuration: ConfiguredCounter.Configuration(limit: 1, stopAtLimit: true), additional: additional,
                importing: ["ModuleFrameFixtures.swift"], properties: """
                    let enabled: Bool
                    let allowedValues: Set<Int>
                    let minimum: Int
                    \(properties)
                    """)
        }
        let source = try linked([])
        let first = try linked(["FiniteSafety"])
        let repeated = try linked(["FiniteSafety", "FiniteSafetyAgain"])
        func units(_ bundle: TLAModuleBundle) throws -> [String] {
            let file = Parser.parse(source: bundle.tla)
            try #require(!file.hasError && bundle.tla.hasSuffix("\n====\n"))
            return file.module.units.map(\.trimmedDescription)
        }
        func claim(_ name: String) -> [String] {
            [
                "\(name)_target == INSTANCE LinkedFrameTarget WITH N <- 1, enabled <- enabled, "
                    + "allowedValues <- allowedValues, minimum <- minimum, \(targetField) <- \(sourceField)",
                "\(name)_state == <<\(sourceField)>>",
                "\(name) == \(name)_target!Init /\\ [][\(name)_target!Next]_\(name)_state"
            ]
        }
        let original = try units(source)
        let added = try units(first)
        let again = try units(repeated)
        #expect(added.filter { !original.contains($0) } == claim("FiniteSafety"))
        #expect(again.filter { !added.contains($0) } == claim("FiniteSafetyAgain"))
        #expect(again.filter { added.contains($0) } == added)
        #expect(added.filter { original.contains($0) } == original)
        for bundle in [first, repeated] {
            #expect(bundle.imports.filter { $0.name == "LinkedFrameTarget" }.count == 1)
            #expect(bundle.tla.contains("CONSTANTS limit, stopAtLimit, enabled, allowedValues, minimum\n"))
            let bindings = bundle.cfg.split(separator: "\n").filter { $0.hasPrefix("CONSTANT ") }
            #expect(bindings == ["CONSTANT limit = 1", "CONSTANT stopAtLimit = TRUE", "CONSTANT enabled = TRUE",
                "CONSTANT allowedValues = {1, 2}", "CONSTANT minimum <- __SwiftTLASetting4"])
            #expect(bundle.tla.contains("__SwiftTLASetting4 == -1\n"))
            try bundle.validateDeclaredClosure()
        }
    }

    @Test("The declared state order and typed substitutions survive independent module construction")
    func declarationIdentity() throws {
        func module(_ operand: String) -> TLAModule {
            let limit = TLAName("Limit")!
            let copy = TLAName("Copy")!
            return TLAModule(name: TLAName("Host")!, extending: [TLAName("Naturals")!], [
                .constants([limit]),
                .assume(.infix(.equal, .name(limit), .int(2))),
                .variables([TLAName("z")!, TLAName("a")!]),
                .instance(copy, of: TLAName("Model")!, with: [
                    (TLAName("Source")!, .name(TLAName(operand)!)), (TLAName("Maximum")!, .name(limit))
                ]),
                .define(TLAName("Preserved")!, as: .name(TLAName("Spec")!, in: copy))
            ])
        }
        let source = module("z")
        let variables = try #require(source.syntax.units.compactMap { $0.as(VariableDeclSyntax.self) }.first)
        #expect(variables.names.map(\.name.text) == ["z", "a"])
        let copy = try #require(source.syntax.units.compactMap { $0.as(ModuleDefinitionDeclSyntax.self) }.first)
        let substitutions = try #require(copy.instantiation.withClause?.substitutions)
        #expect(substitutions.map(\.target.text) == ["Source", "Maximum"])
        #expect(Set([source.text, module("z").text, module("a").text]).count == 2)
        #expect(source.text == """
            ---- MODULE Host ----
            EXTENDS Naturals

            CONSTANT Limit

            ASSUME Limit = 2

            VARIABLES z, a

            Copy == INSTANCE Model WITH Source <- z, Maximum <- Limit

            Preserved == Copy!Spec
            ====

            """)
    }

    @Test("the frame writes the header, both declarations, EXTENDS, the body and appended definitions before one terminator")
    func frameWritesEveryPiece() throws {
        var source = TLAModule(name: TLAName("Framed")!, extending: [TLAName("Integers")!, TLAName("TLC")!], [
            .define(TLAName("X")!, as: .string("é")), .define(TLAName("Y")!, as: .name(TLAName("X")!))
        ]).syntax
        source.header.closingDashes.trailingTrivia = [.newlines(1), .lineComment(ConfiguredInt64Header.declaration),
            .newlines(1), .lineComment("\\* model header")]
        let text = FormalStringEncoding.declare(in: source.description)
        let frame = Parser.parse(source: text)
        #expect(!frame.hasError)
        #expect(frame.module.header.name.text == "Framed")
        #expect(frame.module.extendsClause?.modules.map(\.name.text) == ["Integers", "TLC"])
        #expect(frame.module.moduleEnd.text == "====")
        #expect(text == """
            ---- MODULE Framed ----
            \(FormalStringEncoding.declaration)
            \(ConfiguredInt64Header.declaration)
            \\* model header
            EXTENDS Integers, TLC

            X == "\(FormalStringEncoding.prefix)C3A9"

            Y == X
            ====

            """)
        #expect(TLAModule(name: TLAName("Empty")!, extending: [], []).text == "---- MODULE Empty ----\n====\n")
        #expect(TLAModule(name: TLAName("Empty")!, extending: [TLAName("TLC")!], []).text
            == "---- MODULE Empty ----\nEXTENDS TLC\n====\n")
    }

    @Test("external modules preserve mixed source sections and names outside the syntax identifier grammar")
    func framePreservesLegacySectionsAndNames() throws {
        let header = "\\* e\u{301}"
        let comment = "(* legacy\r\n====\n*)"
        let module = TLAModule(name: TLAName("Mixed")!, extending: [], [
            .instance(TLAName("Copy")!, of: TLAName("Target")!, with: []), .define(TLAName("After")!, as: .bool(true))
        ])
        let body = module.syntax.units.map(\.trimmedDescription).joined(separator: "\n\n")
        let mixed = TLAModuleBundle.external(root: .init(name: "Mixed",
            tla: "---- MODULE Mixed ----\n\(header)\nEXTENDS TLC, WF_Legacy\n\(comment)\n\(body)\n====\n"))
        let expected = "---- MODULE Mixed ----\n\(header)\nEXTENDS TLC, WF_Legacy\n\(comment)\n"
            + "Copy == INSTANCE Target\n\nAfter == TRUE\n====\n"
        #expect(mixed.replacingConfiguration("SPECIFICATION After\n").tla.utf8.elementsEqual(expected.utf8))

        let rawName = "---- MODULE WF_Host ----\nEXTENDS TLC\n====\n"
        let external = TLAModuleBundle.external(root: .init(name: "WF_Host", tla: rawName))
        #expect(!Gate.validModuleName("WF_Host"))
        #expect(external.replacingConfiguration("").tla == rawName)
    }

    @Test("checking views retain ordered imports without the helper block", arguments: ["WithImports", "DOMAIN"])
    func checkingViewKeepsImports(module: String) throws {
        let name = try #require(TLAName(module: module))
        let wire = ConfiguredInteger(prefix: "__Frame")
        let imports = [TLAName("Integers")!, TLAName("TLCExtra")!]
        let body = [TLADeclaration.define(TLAName("Ready")!, as: .bool(true))]
        let source = try TLAModule(name: name, extending: imports, body, wordDefinitions: wire.definitionSyntax())
        #expect(source.text.contains(ConfiguredInt64Header.declaration))
        #expect(source.text.contains(wire.add))
        let ordered = try #require(source.syntax.extendsClause?.modules.map(\.name.text))
        #expect(ordered == ["Integers", "TLCExtra"])
        let tlc = TLAName("TLC")!
        let view = TLAModule(name: name, extending: imports + [tlc], body)
        #expect(TLAModule(name: name, extending: imports + [tlc, tlc], body).text == view.text)
        #expect(view.text == "---- MODULE \(module) ----\nEXTENDS Integers, TLCExtra, TLC\n\nReady == TRUE\n====\n")
        #expect(source.syntax.extendsClause?.modules.map(\.name.text) == ordered)
    }

    @Test("configured constant values are definitions the frame writes after the body")
    func frameWritesConfiguredConstants() throws {
        let source = """
            @TLAModel struct Configured {
                let Input: [Int]
                private(set) var count = 0
                @Action mutating func stay() { count = 0 }
            }
            """
        let rendered = try checkedModel(source: source, declaration: "Configured", values: ["Input": "[1, 2]"]).exported()
        let bundle = try rendered.comparisonBundle(checking: [], checkDeadlock: false)
        #expect(bundle.tla == """
            ---- MODULE Configured ----
            EXTENDS Integers

            CONSTANT Input

            VARIABLE count

            Init == count = 0

            stay == count' = 0

            Next == stay

            Spec == Init /\\ [][Next]_count

            TypeOK == count \\in Int

            __SwiftTLASetting0 == <<1, 2>>
            ====

            """)
        #expect(bundle.cfg == "SPECIFICATION Spec\nCONSTANT Input <- __SwiftTLASetting0\nINVARIANT TypeOK\nCHECK_DEADLOCK FALSE\n")
    }

    @Test("each obligation selects one pair of definitions from the original module")
    func frameWritesTemporalObligation() throws {
        let scenario = try #require(TransitionPropertyClaims.scenarios().first { $0.name == "Two" })
        let rendered = try checkedScenario(scenario, in: "../../Sources/UpstreamParity/ValidationModels/TransitionPropertyClaims.swift")
        let bundles = try #require(try rendered.temporalObligationBundles(checking: "composed"))
        let original = rendered.tlaBundle.tla
        try #require(original.hasSuffix("\n====\n") && bundles.count == 2)
        let cases = [
            ("TRUE ELSE FALSE", "[][IF value.count + 1 = (value.count + 1)' THEN TRUE ELSE (value.count + 1)' > value.count + 1]_value"),
            ("FALSE ELSE TRUE", "<>(value.count = 1)")
        ]
        for (bundle, (condition, formula)) in zip(bundles, cases) {
            #expect(bundle.tla == original)
            let lines = bundle.cfg.split(separator: "\n")
            try #require(lines.count == 5)
            let spec = lines[0].dropFirst("SPECIFICATION ".count)
            let property = lines[3].dropFirst("PROPERTY ".count)
            #expect(bundle.cfg == "SPECIFICATION \(spec)\nCONSTANT limit = 2\nINVARIANT TypeOK\nPROPERTY \(property)\nCHECK_DEADLOCK FALSE\n")
            #expect(original.contains("\n\(spec) == Spec /\\ (IF value.count = 0 THEN \(condition))\n"))
            #expect(original.contains("\n\(property) == \(formula)\n"))
        }
    }

    @Test("a public action check is a wrapper module the frame writes, with INIT and NEXT first in its cfg")
    func frameWritesPublicActionCheck() throws {
        let scenario = try #require(ConfiguredWideIntegerSuccessModel.scenarios().first { $0.name == "wideSend" })
        let rendered = try checkedScenario(scenario, in: "../CheckFixtures/ConfiguredWideIntegerOutcomeFixtures.swift")
        let check = try #require(rendered.publicActionChecks.first)
        let name = check.bundle.root.name
        let lines = check.bundle.tla.split(separator: "\n").map(String.init)
        // The VIEW line counts each start, and every sent state as one (see PublicAction.swift).
        try #require(lines.count == 17)
        #expect(Array(lines.prefix(5)) == ["---- MODULE \(name) ----", FormalStringEncoding.declaration,
            ConfiguredInt64Header.declaration, "EXTENDS \(rendered.tlaBundle.root.name), TLC", "VARIABLE \(name)Sent"])
        #expect(lines[5] == "\(name)Init ==")
        #expect(lines[6].hasPrefix("    /\\ TRUE /\\ committed = FALSE /\\ maximum = "))
        #expect(lines[7] == "    /\\ Init")
        #expect(lines[8] == "    /\\ \(name)Sent = FALSE")
        // Next steps only to the expected state; the outcome asks that the start enable that step.
        let target = "add /\\ (TRUE /\\ committed' = TRUE /\\ maximum' = "
        #expect(Array(lines[9...10]) == ["\(name)Next ==", "    /\\ ~\(name)Sent"])
        #expect(lines[11].hasPrefix("    /\\ \(target)"))
        #expect(lines[12] == "    /\\ \(name)Sent' = TRUE")
        #expect(lines[13].hasPrefix("\(check.invariant) == IF \(name)Sent THEN TRUE ELSE IF "))
        #expect(lines[13].contains(" THEN ENABLED (\(target)") && lines[13].hasSuffix(" ELSE FALSE"))
        #expect(lines[14].hasPrefix("\(name)View == IF \(name)Sent THEN <<TRUE>> ELSE <<FALSE, "))
        #expect(lines[15] == "\(check.postcondition) == TLCGet(\"stats\").distinct = 2")
        #expect(lines[16] == "====")
        #expect(check.bundle.tla.hasSuffix("====\n"))
        let constants = rendered.tlaBundle.cfg.split(separator: "\n").filter { $0.hasPrefix("CONSTANT ") }
        #expect(check.bundle.cfg == (["INIT \(name)Init", "NEXT \(name)Next"] + constants.map(String.init)
            + ["CHECK_DEADLOCK FALSE", "INVARIANT \(check.invariant)", "VIEW \(name)View", "POSTCONDITION \(check.postcondition)"]).joined(separator: "\n") + "\n")
    }

    @Test("an initial-failure probe is a wrapper module the frame writes, with a cfg from the configuration writer")
    func frameWritesInitialFailureProbe() throws {
        let scenario = try #require(ParameterizedRefinementCounter.scenarios().first)
        let rendered = try renderCorpusValidation(scenario)
        let probe = try #require(try rendered.initialEvaluationFailureBundle(capturingRecord: false))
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
        let events = "__SwiftTLAInitialFailureEvents"
        #expect(rendered.tlaBundle.tla.contains("\n\(events) == "))
        #expect(recording.tla == probe.tla
            .replacingOccurrences(of: "EXTENDS \(base)\n", with: "EXTENDS \(base), TLC\n")
            .replacingOccurrences(of: "ASSUME ~", with: "ASSUME PrintT(\(events)) /\\ ~"))
        let diagnostic = try #require(try rendered.initialEvaluationFailureBundle())
        #expect(diagnostic.tla == recording.tla && diagnostic.cfg == recording.cfg)
        try probe.validateDeclaredClosure()
        #expect(probe.cfg == (["INIT \(name)__ProbeInit", "NEXT \(name)__ProbeNext"] + constants.map(String.init)
            + ["CHECK_DEADLOCK FALSE"]).joined(separator: "\n") + "\n")
        #expect(recording.cfg == probe.cfg)
        try recording.validateDeclaredClosure()
    }
}
