import SwiftSyntax
import SwiftTLAExport
import enum SwiftTLAGateCore.Gate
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
        try safe.step(.choose(selection: 1))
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
        #expect(try text(at: declaration, in: source)
            == #"@TLAName("Safe") @TLAName(label: "Below two") @Invariant var safe: Bool { result < 2 }"#)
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
        try alternate.step(wrongArgument)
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
        func exported(_ text: String) throws -> ExportedModule {
            let declaration = try CompiledModel.sourceDeclaration(in: text, named: "InvariantSourceModel")
            let checked = Gate.check(declaration: try #require(declaration.as(StructDeclSyntax.self)))
            return try #require(checked.model).exported()
        }
        let originalBundle = try exported(source)
        let movedBundle = try exported("\n\n" + source)
        #expect(originalBundle.tla == movedBundle.tla)
        #expect(originalBundle.configuration == movedBundle.configuration)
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

/// Choosing 2 takes the `else` arm and breaks `Safe`; the witness locates both the claim and that arm.
@TLAModel
struct InvariantSourceModel {
    private(set) var result: Int = 0

    @Action mutating func choose(@In(1...2) selection: Int) {
        if selection == 1 { result = 1 } else { result = 2 }
    }

    @TLAName("Safe") @TLAName(label: "Below two") @Invariant var safe: Bool { result < 2 }
    @TLAName("Nonnegative") @Invariant var nonnegative: Bool { result >= 0 }
}
