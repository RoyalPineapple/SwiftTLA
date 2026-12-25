import Foundation
import SwiftTLAGateCore
import Testing

extension CheckedOutputTLCTests {
    /// TLC's states and steps for each model with services. The Swift checker draws a service's outcomes from the
    /// runtime, and the export from the step the gate writes; `ServiceGraphTests` in Tests/TestingTests holds the Swift
    /// checker to the same counts.
    @Test func modelsWithServicesHaveTheStatesTLCFinds() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CheckFixtures")
        let expected: [(String, file: String, states: Int, edges: Int)] = [
            ("ServicePayment", "ServiceCallFixtures.swift", 11, 14),
            ("ServiceLock", "ServiceCallFixtures.swift", 4, 4),
            ("FailingPayment", "ServiceThrowsFixtures.swift", 12, 16),
            ("FailingRefund", "ServiceThrowsFixtures.swift", 43, 78),
            ("LibraryVisit", "ServiceCallFixtures.swift", 7, 10),
        ]
        for (name, fileName, states, edges) in expected {
            let file = folder.appendingPathComponent(fileName)
            let result = Gate.check(source: try String(contentsOf: file, encoding: .utf8), file: file.path)
            let model = try #require(result.models.first { $0.name.swift == name }, "\(result.diagnostics)")
            let found = try graph(model, count: states)
            // TLC's `Terminating` step at a finished state is the Swift checker's stutter there, so it counts.
            // A state is written without spaces, and a step as `source -action-> target`.
            #expect(found.filter { $0.contains(" ") }.count == edges, "\(name)")
        }
    }

    /// A request's arguments are part of the step: an argument that traps in Swift fails the export's definedness
    /// check in TLC at the same state. `ServiceCallTests.trappingArgument` holds the Swift checker to the same crash.
    @Test func aRequestArgumentThatTrapsFailsInTLC() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CheckFixtures/ServiceCallFixtures.swift")
        let result = Gate.check(source: try String(contentsOf: file, encoding: .utf8), file: file.path)
        let model = try #require(result.models.first { $0.name.swift == "TrappingRequestArgument" }, "\(result.diagnostics)")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (status, stdout, _) = try runTLC(model, in: directory)
        #expect(status != 0, "\(stdout)")
        #expect(stdout.contains("Invariant visit_defined is violated"), "\(stdout)")
        #expect(stdout.contains("visits = 1"), "\(stdout)")
    }
}
