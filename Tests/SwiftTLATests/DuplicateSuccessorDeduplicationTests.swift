import Foundation
import SwiftParser
import SwiftSyntax
import SwiftTLA
import Testing
@testable import SwiftTLANativeCompiler

@Suite("Duplicate successors of one step")
struct DuplicateSuccessorDeduplicationTests {
    private typealias Model = DuplicateUnionSuccessorModel
    private typealias Slot = Model.Slot

    @Test("each distinct successor is visited once, in arm order, and every arm records whether it was kept")
    func duplicatesAreDroppedInOrder() throws {
        let start = try Model.Machine.makeMachine()
        let first: Slot = .first(Model.Mark(label: "a", weight: 1))
        let second: Slot = .first(Model.Mark(label: "b", weight: 2))
        let empty: Slot = .second(.none)
        let marks: FormalDictionary<Int, Slot> = [1: first, 2: second]
        var checking = CheckingContext(registers: try start.initialCheckingRegisters())
        checking.startRecordingBranchYields()
        var reached: [Model.State] = []
        #expect(try start.visitSuccessors(for: .pick, checking: &checking) {
            reached.append($0.state)
            return true
        })
        let yields = checking.finishRecordingBranchYields()
        // Arm 3 repeats arm 1 with the dictionary built in the other order; arm 5 repeats arm 2.
        #expect(yields.map { $0.retained } == [true, true, false, true, false])
        #expect(reached.count == 3)
        guard reached.count == 3 else { return }
        #expect(reached[0].slot.tlaValue == first.tlaValue && reached[0].marks.tlaValue == marks.tlaValue)
        #expect(reached[1].slot.tlaValue == second.tlaValue && reached[1].marks.isEmpty)
        #expect(reached[2].slot.tlaValue == empty.tlaValue && reached[2].marks.isEmpty)
    }

    @Test("a step with several candidates finds a repeated one by hash, not by scanning earlier candidates")
    func generatedDeduplicationIsHashBased() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("DuplicateSuccessorFixtures.swift")
        let file = Parser.parse(source: try String(contentsOf: fixture, encoding: .utf8))
        let declaration = try #require(file.statements.compactMap { $0.item.as(EnumDeclSyntax.self) }
            .first { $0.name.text == "DuplicateUnionSuccessorModel" })
        let model = try TLASpecVerifier.parseAndVerify(declaration)
        let source = try SwiftNativeCompiler.members(for: model).map(\.description).joined(separator: "\n")
        let visitor = try #require(source.components(separatedBy: "private static func _visitSuccessors").dropFirst().first {
            $0.contains("updates.applying(to: state)")
        })
        #expect(visitor.contains("var emitted = SwiftTLA._NativeMachineOperations.CandidateSet<Snapshot>()"))
        #expect(visitor.contains("let retained = emitted.insert(candidate).inserted"))
        #expect(!visitor.contains("emitted.contains"))
        #expect(!visitor.contains("emitted.append"))
    }
}
