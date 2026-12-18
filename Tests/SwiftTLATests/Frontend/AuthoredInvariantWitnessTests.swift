import CompilerFixtures
import Foundation
@testable import SwiftTLA
import SwiftTLAMacros
@testable import SwiftTLACompiler
import Testing

struct AuthoredInvariantWitnessTests {
    @Test("An invariant witness identifies its declaration and the failing sibling arm with its argument")
    func locatesFailedInvariantAndReachedArm() throws {
        typealias Machine = InvariantSourceModel.Machine
        let initial = try Machine.makeMachine()
        var safe = initial
        try safe.send(.choose(selection: 1))
        #expect(safe.state.result == 1)

        let report = try initial.checkReport(properties: [.Safe, .Nonnegative], checkDeadlock: false, maximumStates: 4)
        guard case .counterexample(let witness) = report.outcome else {
            Issue.record("Expected an invariant counterexample")
            return
        }
        #expect(witness.violations == [.invariant(.Safe)])
        #expect(Machine.propertyDisplayNames[.Safe] == "Below two")
        #expect(witness.trace.map(\.state.state.result) == [0, 2])
        let action = try #require(witness.transitions.last?.action)
        #expect(action == .choose(selection: 2))
        #expect(try initial.formalCall(for: action) == FormalActionCall(name: "choose", arguments: [.int(2)]))

        let source = try String(contentsOfFile: #filePath, encoding: .utf8)
        let declaration = try #require(witness.invariantLocation(for: .Safe))
        #expect(declaration.fileID == #fileID)
        #expect(!report.description.contains(#filePath))
        #expect(witness.invariantLocation(for: .Nonnegative) == nil)
        #expect(try text(at: declaration, in: source) == #"Invariant("Safe", label: "Below two") { state.result < 2 }"#)
        let arm = try #require(witness.branch(at: 1))
        #expect(arm.fileID == declaration.fileID)
        #expect(witness.branch(at: 0) == nil)
        #expect(try text(at: arm, in: source) == "When(selection == 2)")
    }

    @Test("Replay rejects the right action label with a different enabled argument")
    func rejectsWrongReplayArgument() throws {
        typealias Machine = InvariantSourceModel.Machine
        let start = try Machine.makeMachine()
        let report = try start.checkReport(properties: [.Safe], checkDeadlock: false, maximumStates: 4)
        guard case .counterexample(let witness) = report.outcome else {
            Issue.record("Expected an invariant counterexample")
            return
        }
        try #require(witness.trace.map(\.action) == [nil, .choose(selection: 2)])
        let arrival = witness.trace[1].state
        try #require(try witness.replay(from: start).machine.snapshot == arrival)
        try #require(try start.replay(witness).snapshot == arrival)

        let wrongArgument = Machine.Action.choose(selection: 1)
        try #require(try start.isEnabled(wrongArgument))
        var alternate = start
        try alternate.send(wrongArgument)
        try #require(alternate.state.result == 1 && alternate.snapshot != arrival)

        var trace = witness.trace
        trace[1].action = wrongArgument
        let changed = SafetyCounterexample(violations: witness.violations, trace: trace,
            checking: witness.checking, admission: witness.admission, configurationSource: witness.configurationSource,
            branchIDs: witness.branchIDs, locations: witness.locations, branchEvidence: witness.branchEvidence)
        do {
            _ = try changed.replay(from: start)
            Issue.record("Expected public replay to reject the changed argument")
        } catch CounterexampleReplayError.snapshotMismatch(step: 1) {}
        do {
            _ = try start.replay(changed)
            Issue.record("Expected graph replay to reject the changed argument")
        } catch ExplorationError.replayMismatch(step: 1) {}
    }

    @Test("Moving an invariant changes generated diagnostic coordinates while preserving its program and exports")
    func sourceMovePreservesMeaning() throws {
        let source = try String(contentsOfFile: #filePath, encoding: .utf8)
        let original = try CompiledModel(fixtureSource: source, declarationNamed: "InvariantSourceModel", fileName: #filePath)
        let moved = try CompiledModel(fixtureSource: "\n\n" + source, declarationNamed: "InvariantSourceModel", fileName: #filePath)
        #expect(original.program.identity == moved.program.identity)
        let originalBundle = try original.render().tlaBundle
        let movedBundle = try moved.render().tlaBundle
        #expect(originalBundle.tla == movedBundle.tla)
        #expect(originalBundle.cfg == movedBundle.cfg)
        let range = try #require(InvariantSourceModel.Machine.authoredInvariantLocations[.Safe])
        let path = String(reflecting: range.file)
        let originalMembers = try original.nativeMembers().map(\.description).joined(separator: "\n")
        let movedMembers = try moved.nativeMembers().map(\.description).joined(separator: "\n")
        #expect(originalMembers.contains(".Safe: .init(file: \(path), line: \(range.line),"))
        #expect(movedMembers.contains(".Safe: .init(file: \(path), line: \(range.line + 2),"))
    }

    @Test("Tooling can distinguish modules explicitly while source-only reports omit the local path")
    func sourceOnlyFileIDs() throws {
        let source = try String(contentsOfFile: #filePath, encoding: .utf8)
        for (root, id) in [("/build/one", "Fixture/Model.swift"), ("/build/two", "Other/Model.swift")] {
            let path = root + "/Model.swift"
            let model = try CompiledModel(fixtureSource: source, declarationNamed: "InvariantSourceModel", fileName: path, fileID: id)
            let members = try model.nativeMembers().map(\.description).joined(separator: "\n")
            #expect(members.contains(".init(file: \(String(reflecting: path)),"))
            #expect(members.contains("fileID: \(String(reflecting: id))"))
        }
        let synthetic = try CompiledModel(fixtureSource: source, declarationNamed: "InvariantSourceModel")
        #expect(try synthetic.nativeMembers().map(\.description).joined().contains("fileID: \"InvariantSourceModel/<source>\""))

        let explicit = AuthoredBranchLocation(file: "/build/one/Model.swift", line: 5, column: 8,
            endLine: 5, endColumn: 14, fileID: "/build/two/Model.swift")
        #expect(explicit.file == "/build/one/Model.swift")
        #expect(explicit.description == "Model.swift:5:8")
    }

    @Test("the pair and each member contribute their own invariant coordinates to the checked interleaving")
    func locatesPairAndMemberInvariants() throws {
        typealias Pair = LendingDeskWithoutRecall
        typealias Machine = Pair.Interleaving
        let fixture = testSourceFile("PairedMachineCheckingFixtures.swift")
        let source = try String(contentsOf: fixture, encoding: .utf8)
        let module = #fileID.prefix { $0 != "/" }
        let fileID = "\(module)/\(fixture.lastPathComponent)"
        let original = try CompiledModel(source: source, declarationNamed: "LendingDeskWithoutRecall",
            fileName: fixture.path, fileID: fileID)
        let moved = try CompiledModel(source: "\n\n" + source, declarationNamed: "LendingDeskWithoutRecall",
            fileName: fixture.path, fileID: fileID)
        #expect(original.program.identity == moved.program.identity)

        let cases: [(Machine.Property, String, String)] = [
            (.HeldBookNeedsOpenDesk, "HeldBookNeedsOpenDesk", """
                Always("HeldBookNeedsOpenDesk") {
                            !link.isQuiet || borrower.state.phase == .idle || desk.state.phase == .open
                        }
                """),
            (.DeskHasKnownPhase, "DeskHasKnownPhase", #"Invariant("DeskHasKnownPhase") { desk.state.phase == .closed || desk.state.phase == .open }"#),
            (.desk_HasKnownPhase, "desk_HasKnownPhase", #"@TLAName("HasKnownPhase") @Invariant var knownPhase: Bool { phase == .closed || phase == .open }"#),
            (.borrower_HasKnownPhase, "borrower_HasKnownPhase",
                #"@TLAName("HasKnownPhase") @Invariant var knownPhase: Bool { phase == .idle || phase == .waiting || phase == .holding }"#)
        ]
        let locations = Machine.authoredInvariantLocations
        #expect(Set(locations.keys) == Set(cases.map(\.0)))
        let originalMembers = try original.nativeMembers().map(\.description).joined(separator: "\n")
        let movedMembers = try moved.nativeMembers().map(\.description).joined(separator: "\n")
        for (property, name, spelling) in cases {
            let range = try #require(locations[property])
            let excerpt = try text(at: range, in: source, file: fixture.path)
            #expect(excerpt == spelling)
            let file = String(reflecting: range.file)
            let columns = "column: \(range.column), endLine: "
            #expect(range.fileID == fileID)
            let end = "endColumn: \(range.endColumn), fileID: \(String(reflecting: fileID)))"
            #expect(originalMembers.contains(".\(name): .init(file: \(file), line: \(range.line), \(columns)\(range.endLine), \(end)"))
            #expect(movedMembers.contains(".\(name): .init(file: \(file), line: \(range.line + 2), \(columns)\(range.endLine + 2), \(end)"))
        }

        let report = try Pair.Machine.makeMachine().checkReport(
            properties: [.HeldBookNeedsOpenDesk], checkDeadlock: true, maximumStates: 10_000)
        guard case .counterexample(let witness) = report.outcome else {
            Issue.record("Expected the missing recall to violate the pair invariant")
            return
        }
        let range = try #require(locations[.HeldBookNeedsOpenDesk])
        #expect(witness.invariantLocation(for: .HeldBookNeedsOpenDesk) == range)
        #expect(report.description.contains("Authored invariant (at build): \(range)"))
    }

    private func text(at location: AuthoredBranchLocation, in source: String, file: String = #filePath) throws -> String {
        #expect(location.file == file)
        let lines = source.split(separator: "\n", omittingEmptySubsequences: false)
        let first = location.line - 1
        let last = location.endLine - 1
        try #require(lines.indices.contains(first) && lines.indices.contains(last) && first <= last)
        let bytes = Array(lines[first...last].joined(separator: "\n").utf8)
        let start = location.column - 1
        let end = lines[first..<last].reduce(location.endColumn - 1) { $0 + $1.utf8.count + 1 }
        try #require(0 <= start && start < end && end <= bytes.count)
        return String(decoding: bytes[start..<end], as: UTF8.self)
    }
}

@TLAModel(.fixture)
private enum InvariantSourceModel {
    @_FixtureState struct State {
        var result: Int = 0
    }

    enum Action: Hashable, Sendable {
        case choose(selection: Int)
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.Label.choose, over: Set<Int>([1, 2])) { selection in
                Either {
                    When(selection == 1) { state.result.set(1) }
                    When(selection == 2) { state.result.set(2) }
                }
            }
            Invariant("Safe", label: "Below two") { state.result < 2 }
            Invariant("Nonnegative") { state.result >= 0 }
        }
    }
}
