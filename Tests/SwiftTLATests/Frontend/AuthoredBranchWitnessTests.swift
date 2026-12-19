import Foundation
import Testing

struct AuthoredBranchWitnessTests {
    @Test("Reports keep portable authored invariant locations that follow the source when it moves")
    func portableLocationsSurviveMovingTheBuildRoot() throws {
        let client = #"""
        import Foundation
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel
        struct SameLine {
            private(set) var result: Int = 0

            @Action mutating func choose(@In(1...2) value: Int) throws {
                let arm = try #oneOf(1...2)
                try #when(arm == value)
                /* 🧪 */ if arm == 1 { result = 1 } else { result = 2 }
            }

            @TLAName("Safe") @Invariant var safe: Bool { result < 2 }
        }

        @main struct Client {
            static func main() throws {
                let machine = try SameLine.Machine.makeMachine()
                let source = try String(contentsOfFile: #filePath, encoding: .utf8).components(separatedBy: "\n")
                let report = try machine.checkReport(properties: [.Safe], checkDeadlock: false, maximumStates: 4)
                guard case .counterexample(let witness) = report.outcome, let rule = witness.invariantLocation(for: .Safe)
                else { fatalError(report.description) }
                precondition(source[rule.line - 1].trimmingCharacters(in: .whitespaces).hasPrefix(#"@TLAName("Safe") @Invariant"#))
                precondition(report.description.contains(rule.description))
                precondition(!report.description.contains(#filePath) && rule.fileID == #fileID)
                print(rule.line)
                print(rule)
            }
        }
        """#
        let one = try runExternalGeneratedConsumer(client)
        let two = try runExternalGeneratedConsumer(client)
        try #require(one.status == 0, Comment(rawValue: one.output))
        try #require(two.status == 0, Comment(rawValue: two.output))
        #expect(one.output.contains("GeneratedConsumer/GeneratedConsumer.swift:"))
        #expect(one.output == two.output)
        let branch = "/* 🧪 */ if arm == 1"
        try #require(client.components(separatedBy: branch).count == 2)
        let relocated = try runExternalGeneratedConsumer(client.replacingOccurrences(of: branch, with: "\n\n        " + branch))
        try #require(relocated.status == 0, "\(relocated.output)")
        let originalLines = try #require(one.output.split(separator: "\n").first).split(separator: " ").compactMap { Int($0) }
        let relocatedLines = try #require(relocated.output.split(separator: "\n").first).split(separator: " ").compactMap { Int($0) }
        try #require(originalLines.count == 1)
        #expect(relocatedLines == originalLines.map { $0 + 2 })
    }

    @Test("checking retains each yield while dispatch distinguishes complete snapshots")
    func equalYields() throws {
        let client = try runExternalGeneratedConsumer(#"""
        import Foundation
        import SwiftTLA
        import SwiftTLAMacros
        @TLAModel
        struct Duplicate {
            private(set) var value: Int = #anyOf(0...2)
            private(set) var route: Int = #anyOf(0...2)

            @TLAName("advanceValue") @Process private static func process() async throws {
                while true {
                    if try await advance() {
                        try await alternate()
                    }
                }
            }

            @Step private mutating func advance() throws -> SwiftTLA.Progress<Bool> {
                try #when(value < 2)
                let arm = try #oneOf(1...2)
                if arm == 1 { // first
                    value += 1
                    return .completed(false)
                } else { // second
                    try #when(route != 1)
                    value += 1
                    return .completed(route == 2)
                }
            }

            @Step private func alternate() {}

            @TLAName("Safe") @Invariant var safe: Bool { value < 2 }
        }
        @main struct Client {
            static func main() throws {
                for route in 0...2 {
                    let start = try Duplicate.Machine.makeMachine(.init(value: 0, route: route))
                    var context = CheckingContext(registers: try start.initialCheckingRegisters())
                    context.startRecordingBranchYields()
                    let successors = try start.successors(checking: &context)
                    let yields = context.finishRecordingBranchYields()
                    precondition(successors.allSatisfy { $0.action == .advance })
                    let selected = try start.successors(for: .advance)
                    precondition(Set(selected.map(\.snapshot)) == Set(successors.map(\.machine.snapshot)))

                    precondition(yields.filter(\.retained).count == successors.count)
                    let continuations = try successors.map { try $0.machine.enabledActions() }
                    precondition(continuations.filter { $0 == [.alternate] }.count == (route == 2 ? 1 : 0))
                    precondition(continuations.allSatisfy { $0 == [.alternate] || $0 == [.advance] })

                    var sent = start
                    if route == 2 {
                        precondition(yields.map(\.retained) == [true, true] && successors.count == 2)
                        precondition(selected[0].state == selected[1].state && selected[0].state.value == 1)
                        precondition(selected[0].snapshot != selected[1].snapshot)
                        do {
                            try sent.step(.advance)
                            fatalError("Different hidden control states must be ambiguous")
                        } catch GeneratedMachineError.ambiguousAction {}
                        precondition(sent.snapshot == start.snapshot)
                    } else {
                        precondition(yields.map(\.retained) == (route == 0 ? [true, false] : [true]))
                        precondition(successors.count == 1)
                        try sent.step(.advance)
                        precondition(sent.snapshot == successors[0].machine.snapshot && sent.state.value == 1)
                    }
                }

                for initial in 0...2 {
                    let machine = try Duplicate.Machine.makeMachine(.init(value: initial, route: 0))
                    let report = try machine.checkReport(properties: [.Safe], checkDeadlock: false, maximumStates: 10)
                    guard case .counterexample(let witness) = report.outcome else { fatalError(report.description) }
                    precondition(witness.trace.map { $0.state.state.value } == Array(initial...2))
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

    @Test("The README midnight mutation preserves replay and attributes the failing invariant after relocation")
    func midnightMutation() throws {
        let root = packageRoot()
        let clock = try String(contentsOf: root.appendingPathComponent(
            "Tests/Fixtures/GeneratedMachineDocumentation/Sources/GeneratedMachineDocumentation/READMEClockModel.swift"), encoding: .utf8)
        let reset = "hour = hour == 23 ? 0 : hour + 1"
        try #require(clock.components(separatedBy: reset).count == 2)
        let broken = clock.replacingOccurrences(of: reset, with: "hour += 1")
            .replacingOccurrences(of: "ClockModel", with: "BrokenClock")
            .replacingOccurrences(of: "ClockChecks", with: "BrokenClockChecks")
        let rule = #"@Invariant var validTime"#
        try #require(broken.components(separatedBy: rule).count == 2)
        let moved = broken.replacingOccurrences(of: "BrokenClock", with: "MovedClock")
            .replacingOccurrences(of: rule, with: "\n\n    " + rule)
        let client = try runExternalGeneratedConsumer([broken, moved, clock, #"""
        import SwiftTLACompiler
        import Foundation
        @main struct Client {
            static func main() throws {
                let source = try String(contentsOfFile: #filePath, encoding: .utf8).components(separatedBy: "\n")
                func verify<M: StateMachine>(_ machine: M, property: M.Property) throws -> Int {
                    let report = try machine.checkReport(properties: [property], checkDeadlock: false, maximumStates: 10)
                    guard case .counterexample(let witness) = report.outcome, witness.trace.count == 2,
                          let location = witness.invariantLocation(for: property) else { fatalError(report.description) }
                    precondition(source[location.line - 1].trimmingCharacters(in: .whitespaces).hasPrefix(#"@Invariant var validTime"#))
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
