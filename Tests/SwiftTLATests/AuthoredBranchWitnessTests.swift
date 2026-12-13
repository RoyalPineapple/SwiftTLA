import Foundation
import Testing

struct AuthoredBranchWitnessTests {
    @Test("Reports keep portable authored locations and distinguish two arms on the same UTF-8 line")
    func portableLocationsSurviveMovingTheBuildRoot() throws {
        let client = #"""
        import Foundation
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel
        enum SameLine {
            struct State { var result: Int = 0 }
            enum Action: Hashable, Sendable { case choose(value: Int) }
            static let spec: TLASpec = #spec(State.self, actions: Action.self) { state in
                Do(Action.Label.choose, over: IntRange(1, through: 2)) { value in
                    Either { /* 🧪 */ When(value == 1) { state.result.set(1) }; When(value == 2) { state.result.set(2) } }
                }
                Invariant("Safe") { state.result < 2 }
            }
        }

        @main struct Client {
            static func main() throws {
                let machine = try SameLine.Machine.makeMachine()
                let arms = SameLine.Machine.authoredBranchLocations.values.sorted { $0.column < $1.column }
                precondition(arms.count == 2 && arms[0].line == arms[1].line && arms[0].column != arms[1].column)
                let source = try String(contentsOfFile: #filePath, encoding: .utf8).components(separatedBy: "\n")
                for (offset, origin) in arms.enumerated() {
                    precondition(origin.file == #filePath && origin.fileID == #fileID)
                    let line = Array(source[origin.line - 1].utf8)
                    let text = String(decoding: line[(origin.column - 1)..<(origin.endColumn - 1)], as: UTF8.self)
                    precondition(text == "When(value == \(offset + 1))")
                }
                let report = try machine.checkReport(properties: [.Safe], checkDeadlock: false, maximumStates: 4)
                guard case .counterexample(let witness) = report.outcome, let rule = witness.invariantLocation(for: .Safe)
                else { fatalError(report.description) }
                precondition(witness.branch(at: 1) == arms[1])
                precondition(report.description.contains(arms[1].description) && report.description.contains(rule.description))
                precondition(!report.description.contains(#filePath) && rule.fileID == #fileID)
                print(arms[0], arms[1], rule)
            }
        }
        """#
        let one = try runExternalGeneratedConsumer(client)
        let two = try runExternalGeneratedConsumer(client)
        try #require(one.status == 0, Comment(rawValue: one.output))
        try #require(two.status == 0, Comment(rawValue: two.output))
        #expect(one.output.contains("GeneratedConsumer/GeneratedConsumer.swift:"))
        #expect(one.output == two.output)
    }

    @Test("authored branch reports retain each yield while dispatch distinguishes complete snapshots")
    func equalYields() throws {
        let client = try runExternalGeneratedConsumer(#"""
        import Foundation
        import SwiftTLA
        import SwiftTLAMacros
        // 🕰 — addresses below must index the original UTF-8 source.
        @TLAModel
        struct Duplicate {
            struct State {
                var value: Int
                var route: Int
            }
            enum Step: String, CaseIterable, Sendable { case advance, alternate }
            static var spec: TLASpec {
                #spec(State.self, actions: Step.self, initially: .init(value: 0...2, route: 0...2)) { state in
                    Algorithm("advanceValue") {
                        Do(Step.advance) {
                            Either {
                                When(state.value < 2) { // first
                                    state.value += 1
                                    Goto(Step.advance)
                                }
                                When(state.value < 2) { // second
                                    Guard(state.route != 1)
                                    state.value += 1
                                    If(state.route == 2) { Goto(Step.alternate) } else: { Goto(Step.advance) }
                                }
                            }
                        }
                        Do(Step.alternate) { Goto(Step.advance) }
                    }
                    Invariant("Safe") { state.value < 2 }
                }
            }
        }
        @main struct Client {
            static func main() throws {
                let originsByRoute = try (0...2).map { route in
                    let start = try Duplicate.makeMachine(.init(value: 0, route: route))
                    var context = CheckingContext(registers: try start.initialCheckingRegisters())
                    context.startRecordingBranchYields()
                    let successors = try start.successors(checking: &context)
                    let yields = context.finishRecordingBranchYields()
                    precondition(successors.allSatisfy { $0.action == .advance })
                    let selected = try start.successors(for: .advance)
                    precondition(selected.map(\.snapshot) == successors.map(\.machine.snapshot))

                    var sent = start
                    if route == 2 {
                        precondition(yields.map(\.retained) == [true, true] && successors.count == 2)
                        precondition(selected[0].state == selected[1].state && selected[0].state.value == 1)
                        precondition(selected[0].snapshot != selected[1].snapshot)
                        let continuations = try selected.map { try $0.enabledActions() }
                        precondition(continuations == [[.advance], [.alternate]])
                        do {
                            try sent.send(.advance)
                            fatalError("Different hidden control states must be ambiguous")
                        } catch GeneratedMachineError.ambiguousAction {}
                        precondition(sent.snapshot == start.snapshot)
                    } else {
                        precondition(yields.map(\.retained) == (route == 0 ? [true, false] : [true]))
                        precondition(successors.count == 1)
                        try sent.send(.advance)
                        precondition(sent.snapshot == successors[0].machine.snapshot && sent.state.value == 1)
                    }
                    return yields.compactMap { $0.arm.flatMap { Duplicate.authoredBranchLocations[$0] } }
                }
                let origins = originsByRoute[0]
                precondition(origins.count == 2 && origins[0] != origins[1])
                precondition(originsByRoute[1] == [origins[0]] && originsByRoute[2] == origins)
                let lines = try String(contentsOfFile: #filePath, encoding: .utf8).components(separatedBy: "\n")
                for (index, source) in origins.enumerated() {
                    precondition(source.file == #filePath && source.line == source.endLine)
                    let line = lines[source.line - 1]
                    let bytes = Array(line.utf8)
                    precondition(String(decoding: bytes[(source.column - 1)..<(source.endColumn - 1)], as: UTF8.self) == "When(state.value < 2)")
                    precondition(line.hasSuffix(index == 0 ? "// first" : "// second"))
                }
                for initial in 0...2 {
                    let machine = try Duplicate.makeMachine(.init(value: initial, route: 0))
                    let report = try machine.checkReport(properties: [.Safe], checkDeadlock: false, maximumStates: 10)
                    guard case .counterexample(let witness) = report.outcome else { fatalError(report.description) }
                    precondition(witness.trace.map { $0.state.state.value } == Array(initial...2))
                    precondition(witness.branch(at: 0) == nil)
                    for index in witness.trace.indices.dropFirst() { precondition(witness.branch(at: index) == origins[0]) }
                    let replayed = try machine.replay(witness)
                    precondition(replayed.state.value == 2)
                }
                print("one yield, equal yields, distinct hidden destinations, and replay verified")
            }
        }
        """#)
        try #require(client.status == 0, "\(client.output)")
        #expect(client.output.contains("one yield, equal yields, distinct hidden destinations, and replay verified"))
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
                    precondition(location.file == #filePath && location.fileID == #fileID)
                    precondition(report.description.contains(location.description) && !report.description.contains(#filePath))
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
