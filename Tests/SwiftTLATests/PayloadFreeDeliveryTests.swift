import Foundation
@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing
import UpstreamParity

private enum Redirect {
    static var requested: LendingDesk.Desk.Action { .close }
}

struct PayloadFreeDeliveryTests {
    private static let wire = "Deliver(borrower.effects.request, to: desk, as: .requested)"
    private static let delivery = "deliver_borrower_request"
    private static let diagnostic = "Name a declared payload-free action of 'Desk.Action'."

    private func source(_ action: String) throws -> String {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("PairedMachineCheckingFixtures.swift")
        let fixture = try String(contentsOf: file, encoding: .utf8)
        let end = try #require(fixture.range(of: "\n/// THE SEEDED DEFECT:"))
        let lendingDesk = String(fixture[..<end.lowerBound])
        try #require(lendingDesk.components(separatedBy: Self.wire).count == 2)
        return lendingDesk.replacingOccurrences(of: Self.wire, with: "Deliver(borrower.effects.request, to: desk, as: \(action))") + """


        enum Redirect {
            static var requested: LendingDesk.Desk.Action { .close }
            enum Action { static var requested: LendingDesk.Desk.Action { .close } }
        }
        """
    }

    private func statements(_ spec: TLASpec) throws -> [AlgorithmStatementModel] {
        try #require(spec.sourceAtomicSteps.first { $0.model.label.name == Self.delivery }).model.statements
    }

    @Test("The Swift builder uses the value of an action expression and authored wires need a declared action case")
    func computedActionIsRejectedBySourceCompiler() throws {
        let literal = try CompiledModel(source: source(".requested"), declarationNamed: "LendingDesk").parsedSpecification
        let close = try CompiledModel(source: source(".close"), declarationNamed: "LendingDesk").parsedSpecification
        let requestedStatements = try statements(literal)
        let closeStatements = try statements(close)
        try #require(requestedStatements != closeStatements)
        #expect(try statements(LendingDesk.spec) == requestedStatements)

        // Call the Swift builder directly to observe the action value supplied by Swift overload resolution.
        let built = TLASpec(_pair: "LendingDesk", LendingDesk.Desk.self, LendingDesk.Borrower.self,
            roles: ("desk", "borrower"), models: (LendingDesk.Desk.spec, LendingDesk.Borrower.spec), capacity: 2) { desk, borrower, _ in
            Deliver(borrower.effects.request, to: desk, as: Redirect.requested)
            Deliver(desk.effects.recall, to: borrower, as: .giveBack, unaccepted: .discard)
        }
        try #require(built.diagnostics.isEmpty)
        #expect(try statements(built) == closeStatements)

        for action in ["Redirect.requested", "Redirect.Action.requested"] {
            do {
                let computed = try CompiledModel(source: source(action), declarationNamed: "LendingDesk").parsedSpecification
                let selectedRequested = try statements(computed) == requestedStatements
                Issue.record("Expected rejection of \(action). The source selects .requested: \(selectedRequested)")
            } catch let error as SourceParseDiagnostic {
                #expect(error.source == action)
                #expect(error.message == Self.diagnostic)
                #expect(error.replacementExpression == nil)
            }
        }
    }

    @Test("A contextual or receiver-qualified case names the same delivery body", arguments: ["Desk.Action.requested",
        "LendingDesk.Desk.Action.requested", "Self.Desk.Action.requested"])
    func sourceQualifiedCase(_ action: String) throws {
        let qualified = try CompiledModel(source: source(action), declarationNamed: "LendingDesk").parsedSpecification
        #expect(try statements(qualified) == statements(LendingDesk.spec))
    }

    @Test("An external client sees the correct handler's distinct state and effects", arguments: [".requested", "Desk.Action.requested", ".close"])
    func externalClientDelivery(_ action: String) throws {
        let closes = action == ".close"
        let result = try runExternalGeneratedConsumer(files: [("LendingDesk.swift", source(action)), ("Check.swift", Self.client(closes))])
        #expect(result.status == 0, "\(result.output)")
    }

    @Test("A renamed registered action enum accepts both its own name and the generated Action alias",
          arguments: ["Desk.Step.requested", "Desk.Action.requested"])
    func externalClientDeliveryThroughRenamedAction(_ action: String) throws {
        let authored = try source(action)
        let modelStart = try #require(authored.range(of: "    enum Desk {")).lowerBound
        let modelEnd = try #require(authored.range(of: "    enum Borrower {")).lowerBound
        let desk = authored[modelStart..<modelEnd]
            .replacingOccurrences(of: "enum Action:", with: "enum Step:")
            .replacingOccurrences(of: "actions: Action.self", with: "actions: Step.self")
            .replacingOccurrences(of: "Do(Action.", with: "Do(Step.")
        let renamed = authored.replacingCharacters(in: modelStart..<modelEnd, with: desk)
        let read = try CompiledModel(source: renamed, declarationNamed: "LendingDesk").parsedSpecification
        #expect(try statements(read) == statements(LendingDesk.spec))
        let result = try runExternalGeneratedConsumer(files: [("LendingDesk.swift", renamed), ("Check.swift", Self.client(false))])
        #expect(result.status == 0, "\(result.output)")
    }

