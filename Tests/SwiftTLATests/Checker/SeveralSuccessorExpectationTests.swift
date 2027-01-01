@_spi(Checking) import SwiftTLA
import Foundation
import Testing
import UpstreamParity

/// An action with several next states meets an expected state when that state is one of them, natively and in the
/// exported TLA+ probe.
struct SeveralSuccessorExpectationTests {
    private typealias Machine = CoinToss

    private func request(expecting sides: [Int]) -> CheckRequest<Machine> {
        let start = Machine(side: 0)
        let expectations = sides.map {
            Machine.Expect("side\($0)", sending: .toss, from: start, toProduce: .init(side: $0))
        }
        return .init("Toss", checking: [], deadlock: nil, interactions: .init(expectations))
    }

    @Test("each state a #oneOf can produce passes, and a state it cannot produce fails, naming the successors")
    func expectsOneOfTheSuccessors() throws {
        let start = try Machine(configuredWith: .init())
        #expect(Set(try start.successors(for: .toss).map(\.side)) == [1, 2])
        var strict = start
        #expect(throws: GeneratedMachineError.ambiguousAction) { try strict._step(.toss) }

        let results = try request(expecting: [1, 2, 3]).checkPublicActions()
        #expect(results.map(\.name) == ["side1", "side2", "side3"])
        #expect(results.map(\.verdict) == [.passed, .passed, .failed])
        let impossible = try #require(results.last).detail
        #expect(impossible.contains("expected one of the successors to be CoinToss(side: 3)"), "\(impossible)")
        #expect(impossible.contains("observed the successors CoinToss(side: 1), CoinToss(side: 2)"), "\(impossible)")
    }

    @Test("a refusal is still expected with its reason, and a state cannot be expected from a refused send")
    func refusalKeepsItsReason() throws {
        let landed = Machine(side: 1)
        let refused = Machine.Expect("refused", sending: .rest, from: landed,
            toFailWith: .noMatchingSuccessor(reason: "The coin has not landed"))
        let wrongReason = Machine.Expect("wrongReason", sending: .rest, from: landed,
            toFailWith: .noMatchingSuccessor(reason: "side == 0 does not hold"))
        let state = Machine.Expect("state", sending: .rest, from: landed, toProduce: landed)
        let results = Machine.Expect._checkAll([refused, wrongReason, state]) { $0 }
        #expect(results.map(\.verdict) == [.passed, .failed, .failed])
        #expect(results[2].detail.contains("observed noMatchingSuccessor: The coin has not landed"), "\(results[2].detail)")
    }

    private func probes() throws -> [RenderedPublicActionCheck] {
        try checkedScenario(request(expecting: [1, 2, 3]), in: "SeveralSuccessorExpectationFixtures.swift").publicActionChecks
    }

    @Test("the exported probe steps only to the expected state and counts each start once")
    func exportedProbeAcceptsAnyReachedState() throws {
        let checks = try probes()
        #expect(checks.map(\.name) == ["side1", "side2", "side3"])
        for (check, side) in zip(checks, [1, 2, 3]) {
            let source = check.bundle.root.tla
            for file in check.bundle.files {
                Attachment.record(Array(file.tla.utf8), named: "\(check.name)-\(file.name).tla")
            }
            Attachment.record(Array(check.bundle.cfg.utf8), named: "\(check.name).cfg")
            #expect(source.contains("side' = \(side)"), "\(source)")
            #expect(check.bundle.cfg.contains("VIEW "), "\(check.bundle.cfg)")
            #expect(check.bundle.cfg.contains("POSTCONDITION \(check.postcondition)"))
        }
    }

    @Test("Pinned TLC accepts both tosses and rejects the impossible one", .enabled(if: pinnedTLCIsInstalled))
    func exportedProbeTLC() throws {
        let (tools, pin) = try pinnedTLCToolchain()
        for check in try probes() {
            let work = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: work) }
            let verdict = try GeneratedTLCOracle.publicActionVerdict(bundle: check.bundle, invariant: check.invariant,
                postcondition: check.postcondition, id: "toss-\(check.name)", maximumStates: 10, timeout: 60,
                tools: tools, pin: pin, work: work, retained: work.appendingPathComponent("observed"))
            #expect(verdict == (check.name == "side3" ? .violated : .satisfied), "\(check.name)")
        }
    }
}
