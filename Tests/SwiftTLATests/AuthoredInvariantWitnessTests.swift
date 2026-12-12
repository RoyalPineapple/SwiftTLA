import Foundation
import SwiftTLA
import SwiftTLAMacros
import SwiftTLANativeCompiler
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
        let action = try #require(witness.trace.last?.action)
        #expect(action == .choose(selection: 2))
        #expect(try initial.formalCall(for: action) == FormalActionCall(name: "choose", arguments: [.int(2)]))

        let source = try String(contentsOfFile: #filePath, encoding: .utf8)
        let declaration = try #require(witness.invariantLocation(for: .Safe))
        #expect(witness.invariantLocation(for: .Nonnegative) == nil)
        #expect(try text(at: declaration, in: source) == #"Invariant("Safe", label: "Below two") { state.result < 2 }"#)
        let arm = try #require(witness.branch(at: 1))
        #expect(witness.branch(at: 0) == nil)
        #expect(try text(at: arm, in: source) == "When(selection == 2)")
    }

    @Test("Moving an invariant changes generated diagnostic coordinates while preserving its program and exports")
    func sourceMovePreservesMeaning() throws {
        let source = try String(contentsOfFile: #filePath, encoding: .utf8)
        let original = try CompiledModel(source: source, declarationNamed: "InvariantSourceModel", fileName: #filePath)
        let moved = try CompiledModel(source: "\n\n" + source, declarationNamed: "InvariantSourceModel", fileName: #filePath)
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

    private func text(at location: AuthoredBranchLocation, in source: String) throws -> String {
        #expect(location.file == #filePath)
        try #require(location.line == location.endLine)
        let lines = source.split(separator: "\n", omittingEmptySubsequences: false)
        try #require(lines.indices.contains(location.line - 1))
        let bytes = Array(lines[location.line - 1].utf8)
        let start = location.column - 1
        let end = location.endColumn - 1
        try #require(0 <= start && start < end && end <= bytes.count)
        return String(decoding: bytes[start..<end], as: UTF8.self)
    }
}

@TLAModel
private enum InvariantSourceModel {
    struct State {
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
