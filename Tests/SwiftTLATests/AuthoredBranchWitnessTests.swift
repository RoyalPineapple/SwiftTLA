import Foundation
import Testing

struct AuthoredBranchWitnessTests {
    @Test("equal native yields keep their own guard range before deduplication")
    func equalYields() throws {
        let client = try runExternalGeneratedConsumer(#"""
        import Foundation
        import SwiftTLA
        import SwiftTLAMacros
        // 🕰 — addresses below must index the original UTF-8 source.
        @TLAModel
        struct Duplicate {
            struct State { var value: Int }
            enum Step: String, CaseIterable, Sendable { case advance, Terminating }
            static var spec: TLASpec {
                #spec(State.self, actions: Step.self, initially: .init(value: 0...2)) { state in
                    Algorithm("advanceValue") {
                        Loop(Step.advance) {
                            Either {
                                When(state.value < 2) { state.value += 1 } // first
                                When(state.value < 2) { state.value += 1 } // second
                            }
                        }
                    }
                    Invariant("Safe") { state.value < 2 }
                }
            }
        }
        @main struct Client {
            static func main() throws {
                let start = try Duplicate.makeMachine(.init(value: 0))
                var context = CheckingContext(registers: try start.initialCheckingRegisters())
                context.startRecordingBranchYields()
                let successors = try start.successors(checking: &context)
                let yields = context.finishRecordingBranchYields()
                precondition(successors.count == 1 && successors[0].action == .advance)
                var sent = start
                try sent.send(.advance)
                precondition(sent.snapshot == successors[0].machine.snapshot && sent.state.value == 1)
                precondition(yields.map(\.retained) == [true, false])
                let origins = yields.compactMap { $0.arm.flatMap { Duplicate.authoredBranchLocations[$0] } }
                precondition(origins.count == 2 && origins[0] != origins[1])
                let lines = try String(contentsOfFile: #filePath, encoding: .utf8).components(separatedBy: "\n")
                for (index, source) in origins.enumerated() {
                    precondition(source.file == #filePath && source.line == source.endLine)
                    let line = lines[source.line - 1]
                    let bytes = Array(line.utf8)
                    precondition(String(decoding: bytes[(source.column - 1)..<(source.endColumn - 1)], as: UTF8.self) == "When(state.value < 2)")
                    precondition(line.hasSuffix(index == 0 ? "// first" : "// second"))
                }
                for initial in 0...2 {
                    let machine = try Duplicate.makeMachine(.init(value: initial))
                    let report = try machine.checkReport(properties: [.Safe], checkDeadlock: false, maximumStates: 10)
                    guard case .counterexample(let witness) = report.outcome else { fatalError(report.description) }
                    precondition(witness.trace.map { $0.state.state.value } == Array(initial...2))
                    precondition(witness.branch(at: 0) == nil)
                    for index in witness.trace.indices.dropFirst() { precondition(witness.branch(at: index) == origins[0]) }
                    let replayed = try machine.replay(witness)
                    precondition(replayed.state.value == 2)
                }
                print("distinct guard ranges, retained incoming edges, and replay verified")
            }
        }
        """#)
        try #require(client.status == 0, "\(client.output)")
        #expect(client.output.contains("distinct guard ranges, retained incoming edges, and replay verified"))
    }

    @Test("the README midnight mutation links to its build-time guard and moves with the source")
    func midnightMutation() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let clock = try String(contentsOf: root.appendingPathComponent(
            "Tests/Fixtures/GeneratedMachineDocumentation/Sources/GeneratedMachineDocumentation/READMEClockModel.swift"), encoding: .utf8)
        let reset = "state.hour.set(0)"
        try #require(clock.components(separatedBy: reset).count == 2)
        let broken = clock.replacingOccurrences(of: reset, with: "state.hour += 1")
            .replacingOccurrences(of: "ClockModel", with: "BrokenClock")
            .replacingOccurrences(of: "ClockChecks", with: "BrokenClockChecks")
        let midnight = "When(state.second == 59, state.minute == 59, state.hour == 23)"
        try #require(broken.components(separatedBy: midnight).count == 2)
        let moved = broken.replacingOccurrences(of: "BrokenClock", with: "MovedClock")
            .replacingOccurrences(of: midnight, with: "\n\n                        " + midnight)
        let client = try runExternalGeneratedConsumer([broken, moved, clock, #"""
        import SwiftTLANativeCompiler
        import Foundation
        @main struct Client {
            static func main() throws {
                let source = try String(contentsOfFile: #filePath, encoding: .utf8).components(separatedBy: "\n")
                func verify<M: StateMachine>(_ machine: M, property: M.Property) throws -> Int {
                    let report = try machine.checkReport(properties: [property], checkDeadlock: false, maximumStates: 10)
                    guard case .counterexample(let witness) = report.outcome, witness.trace.count == 2,
                          let location = witness.branch(at: 1) else { fatalError(report.description) }
                    precondition(source[location.line - 1].trimmingCharacters(in: .whitespaces).hasPrefix("When(state.second == 59, state.minute == 59, state.hour == 23)"))
                    precondition(location.file == #filePath && report.description.contains(location.description))
                    let replayed = try machine.replay(witness)
                    precondition(replayed.snapshot == witness.trace[1].state)
                    precondition(report.description.contains(".tick → hour: 24, minute: 0, second: 0"))
                    print(report)
                    return location.line
                }
                let broken = try BrokenClock.Machine.makeMachine(.init(hour: 23, minute: 59, second: 59))
                let moved = try MovedClock.Machine.makeMachine(.init(hour: 23, minute: 59, second: 59))
                let brokenBundle = try CompiledModel(contentsOf: URL(fileURLWithPath: #filePath), declarationNamed: "BrokenClock").render().tlaBundle
                let movedBundle = try CompiledModel(contentsOf: URL(fileURLWithPath: #filePath), declarationNamed: "MovedClock").render().tlaBundle
                precondition(brokenBundle.tla == movedBundle.tla && brokenBundle.cfg == movedBundle.cfg)
                let oldLine = try verify(broken, property: .validTime)
                let newLine = try verify(moved, property: .validTime)
                precondition(newLine > oldLine)
                let clock = try ClockModel.Machine.makeMachine(.init(hour: 23, minute: 59, second: 59))
                let report = try clock.checkReport(properties: [.validTime], checkDeadlock: false, maximumStates: 10)
                guard case .incomplete = report.outcome else { fatalError(report.description) }
                print(report)
            }
        }
        """#].joined(separator: "\n"), usingCompiler: true)
        try #require(client.status == 0, "\(client.output)")
        #expect(client.output.contains("COUNTEREXAMPLE"))
        #expect(client.output.contains("INCOMPLETE"))
    }
}
