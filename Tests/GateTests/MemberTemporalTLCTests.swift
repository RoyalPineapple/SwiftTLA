import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

extension CheckedOutputTLCTests {
    /// `MemberTemporalTests` expects the native checker to give the same verdicts and the same number of states.
    @Test(arguments: [("CallingTill", 28, nil), ("StuckTill", 17, "kitchen_everyTicketIsCalled")] as [(String, Int, String?)])
    func aLinkedMembersTemporalClaim(name: String, states: Int, violated: String?) throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CheckFixtures/MemberTemporalFixtures.swift")
        let result = Gate.check(source: try String(contentsOf: file, encoding: .utf8), file: file.path)
        let model = try #require(result.models.first { $0.name.swift == name }, "\(result.diagnostics)")
        #expect(try model.exported().tla.contains("kitchen_everyTicketIsCalled == \\A buzzer \\in 1..2 : []<>~("))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (status, log, _) = try runTLC(model, in: directory)
        #expect(log.contains(" \(states) distinct states found"), "\(log)")
        if let violated {
            #expect(log.contains("Temporal property \(violated) was violated."), "\(log)")
        } else {
            #expect(status == 0, "\(log)")
        }
    }
}

extension CheckedOutputTLCTests {
    @Test func aLinkedPumpKeepsAnEmptyStationBusy() throws {
        let file = CompositionShapeTLCTests.tests.appendingPathComponent("CheckFixtures/EveryInputLeadsToIdleFixtures.swift")
        let result = Gate.check(source: try String(contentsOf: file, encoding: .utf8), file: file.path)
        let model = try #require(result.models.first { $0.name.swift == "LinkedPumpStation" }, "\(result.diagnostics)")
        let checks = try model.exported().checks.selecting([TLAName("idleOnlyAtStart")!], checkDeadlock: true)
        try #require(checks.contains("INVARIANT idleOnlyAtStart\n"))
        let found = try graph(model, count: 5, configurationOverride: checks)
        #expect(found.count == 6)
        #expect(found.filter { $0.contains(" -begin-> ") }.count == 1)
        #expect(found.filter { $0.contains(" -pump_receive-> ") }.count == 1)
        #expect(found.filter { $0.contains(" -pump_stroke-> ") }.count == 3)
    }

    @Test func aMemberChecksItsOwnStepEvenWhenTheOutboxIsFull() throws {
        let file = CompositionShapeTLCTests.tests.appendingPathComponent("CompositionShapeTests/LeafRoomFixtures.swift")
        let result = Gate.check(source: try String(contentsOf: file, encoding: .utf8), file: file.path)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first { $0.name.swift == "LeafRoomListener" })
        let positive = try model.exported().checks.selecting(
            [TLAName("sender_ready")!, TLAName("sender_beforeStart")!], checkDeadlock: true)
        try #require(positive.contains("PROPERTY sender_ready\n") && positive.contains("PROPERTY sender_beforeStart\n"))

        // Asking whether publish is locally enabled must neither deliver a pulse nor add a step to Next.
        let found = try graph(model, count: 4, configurationOverride: positive) {
            CompositionShapeTLCTests.sortingRecordFields($0.value)
        }
        let initial = #"heard=FALSE,sender=[position|->"first",started|->FALSE],sender_inbox=<<>>,sender_outbox=<<>>"#
        let first = #"heard=FALSE,sender=[position|->"publish",started|->TRUE],sender_inbox=<<>>,sender_outbox=<<[pulse|-><<>>]>>"#
        let empty = #"heard=TRUE,sender=[position|->"publish",started|->TRUE],sender_inbox=<<>>,sender_outbox=<<>>"#
        let full = #"heard=TRUE,sender=[position|->"publish",started|->TRUE],sender_inbox=<<>>,sender_outbox=<<[pulse|-><<>>]>>"#
        #expect(found == [
            initial, "\(initial) -sender_first-> \(first)", "\(first) -receive-> \(empty)",
            "\(empty) -sender_publish-> \(full)", "\(full) -receive-> \(empty)",
        ])

        // The default export also asks whether the initial step becomes enabled again.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (status, log, _) = try runTLC(model, in: directory)
        #expect(status == 13 && log.contains("Temporal property sender_restarts was violated."), "\(log)")
        #expect(log.contains(" 4 distinct states found"), "\(log)")
    }

    @Test func aMemberChecksLocalArgumentsBeforeARequestArrives() throws {
        // With an empty inbox the local guard still accepts 1, refuses 2 and excludes 3 from the domain.
        let file = CompositionShapeTLCTests.tests.appendingPathComponent("SwiftTLATests/Frontend/EnabledActionPayloadFixtures.swift")
        let holder = """
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel
        struct MoveOwner {
            @Linked(capacity: 1) var worker = EnabledActionPayload()
            private(set) var sent = false

            @Action mutating func post() throws {
                try #when(!sent)
                try $worker.send(.move(step: 1))
                sent = true
            }
        }
        """
        let result = Gate.check(sources: [(file.path, try String(contentsOf: file, encoding: .utf8)), ("MoveOwner.swift", holder)])
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first { $0.name.swift == "MoveOwner" })
        let checks = try model.exported().checks.selecting([TLAName("worker_MoveAvailability")!], checkDeadlock: false)
        try #require(checks.contains("INVARIANT worker_MoveAvailability\n"))
        let found = try graph(model, count: 3, configurationOverride: checks)
        #expect(found.count == 3)
        #expect(found.contains { $0.contains(" -post-> ") })
        #expect(found.contains { $0.contains(" -worker_receive-> ") })
    }
}
