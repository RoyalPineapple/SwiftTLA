#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif
import Foundation
@testable import SwiftTLA
@testable import SwiftTLATesting
import Testing

private var linkedChildBenchmarkRequested: Bool {
    ProcessInfo.processInfo.environment["SWIFTTLA_LINKED_CHILD_BENCH"] == "1"
}

/// Time the actual #check child, including launch, capture, replay, publication and report decoding.
/// The serial control uses the same recovery entry point as a failed speculative attempt.
struct LinkedChildBenchmarkTests {
    private static func directory(_ pid: Int32) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("SwiftTLA-Fulfillment-\(pid)", isDirectory: true)
    }

    private static func check(_ recovering: Bool) -> Never {
        ReductionStorage.$overrideRoot.withValue(directory(getppid())) {
            _runCheckInChild(recovering: recovering, named: "BenchmarkFulfillmentRoot", claims: [], failing: [],
                             view: nil, fairness: nil, maximumStates: LinkedSearch.defaultMaximumStates) {
                try BenchmarkFulfillmentRoot.Machine.initialMachines(
                    configuration: .init(skuCount: 8, priorCandidates: Set(3...6)))
            }
        }
    }

    private func measure(_ phase: String) async throws -> SwiftTLATesting.CheckReport {
        let start = DispatchTime.now().uptimeNanoseconds
        let child: ExitTest.Result?
        if phase == "concrete" {
            child = await #expect(processExitsWith: .failure, observing: [\.standardOutputContent, \.standardErrorContent]) {
                LinkedChildBenchmarkTests.check(true)
            }
        } else {
            child = await #expect(processExitsWith: .failure, observing: [\.standardOutputContent, \.standardErrorContent]) {
                LinkedChildBenchmarkTests.check(false)
            }
        }
        let result = try #require(child)
        guard case .exitCode(CheckChildExit.reported.rawValue) = result.exitStatus else {
            Issue.record("Fulfillment child failed. \(String(decoding: result.standardErrorContent, as: UTF8.self))")
            throw CheckReportUnavailable(model: "BenchmarkFulfillmentRoot")
        }
        let report = try #require(ReportOutput.report(in: result.standardOutputContent))
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        let states = try #require(report.exploredKeys ?? report.distinctStates)
        let published = report.reduction?.handle != nil
        print("LINKED_CHILD phase=\(phase) ms=\(elapsed) root=\(states) published=\(published) bytes=\(report.reduction?.bytes ?? 0)")
        #expect(report.outcome == .held)
        #expect(report.claims["exclusiveReservation"] == .held)
        #expect(report.claims["allFulfilled"] == .reached)
        #expect(report.claims["contention"] == .reached)
        if phase == "concrete" {
            #expect(report.distinctStates != nil)
        } else {
            let role = try #require(report.linkedRoles?.first)
            #expect(role.states == 1_021 && role.classes == 256 && role.fallback == nil)
            #expect(role.reduction?.loaded == (phase == "warm"))
            #expect(report.replayedLinkedWitnesses == true)
            #expect(report.exploredKeys != nil)
        }
        return report
    }

    @Test("Check fulfillment in isolated concrete, cold and warm children", .enabled(if: linkedChildBenchmarkRequested))
    func checkFulfillment() async throws {
        let directory = Self.directory(getpid())
        try #require(!FileManager.default.fileExists(atPath: directory.path))
        defer { try? FileManager.default.removeItem(at: directory) }
        let concrete = try await measure("concrete")
        let cold = try await measure("cold")
        let warm = try await measure("warm")
        #expect(concrete.claims == cold.claims && cold.claims == warm.claims)
        #expect(cold.witnesses == warm.witnesses)
        #expect(cold.exploredKeys == warm.exploredKeys)
        let raw = try #require(concrete.distinctStates)
        let reduced = try #require(cold.exploredKeys)
        #expect(reduced < raw)
    }
}
