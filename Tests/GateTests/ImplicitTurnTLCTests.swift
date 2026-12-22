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

        for (name, action) in [("ImplicitSettlement", "startRun"), ("NamedSettlement", "settle")] {
            try compare(name, [
                (#"count=3,observed=0,position="\#(action)""#, action),
                (#"count=8,observed=4,position="Done""#, "Terminating")
            ])
        }
        try compare("ImplicitReservation", [
            (#"answered=FALSE,position="startBuy",reserved=FALSE"#, "startBuy"),
            (#"answered=TRUE,position="Done",reserved=TRUE"#, "Terminating")
        ])
        try compare("ImplicitTransfer", [
            (#"amount=None,balance=10,done=FALSE,position="startTransfer""#, "startTransfer"),
            (#"amount=None,balance=7,done=FALSE,position="credit""#, "credit"),
            (#"amount=2,balance=8,done=FALSE,position="afterCredit""#, "afterCredit"),
            (#"amount=2,balance=10,done=TRUE,position="Done""#, "Terminating")
        ])
        try compare("ImplicitJoin", [
            (#"first=FALSE,go=None,position="decide",second=FALSE"#, "decide"),
            (#"first=FALSE,go=TRUE,position="named",second=FALSE"#, "named"),
            (#"first=FALSE,go=TRUE,position="afterNamed",second=FALSE"#, "afterNamed"),
            (#"first=TRUE,go=TRUE,position="Done",second=TRUE"#, "Terminating")
        ])
        try compare("ImplicitGuard", [
            (#"accepted=None,count=0,position="decide""#, "decide"),
            (#"accepted=TRUE,count=0,position="afterDecide""#, "afterDecide"),
            (#"accepted=TRUE,count=2,position="Done""#, "Terminating")
        ])
        // Testing the kept value takes no turn: each serve leads straight to the next one or to the end.
        try compare("KeptValueGuard", [
            (#"count=0,open=None,position="serve""#, "serve"),
            (#"count=1,open=TRUE,position="serve""#, "serve"),
            (#"count=2,open=FALSE,position="Done""#, "Terminating")
        ])
        try compare("ImplicitShadow", [
            (#"observed=0,position="startRun",saved=99,saved_captured=None"#, "startRun"),
            (#"observed=7,position="named",saved=99,saved_captured=7"#, "named"),
            (#"observed=7,position="afterNamed",saved=99,saved_captured=7"#, "afterNamed"),
            (#"observed=8,position="Done",saved=99,saved_captured=7"#, "Terminating")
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
