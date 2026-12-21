import Foundation
import SwiftTLAGateCore
import Testing

extension CheckedOutputTLCTests {
    /// Each row gives the entire state before its labeled action. The last row
    /// stutters forever. No extra intermediate write or empty turn is permitted.
    @Test func implicitRegionsAndNamedStepsHaveTheExpectedBoundaries() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("SwiftTLATests/Frontend/ImplicitTurnFixtures.swift")
        let result = Gate.check(source: try String(contentsOf: file, encoding: .utf8), file: file.path)
        func compare(_ name: String, _ rows: [(String, String)]) throws {
            let model = try #require(result.models.first { $0.name.swift == name }, "\(result.diagnostics)")
            var expected: Set<String> = [rows[0].0]
            for (index, row) in rows.enumerated() {
                let next = rows[min(index + 1, rows.count - 1)].0
                expected.insert("\(row.0) -\(row.1)-> \(next)")
            }
            let actual = try graph(model, count: rows.count)
            #expect(actual == expected, "\(name)")
        }

        for (name, action) in [("ImplicitSettlement", "processRegion_0"), ("NamedSettlement", "settle")] {
            try compare(name, [
                (#"count=3,observed=0,position="\#(action)""#, action),
                (#"count=8,observed=4,position="finished""#, "Terminating")
            ])
        }
        try compare("ImplicitReservation", [
            (#"answered=FALSE,position="processRegion_0",reserved=FALSE"#, "processRegion_0"),
            (#"answered=TRUE,position="finished",reserved=TRUE"#, "Terminating")
        ])
        try compare("ImplicitTransfer", [
            (#"amount=None,balance=10,done=FALSE,position="processRegion_2""#, "processRegion_2"),
            (#"amount=None,balance=7,done=FALSE,position="credit""#, "credit"),
            (#"amount=2,balance=8,done=FALSE,position="processRegion_0""#, "processRegion_0"),
            (#"amount=2,balance=10,done=TRUE,position="finished""#, "Terminating")
        ])
        try compare("ImplicitJoin", [
            (#"first=FALSE,go=None,position="decide",second=FALSE"#, "decide"),
            (#"first=FALSE,go=TRUE,position="named",second=FALSE"#, "named"),
            (#"first=FALSE,go=TRUE,position="processRegion_1",second=FALSE"#, "processRegion_1"),
            (#"first=TRUE,go=TRUE,position="finished",second=TRUE"#, "Terminating")
        ])
        try compare("ImplicitGuard", [
            (#"accepted=None,count=0,position="decide""#, "decide"),
            (#"accepted=TRUE,count=0,position="processRegion_0""#, "processRegion_0"),
            (#"accepted=TRUE,count=2,position="finished""#, "Terminating")
        ])
        try compare("ImplicitShadow", [
            (#"observed=0,position="processRegion_2",saved=99,saved_captured=None"#, "processRegion_2"),
            (#"observed=7,position="named",saved=99,saved_captured=7"#, "named"),
            (#"observed=7,position="processRegion_0",saved=99,saved_captured=7"#, "processRegion_0"),
            (#"observed=8,position="finished",saved=99,saved_captured=7"#, "Terminating")
        ])
    }
}

extension CheckedOutputTLCTests {
    @Test func zeroResultViolatesOnlyTheSelectedNegativeClaimAtCompletion() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("SwiftTLATests/Frontend/ImplicitTurnFixtures.swift")
        let result = Gate.check(source: try String(contentsOf: file, encoding: .utf8), file: file.path)
        let model = try #require(result.models.first { $0.name.swift == "ImplicitDecline" }, "\(result.diagnostics)")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (status, output, _) = try runTLC(model, in: directory)
        #expect(status != 0)
        #expect(output.contains("Invariant AlwaysPositive is violated"), "\(output)")
        #expect(output.contains("accepted = FALSE") && output.contains("score = 0") && output.contains("answered = TRUE"))
        #expect(!output.contains("score = 1\n"))
    }
}
