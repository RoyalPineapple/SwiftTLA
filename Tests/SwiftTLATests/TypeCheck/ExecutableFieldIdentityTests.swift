import Foundation
import SwiftSyntax
import SwiftTLA
import Testing
import UpstreamParity
@testable import SwiftTLACompiler

struct ExecutableFieldIdentityTests {
    private typealias Source = ExecutableFieldIdentityFixtures

    @Test("The live macro's send and successors copy the selected write")
    func externalClient() throws {
        let run = try runExternalGeneratedConsumer(files: [("Model.swift", Source.model), ("Client.swift", Source.client)])
        try #require(run.status == 0, "\(run.output)")
        #expect(run.output.split(whereSeparator: \.isNewline).map(String.init) == [
            "entry 0 copied 1",
            "entry 8 copied 9"
        ])
    }

    @Test("The counter's checked successor and its step keep the read-only input")
    func restrictedWriteSharedPublisher() throws {
        let baseline = try runExternalGeneratedConsumer(files: [("Model.swift", Source.counter), ("Client.swift", Source.counterFrameClient)])
        try #require(baseline.status == 0, "\(baseline.output)")
        #expect(baseline.output.contains("counter frame preserved"), "\(baseline.output)")
    }

    // The machine runs the author's compiled methods, so a same-module overload changes it too. The attached macro
    // cannot see an extension in another file; the whole-file reader rejects one in the model's file.
    @Test("The three Set models keep authored outcomes under constrained Int and Bool extensions",
          arguments: [false])
    func externalCollectionClients(hostile: Bool) throws {
        let run = try runExternalGeneratedConsumer(files: [
            ("Counter.swift", Source.counter), ("Reordered.swift", Source.reordered), ("FlagSet.swift", Source.flagSet),
            ("Overloads.swift", hostile ? CompileAssumptionFixtures.overloads : ""), ("Client.swift", Source.collectionClient)
        ])
        try #require(run.status == 0, "\(run.output)")
        #expect(run.output.split(whereSeparator: \.isNewline).map(String.init) == [
            hostile ? "host [0, 11] false" : "host [0, 1] true",
            "Counter, Reordered and FlagSet matched their authored states"
        ])
    }

    @Test("TLC follows the fixed authored binder and distinguishes the same-type substitution when values differ",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredTwinIdentity() throws {
        let model = try CompiledModel(source: Source.model, declarationNamed: Source.modelName)
        let rendered = try model.render()
        let root = rendered.tlaBundle.root.tla
        let wrongWriter = try replaceFormalWriter(in: root, rendered: rendered)

        let original = try runProbe(model: model, rendered: rendered, root: root, initialSeconds: [0, 8],
            id: "field-identity-twins")
        try #require(original.outcome == .completed, "\(original.output)")
        print("Semantic probe · field-identity-twins · TLC=two starts, two labeled copies and first overflow")

        let equal = try runProbe(model: model, rendered: rendered, root: wrongWriter, initialSeconds: [0],
            id: "field-identity-equal-wrong-writer")
        try #require(equal.outcome == .completed, "\(equal.output)")
        print("Semantic probe · field-identity-equal-wrong-writer · TLC=equal values conceal the wrong writer")

        let different = try runProbe(model: model, rendered: rendered, root: wrongWriter, initialSeconds: [8],
            id: "field-identity-distinct-wrong-writer")
        try #require(different.outcome == .safetyViolation, "\(different.output)")
        try #require(different.output.contains("Invariant ExpectedTwins is violated"), "\(different.output)")
        print("Semantic probe · field-identity-distinct-wrong-writer · TLC=safetyViolation")
    }

    @Test("Pinned TLC observes the authored collection member and each complete result",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredCollectionIdentity() throws {
        for fixture in CollectionFixture.allCases {
            let rendered = try CompiledModel(source: fixture.source, declarationNamed: fixture.modelName).render()
            let bundle = rendered.tlaBundle
            #expect(throws: SourceParseDiagnostic.self) {
                try CompiledModel(source: fixture.source + "\n\n" + CompileAssumptionFixtures.overloads,
                    declarationNamed: fixture.modelName)
            }

            func number(_ integer: Int) -> String {
                bundle.usesConfiguredInt64 ? ConfiguredInt64.literal(integer) : String(integer)
            }

            let tick = try action("tick", in: rendered).emittedInvocationName
            let name = "FieldIdentityCollectionProbe"
            let probe = #"""
                ---- MODULE \#(name) ----
                EXTENDS \#(bundle.root.name), TLC
                VARIABLE sent
                ProbeInit == Init /\ sent = FALSE
                ProbeNext == ~sent /\ \#(tick) /\ sent' = TRUE
                ExpectedInsertion ==
                    /\ ready = (~sent)
                    /\ (IF sent THEN \#(fixture.fields(sent: true, number: number))
                                 ELSE \#(fixture.fields(sent: false, number: number)))
                ExpectedStates == TLCGet("stats").distinct = 2
                ====
                """#
            let cfg = """
                INIT ProbeInit
                NEXT ProbeNext
                CHECK_DEADLOCK FALSE
                INVARIANT ExpectedInsertion
                POSTCONDITION ExpectedStates
                """
            let result = try runProbe(bundle: bundle, root: bundle.root.tla, name: name, probe: probe, cfg: cfg, id: fixture.id)
            try #require(result.outcome == .completed, "\(result.output)")
            print("Semantic probe · \(fixture.id) · TLC=one start and one labeled insertion")
            if case .counter = fixture {
                let body = try formalActionBody(tick, in: bundle.root.tla)
                let unchanged = body.matches(of: #/\bUNCHANGED spare\b/#)
                try #require(unchanged.count == 1)
                var corrupted = bundle.root.tla
                corrupted.replaceSubrange(unchanged[0].range, with: "spare' = \(number(1))")
                let rejected = try runProbe(bundle: bundle, root: corrupted, name: name, probe: probe, cfg: cfg,
                                            id: "field-identity-read-only-write")
                try #require(rejected.outcome == .safetyViolation, "\(rejected.output)")
                #expect(rejected.output.contains("Invariant ExpectedInsertion is violated"), "\(rejected.output)")
                print("Semantic probe · field-identity-read-only-write · TLC=changing the preserved input violates the authored frame")
            }
        }
    }

    private enum CollectionFixture: String, CaseIterable {
        case counter, reordered, flagSet = "flag-set"

        var id: String { "field-identity-\(rawValue)" }

        var modelName: String {
            switch self {
            case .counter: "FieldIdentityCounter"
            case .reordered: "FieldIdentityReordered"
            case .flagSet: "FieldIdentityFlagSet"
            }
        }

        var source: String {
            switch self {
            case .counter: Source.counter
            case .reordered: Source.reordered
            case .flagSet: Source.flagSet
            }
        }

        func fields(sent: Bool, number: (Int) -> String) -> String {
            switch self {
            case .counter:
                let members = sent ? "{\(number(0)), \(number(1))}" : "{\(number(0))}"
                return #"count = \#(number(sent ? 1 : 0)) /\ spare = \#(number(47)) /\ previous = \#(number(sent ? 47 : 0)) /\ seen = \#(members)"#
            case .reordered:
                return #"count = \#(number(sent ? 2 : 0)) /\ spare = \#(number(2)) /\ seen = {\#(number(0))}"#
            case .flagSet:
                return #"~decoy /\ flags = \#(sent ? "{FALSE, TRUE}" : "{FALSE}")"#
            }
        }
    }

    func action(_ name: String, in rendered: RenderedSpecification) throws -> RenderedAction {
        try #require(rendered.actions.first { $0.sourceName == name && $0.arguments.isEmpty })
    }

    private func formalActionBody(_ name: String, in source: String) throws -> Substring {
        let header = try #require(source.range(of: "\n\(name) =="))
        let afterHeader = source[header.upperBound...]
        let declarationBoundary = #/\n(?:LOCAL )?[A-Za-z_][A-Za-z_0-9]*(?:\([^\r\n]*\))? ==/#
        let end = afterHeader.firstMatch(of: declarationBoundary)?.range.lowerBound ?? source.endIndex
        return source[header.upperBound..<end]
    }

    private func replaceFormalWriter(in source: String, rendered: RenderedSpecification) throws -> String {
        let action = try action("copyTwin", in: rendered)
        let body = try formalActionBody(action.emittedBaseName, in: source)

        func writtenBinding(_ field: String) throws -> Substring {
            let assignment = try Regex(#"\b"# + field + #"'\s*=\s*(__atomic_[A-Za-z_0-9]+)\b"#)
            let match = try #require(body.firstMatch(of: assignment))
            return try #require(match.output[1].substring)
        }

        let first = try writtenBinding("first")
        let second = try writtenBinding("second")
        let result = try writtenBinding("result")
        try #require(Set([first, second, result]).count == 3)
        let reads = #/\bLET\s+(__atomic_[A-Za-z_0-9]+)\s*==\s*(__atomic_[A-Za-z_0-9]+)\s+IN\b/#
        let operand = try #require(body.matches(of: reads).first { $0.1 == result }).2
        try #require(operand == second)
        var changed = source
        changed.replaceSubrange(operand.startIndex..<operand.endIndex, with: first)
        return changed
    }

    private func runProbe(
        model: CompiledModel, rendered: RenderedSpecification, root: String, initialSeconds: [Int], id: String
    ) throws -> (outcome: TLCExecutionOutcome, output: String) {
        let bundle = rendered.tlaBundle
        let copy = try action("copyTwin", in: rendered).emittedInvocationName
        let failure = try action("failure", in: rendered).emittedInvocationName
        let ordinal = try #require(model.program.behavior.actions.first { $0.declaration.name == "failure" }).id.ordinal
        let name = "ExecutableTwinsProbe"

        func number(_ integer: Int) -> String {
            bundle.usesConfiguredInt64 ? ConfiguredInt64.literal(integer) : String(integer)
        }

        let allowedSeconds = initialSeconds.map(number).joined(separator: ", ")
        let arrivals = initialSeconds.map { value in
            "startSecond = \(number(value)) /\\ second = \(number(value + 1)) /\\ result = \(number(value + 1))"
        }.map { "(\($0))" }.joined(separator: " \\/ ")
        let probe = #"""
            ---- MODULE \#(name) ----
            EXTENDS \#(bundle.root.name), TLC
            VARIABLES sent, startSecond
            ProbeInit == Init /\ sent = FALSE /\ startSecond = second /\ second \in {\#(allowedSeconds)}
            ProbeNext == ~sent /\ \#(copy) /\ sent' = TRUE /\ UNCHANGED startSecond
            ExpectedTwins ==
                /\ unread = \#(number(17))
                /\ ~decoy
                /\ ready = (~sent)
                /\ IF sent THEN first = \#(number(1)) /\ (\#(arrivals))
                      ELSE first = \#(number(0)) /\ result = \#(number(0)) /\ second = startSecond
            ExpectedOverflow ==
                /\ ~ENABLED \#(failure)
                /\ __SwiftTLAOverflowFailure\#(ordinal) = ready
                /\ (ready => /\ __SwiftTLAOverflowOperands\#(ordinal) = <<\#(number(Int.max)), \#(number(1))>>
                              /\ __SwiftTLAOverflowBefore\#(ordinal) = <<\#(number(19)), \#(number(Int.max))>>)
            ExpectedTotal == TLCGet("stats").distinct = \#(initialSeconds.count * 2)
            ====
            """#
        let cfg = """
            INIT ProbeInit
            NEXT ProbeNext
            CHECK_DEADLOCK FALSE
            INVARIANT ExpectedTwins
            INVARIANT ExpectedOverflow
            POSTCONDITION ExpectedTotal
            """
        return try runProbe(bundle: bundle, root: root, name: name, probe: probe, cfg: cfg, id: id)
    }

    func runProbe(
        bundle: TLAModuleBundle, root: String, name: String, probe: String, cfg: String, id: String
    ) throws -> (outcome: TLCExecutionOutcome, output: String) {
        guard case .compiled(_, _, let dependencies) = bundle.provenance else {
            throw ProbeError.missingCompilerDependencies
        }
        let modules = bundle.files.map { ($0.name, $0.name == bundle.root.name ? root : $0.tla) }
        return try pinnedTLCRun(modules: modules + [(name, probe)], root: name, cfg: cfg, id: id,
            dependencies: dependencies + [.init(importingModule: name, importedModule: bundle.root.name, structuralPath: [])])
    }

    private enum ProbeError: Error { case missingCompilerDependencies }
}


final class IdentityStepSites: SyntaxVisitor {
    var initializers: [String: ExprSyntax] = [:]
    var snapshotPublications: [ExprSyntax] = []
    var calls: [String: [FunctionCallExprSyntax]] = [:]
    var selfCalls: [String: [FunctionCallExprSyntax]] = [:]
    var localCalls: [String: [FunctionCallExprSyntax]] = [:]

    override func visit(_ node: PatternBindingSyntax) -> SyntaxVisitorContinueKind {
        if let name = node.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
           let value = node.initializer?.value {
            initializers[name] = value
        }
        return .visitChildren
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        if let member = node.calledExpression.as(MemberAccessExprSyntax.self) {
            if member.base?.trimmedDescription == "SwiftTLA" {
                calls[member.declName.baseName.text, default: []].append(node)
            } else if member.base?.trimmedDescription == "Self" {
                selfCalls[member.declName.baseName.text, default: []].append(node)
            }
        } else if let local = node.calledExpression.as(DeclReferenceExprSyntax.self) {
            localCalls[local.baseName.text, default: []].append(node)
        }
        if node.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text == "Snapshot",
           node.arguments.count == 1, let argument = node.arguments.first, argument.label?.text == "state",
           argument.expression.trimmedDescription == "_typedState" {
            snapshotPublications.append(argument.expression)
        }
        return .visitChildren
    }

    func operand(reading source: String, toProduce destination: String) -> ExprSyntax? {
        initializers[destination]?.as(FunctionCallExprSyntax.self)?.arguments
            .first { $0.expression.trimmedDescription == source }?.expression
    }

    func argument(in operation: String, spelling: String) -> ExprSyntax? {
        calls[operation]?.flatMap { $0.arguments.map(\.expression) }.first { $0.trimmedDescription == spelling }
    }

    func publication(_ name: String) -> FunctionCallExprSyntax? {
        calls["_nativePublishField"]?.first { $0.arguments.first?.expression.trimmedDescription == name }
    }

    func publishedOperand(_ name: String) -> ExprSyntax? {
        publication(name)?.arguments.first?.expression
    }
}
