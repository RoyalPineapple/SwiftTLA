import Foundation
import UpstreamParity
@_spi(Checking) @testable import SwiftTLA
@testable import CheckFixtures
@testable import SwiftTLAEngineModels
import Testing

struct EmbeddedPositionTests {
    @Test("TLC witness replay reads the member record in the same layout as the exported graph")
    func replayEmbeddedPosition() throws {
        let start = try _CheckedSubject<WorkDesk>(configuredWith: .init())
        func replay(_ position: String) throws {
            let data = Data("""
            {"vars":["worker"],"counterexample":{"state":[[1,{"worker":{"jobs":0,"done":0,"position":"\(position)"}}]],"action":[]}}
            """.utf8)
            let exhaustive = try TLCTraceParser().replayCounterexample(data, initialMachines: [start],
                renderedActions: [], maximumStates: 4, checkingDeadlock: false)
            let sampled = try TLCTraceParser().replaySampledCounterexample(data, initialMachines: [start],
                renderedActions: [], maximumDepth: 1, checkingDeadlock: false)
            #expect(exhaustive.final.snapshot == start.snapshot)
            #expect(sampled.final.snapshot == start.snapshot)
        }
        try replay("start")
        #expect(throws: TLCTraceError.invalidState(0)) { try replay("finish") }
    }

    @Test func formalNamesFollowTheDeclaredRolesOnly() {
        let local = SystemFormalNames.stepName(role: "self", label: "judgeNext")
        let nested = SystemFormalNames.stepName(role: "loops", label: local)
        #expect(local == "judgeNext")
        #expect(nested == "loops_judgeNext")
        #expect(SystemFormalNames.stepName(role: "judge", label: nested) == "judge_loops_judgeNext")
        #expect(SystemFormalNames.stepName(role: "self", label: "self_finish") == "self_finish")
        #expect(SystemFormalNames.stepName(role: "splitter", label: "answer") == "splitter_answer")
        let claims = _CheckedSubject<SwiftTLAEngineModels.TemporalJudge>.formalPropertyNames.values
        #expect(claims.contains("loops_fairGroupsAreFair"))
        #expect(claims.contains("loops_finishes"))
    }

    @Test func onlyAnEmbeddedRecordMaterializesTheCheckedSingleSite() throws {
        let judge = try _CheckedSubject<SwiftTLAEngineModels.TemporalJudge>(configuredWith: .init())
        let root = try judge.exportedProjection(of: judge.snapshot)
        #expect(!root.entries.contains { $0.token.description == "position" })
        #expect(!root.entries.contains { $0.token.description == "requestedEffects" })
        guard case .record(let state) = try judge.exportedRecord(),
              case .record(let loops)? = state.value(named: "loops"),
              case .record(let splitter)? = loops.value(named: "splitter"),
              case .record(let paths)? = state.value(named: "paths") else {
            Issue.record("Missing owned search record")
            return
        }
        #expect(state.value(named: "position") == .string("advance"))
        #expect(loops.value(named: "position") == .string("judgeNext"))
        #expect(splitter.value(named: "position") == .string("takeRequest"))
        #expect(paths.value(named: "position") == .string("start"))
        #expect(paths.value(named: "pc") == nil)
    }

    @Test func aStoredCounterTracksTheMemberThroughCompletion() throws {
        var office = try _CheckedSubject<NestedOffice>(configuredWith: .init())
        func position(_ state: _CheckedSubject<NestedOffice>) throws -> TLAValue? {
            guard case .record(let root) = try state.exportedRecord(),
                  case .record(let desk)? = root.value(named: "desk"),
                  case .record(let worker)? = desk.value(named: "worker") else { return nil }
            #expect(worker.value(named: "pc") == nil)
            return worker.value(named: "position")
        }
        #expect(try position(office) == .string("start"))
        _ = try office.send(.post)
        #expect(try position(office) == .string("Done"))
    }
}
