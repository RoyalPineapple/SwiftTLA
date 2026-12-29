import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct ProcessCopiesExportTests {
    static func shift(_ name: String, stalled: Bool = false, starter: Bool = false) throws -> Model {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CheckFixtures/ProcessCopiesFixtures.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        var input = stalled ? source.replacingOccurrences(of: "jobs > 0", with: "jobs > 1") : source
        try #require(!stalled || input != source)
        if starter {
            input += """

                @TLAModel struct Starter {
                    private(set) var ready = false
                    @Process private static func run() async throws {
                        try await begin()
                    }
                    @Step private mutating func begin() { ready = true }
                }
                """
            input = input.replacingOccurrences(of: "struct \(name) {", with: """
                struct \(name) {
                    @Owned private(set) var starter = Starter()
                """)
        }
        let result = Gate.check(source: input, file: file.path, copies: ["workers": 2])
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        return try #require(result.models.first { $0.name.swift == name })
    }

    @Test func eachCopyHasItsOwnFairTurns() throws {
        for name in ["OwnedShift", "LinkedShift"] {
            let model = try Self.shift(name)
            let worker = try #require(model.processes.first)
            #expect(worker.copy?.type == .identifier("ShiftWorker"))
            #expect(worker.linked == (name == "LinkedShift"))
            for step in worker.steps { #expect(model.actions[step].fairness == .weakEach) }
        }
    }
}

extension CheckedOutputTLCTests {
    @Test func unfinishedCopiesCanDeadlock() throws {
        for name in ["OwnedShift", "LinkedShift"] {
            let model = try ProcessCopiesExportTests.shift(name, stalled: true)
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: directory) }
            let (status, stdout, _) = try runTLC(model, in: directory)
            #expect(status != 0)
            #expect(stdout.contains("Deadlock reached"), "\(stdout)")
        }
        print("Semantic probe · stalled-process-copies · TLC=deadlock for blocked owned and linked workers")
    }

    @Test func singletonCompetesWithHire() throws {
        for (name, count) in [("OwnedShift", 36), ("LinkedShift", 100)] {
            let states = try graph(ProcessCopiesExportTests.shift(name, starter: true), count: count)
            let initial = try #require(states.first { !$0.contains("-> ") })
            let steps = states.filter { $0.hasPrefix(initial + " -") }
            #expect(steps.count == 3)
            #expect(steps.filter { $0.contains(" -starter_begin-> ") }.count == 1)
            #expect(steps.filter { $0.contains(" -hire-> ") }.count == 2)
        }
        print("Semantic probe · mixed-process-copies · TLC=owned singleton and both hires are offered at startup")
    }

    @Test func processCopies() throws {
        for (name, count, edges) in [("OwnedShift", 18, 36), ("LinkedShift", 50, 100)] {
            let states = try graph(ProcessCopiesExportTests.shift(name), count: count)
            #expect(states.count == edges + 1)
            // TLC prints record fields in intern order, which can differ between modules.
            let canonical = Set(states.map { line in
                line.replacing(#/\[(position\|->"[^"]+"),(jobs\|->\d+)\]/#) { match in
                    "[\(match.2),\(match.1)]"
                }
            })
            #expect(try canonical == composed(name, canonical))
        }
        print("Semantic probe · process-copies · TLC=18 owned states, 50 linked states, exact labeled edges for 2 ids")
    }
}