    @Test("The real model macro diagnoses a computed payload-free reference at the wire")
    func externalClientRejectsComputedAction() throws {
        let result = try runExternalGeneratedConsumer(files: [("LendingDesk.swift", source("Redirect.requested")),
                                                             ("Check.swift", Self.client(false))])
        try #require(result.status != 0, "\(result.output)")
        #expect(result.output.contains(Self.diagnostic), "\(result.output)")
        #expect(result.output.contains("as: Redirect.requested"), "\(result.output)")
    }

    private static func client(_ closes: Bool) -> String {
        """
        import SwiftTLA

        @MainActor final class Calls: BorrowerEffects {
            var events: [String] = []
            func request() { events.append("borrower.request") }
            func dropOff() { events.append("borrower.dropOff") }
        }

        @main struct Check {
            @MainActor static func main() throws {
                let calls = Calls()
                let session = try LendingDesk.Machine.makeMachine().connect { _ in
                    (desk: { command in calls.events.append("desk.\\(command)") }, borrower: calls)
                }
                try session.send(.desk(.open))
                precondition(calls.events.isEmpty)
                try session.send(.borrower(.request))
                precondition(session.machine.state.desk.phase == \(closes ? ".closed" : ".open"))
                precondition(session.machine.state.borrower.phase == \(closes ? ".idle" : ".waiting"))
                precondition(calls.events == \(closes ? #"["desk.notice", "borrower.dropOff"]"# : #"["desk.lend"]"#))
            }
        }
        """
    }

    @Test("Pinned TLC distinguishes lending from closing on the generated delivery", .enabled(if: pinnedTLCIsInstalled),
          arguments: [false, true])
    func formalReceiver(_ closes: Bool) throws {
        let rendered = try CompiledModel(source: source(closes ? ".close" : ".requested"), declarationNamed: "LendingDesk").render()
        let bundle = try rendered.tlaBundle(checking: ["NoQueueOverfill", "NoUnacceptedMessage"], checkDeadlock: false)
        try #require(!bundle.usesConfiguredInt64)
        guard case let .compiled(_, _, imports) = bundle.provenance else {
            Issue.record("Expected the compiler's declared import edges")
            return
        }
        let probe = "LoanWireProbe"
        let module = #"""
            ---- MODULE \#(probe) ----
            EXTENDS \#(bundle.root.name), Sequences, TLC
            ProbeNext == (borrowerPhase = "idle" /\ desk_open)
                      \/ (deskPhase = "open" /\ borrower_request)
                      \/ deliver_borrower_request
            ExpectedRequestDelivery ==
                /\ deskOutbox = <<>>
                /\ IF borrowerPhase = "waiting" /\ borrowerOutbox = <<>>
                   THEN /\ deskPhase = "open"
                        /\ IF Len(requestedEffects) = 1 THEN requestedEffects[1][1] = "desk.lend()" ELSE FALSE
                   ELSE requestedEffects = <<>>
            ExpectedStates == TLCGet("stats").distinct = 4
            ====
            """#
        let cfg = """
            INIT Init
            NEXT ProbeNext
            CHECK_DEADLOCK FALSE
            INVARIANT NoQueueOverfill NoUnacceptedMessage ExpectedRequestDelivery
            POSTCONDITION ExpectedStates
            """
        let result = try pinnedTLCRun(modules: bundle.files.map { ($0.name, $0.tla) } + [(probe, module)], root: probe,
            cfg: cfg, id: closes ? "loan-wire-close" : "loan-wire-requested",
            dependencies: imports + [.init(importingModule: probe, importedModule: bundle.root.name, structuralPath: [])])
        if closes {
            try #require(result.outcome == .safetyViolation, "\(result.output)")
            #expect(result.output.contains("Invariant ExpectedRequestDelivery is violated"), "\(result.output)")
            let last = try #require(result.output.range(of: "\nState ", options: .backwards), "\(result.output)")
            let terminal = result.output[last.upperBound...]
            #expect(terminal.contains(Self.delivery))
            #expect(terminal.contains(#"deskPhase = "closed""#))
            #expect(terminal.contains(#""desk.notice()""#))
        } else {
            #expect(result.outcome == .completed, "\(result.output)")
        }
        let wire = closes ? "close" : "requested"
        print("Semantic probe · loan-wire-\(wire) · TLC=\(result.outcome)")
    }
}
