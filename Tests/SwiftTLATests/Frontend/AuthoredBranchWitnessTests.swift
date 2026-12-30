import Foundation
@_spi(Checking) import SwiftTLA
import Testing
import SwiftTLAExport

struct AuthoredBranchWitnessTests {
    @Test("Reports keep portable authored invariant locations that follow the source when it moves")
    func portableLocationsSurviveMovingTheBuildRoot() throws {
        let client = #"""
        import Foundation
        @_spi(Checking) import SwiftTLA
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
                let machine = try SameLine(configuredWith: .init())
                let report = try machine.checkReport(properties: [.Safe], checkDeadlock: false, maximumStates: 4)
                guard case .counterexample(let witness) = report.outcome, let rule = witness.invariantLocation(for: .Safe)
                else { fatalError(report.description) }
                guard let action = SameLine._actionLocations["choose"] else { fatalError("Missing action site") }
                precondition(action.fileID == #fileID)
                precondition(report.description.contains(rule.description))
                precondition(!report.description.contains(#filePath) && rule.fileID == #fileID)
                print(action.line, rule.line)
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
        let declarations = client.components(separatedBy: "\n")
        let action = try #require(declarations.firstIndex { $0.contains("@Action mutating func choose") })
        let invariant = try #require(declarations.firstIndex { $0.contains(#"@TLAName("Safe") @Invariant"#) })
        let original = [action + 1, invariant + 1]
        #expect(originalLines == original)
        #expect(relocatedLines == [original[0], original[1] + 2])
    }

    @Test("checking retains each yield while dispatch distinguishes complete snapshots")
    func equalYields() throws {
        let client = try runExternalGeneratedConsumer(#"""
        import Foundation
        @_spi(Checking) import SwiftTLA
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
                    let start = try Duplicate(validating: .init(value: 0, route: route))
                    var yields: [NativeBranchYield] = []
                    try start.visitOutcomes(for: nil) { outcome in
                        if case .step(let step) = outcome, let branch = step.branch { yields.append(branch) }
                        return true
                    }
                    let successors = try start.successors()
                    precondition(successors.allSatisfy { $0.action == .advance })
                    let selected = try start.successors(for: .advance)
                    precondition(Set(selected.map(\.snapshot)) == Set(successors.map(\.machine.snapshot)))

                    precondition(yields.count == (route == 1 ? 1 : 2))
                    let continuations = try successors.map { try $0.machine.enabledActions() }
                    precondition(continuations.filter { $0 == [.alternate] }.count == (route == 2 ? 1 : 0))
                    precondition(continuations.allSatisfy { $0 == [.alternate] || $0 == [.advance] })

                    var sent = start
                    if route == 2 {
                        precondition(yields.count == 2 && successors.count == 2 && selected.count == 2)
                        // Both arms write the same fields, but the process position is part of the model's identity.
                        precondition(selected.allSatisfy { $0.value == 1 && $0.route == route })
                        precondition(Set(selected.map(\.position)) == [.advance, .alternate])
                        precondition(selected[0].snapshot != selected[1].snapshot)
                        do {
                            try sent._step(.advance)
                            fatalError("Different hidden control states must be ambiguous")
                        } catch GeneratedMachineError.ambiguousAction {}
                        precondition(sent.snapshot == start.snapshot)
                    } else {
                        precondition(yields.count == (route == 0 ? 2 : 1))
                        precondition(successors.count == 1)
                        try sent.step(.advance)
                        precondition(sent.snapshot == successors[0].machine.snapshot && sent.value == 1)
                    }
                }

                for initial in 0...2 {
                    let machine = try Duplicate(validating: .init(value: initial, route: 0))
                    let report = try machine.checkReport(properties: [.Safe], checkDeadlock: false, maximumStates: 10)
                    guard case .counterexample(let witness) = report.outcome else { fatalError(report.description) }
                    precondition(witness.trace.map { $0.state.value } == Array(initial...2))
                }
                print("one yield, equal yields and distinct hidden destinations verified")
            }
        }
        """#)
        try #require(client.status == 0, "\(client.output)")
        #expect(client.output.contains("one yield, equal yields and distinct hidden destinations verified"))
    }

    @Test("The README midnight mutation attributes the failing invariant after relocation")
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
        let brokenBundle = try checkedModel(source: broken, declaration: "BrokenClock", file: "Clock.swift").exported()
        let movedBundle = try checkedModel(source: moved, declaration: "MovedClock", file: "Clock.swift").exported()
        #expect(brokenBundle.tla == movedBundle.tla)
        #expect(brokenBundle.configuration == movedBundle.configuration)
        let declarations = [broken, moved, clock].joined(separator: "\n")
        let client = try runExternalGeneratedConsumer([declarations, #"""
        import Foundation
        @_spi(Checking) import SwiftTLA
        @main struct Client {
            static func main() throws {
                func verify<M: StateMachine>(_ machine: M, property: M.Property) throws -> Int {
                    let report = try machine.checkReport(properties: [property], checkDeadlock: false, maximumStates: 10)
                    guard case .counterexample(let witness) = report.outcome, witness.trace.count == 2,
                          let location = witness.invariantLocation(for: property) else { fatalError(report.description) }
                    precondition(location.file == #filePath && location.fileID == #fileID)
                    precondition(report.description.contains(location.description) && !report.description.contains(#filePath))
                    precondition(report.description.contains(".tick → hour: 24, minute: 0, second: 0"))
                    print(report)
                    return location.line
                }
                let broken = try BrokenClock(validating: .init(hour: 23, minute: 59, second: 59))
                let moved = try MovedClock(validating: .init(hour: 23, minute: 59, second: 59))
                let oldLine = try verify(broken, property: .validTime)
                let newLine = try verify(moved, property: .validTime)
                print("locations", oldLine, newLine)
                let clock = try ClockModel(validating: .init(hour: 23, minute: 59, second: 59))
                let report = try clock.checkReport(properties: [.validTime], checkDeadlock: false, maximumStates: 10)
                guard case .incomplete = report.outcome else { fatalError(report.description) }
                print(report)
            }
        }
        """#].joined(separator: "\n"))
        try #require(client.status == 0, "\(client.output)")
        let lines = declarations.components(separatedBy: "\n")
        let sites = lines.indices.filter { lines[$0].trimmingCharacters(in: .whitespaces).hasPrefix(rule) }
        try #require(sites.count == 3)
        #expect(client.output.split(separator: "\n").contains("locations \(sites[0] + 1) \(sites[1] + 1)"))
        #expect(client.output.contains("COUNTEREXAMPLE"))
        #expect(client.output.contains("INCOMPLETE"))
    }
}
