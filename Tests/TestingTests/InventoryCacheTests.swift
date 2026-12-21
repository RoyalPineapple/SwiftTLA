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
import SwiftTLAMacros
import Testing

@TLAModel
struct ReserveOnlyCacheParent {
    @Linked var inventory = ReducedInventory(debugChangesReserve: false)
    @Owned private(set) var buyer = ReducedCheckout(inventory: \Self.$inventory)

    @Reachable var completed: Bool { buyer.answered && buyer.reserved }
}

@TLAModel
struct RemoveOnlyCacheParent {
    let debugChangesReserve: Bool
    @Linked var inventory: ReducedInventory
    @Owned private(set) var buyer = ReducedWarehouse(inventory: \Self.$inventory)

    init(debugChangesReserve: Bool) {
        self.debugChangesReserve = debugChangesReserve
        inventory = ReducedInventory(debugChangesReserve: debugChangesReserve)
    }

    @Reachable var completed: Bool { buyer.answered && buyer.removed }
}

struct InventoryCacheTests {
    private static func root(pid: Int32) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("SwiftTLA-InventoryCacheTests-\(pid)", isDirectory: true)
    }

    private static func distinctChild(observable: Bool) -> Never {
        SwiftTLATesting.ReductionStorage.$overrideRoot.withValue(root(pid: getppid())) {
            SwiftTLATesting._runCheckInChild(named: "DistinctInventoryAnalysisStore", claims: [], failing: [],
                                            view: nil, fairness: nil, maximumStates: 1_000_000) {
                try DistinctInventoryAnalysisStore.Machine.initialMachines(configuration: .init(rightDebugChangesReserve: observable))
            }
        }
    }

    private static func sharedChild() -> Never {
        SwiftTLATesting.ReductionStorage.$overrideRoot.withValue(root(pid: getppid())) {
            SwiftTLATesting._runCheckInChild(named: "ReducedInventoryStore",
                claims: ["noDoubleAllocation", "successRequiresAnswer", "exactlyOneAfterBothAnswers", "checkoutWins", "warehouseWins"],
                failing: [], view: nil, fairness: nil, maximumStates: 1_000_000) {
                try ReducedInventoryStore.Machine.initialMachines()
            }
        }
    }

    private static func reserveChild() -> Never {
        SwiftTLATesting.ReductionStorage.$overrideRoot.withValue(root(pid: getppid())) {
            SwiftTLATesting._runCheckInChild(named: "ReserveOnlyCacheParent", claims: [], failing: [],
                                            view: nil, fairness: nil, maximumStates: 1_000_000) {
                try ReserveOnlyCacheParent.Machine.initialMachines()
            }
        }
    }

    private static func removeChild(observable: Bool) -> Never {
        SwiftTLATesting.ReductionStorage.$overrideRoot.withValue(root(pid: getppid())) {
            SwiftTLATesting._runCheckInChild(named: "RemoveOnlyCacheParent", claims: [], failing: [],
                                            view: nil, fairness: nil, maximumStates: 1_000_000) {
                try RemoveOnlyCacheParent.Machine.initialMachines(configuration: .init(debugChangesReserve: observable))
            }
        }
    }

    private static func observableSharedChild() -> Never {
        SwiftTLATesting.ReductionStorage.$overrideRoot.withValue(root(pid: getppid())) {
            SwiftTLATesting._runCheckInChild(named: "ObservableInventoryStore",
                claims: ["bothWin", "checkoutWins", "warehouseWins"], failing: [],
                view: nil, fairness: nil, maximumStates: 1_000_000) {
                try ObservableInventoryStore.Machine.initialMachines()
            }
        }
    }

    private func report(_ result: ExitTest.Result?) throws -> SwiftTLATesting.CheckReport {
        let child = try #require(result)
        guard case .exitCode(CheckChildExit.reported.rawValue) = child.exitStatus else {
            Issue.record("The isolated checker failed. \(String(decoding: child.standardErrorContent, as: UTF8.self))")
            throw CheckReportUnavailable(model: "inventory cache")
        }
        let decoded = ReportOutput.report(in: child.standardOutputContent)
        return try #require(decoded)
    }

    private func distinct(_ observable: Bool) async throws -> SwiftTLATesting.CheckReport {
        if observable {
            let child = await #expect(processExitsWith: .failure, observing: [\.standardOutputContent, \.standardErrorContent]) {
                InventoryCacheTests.distinctChild(observable: true)
            }
            return try report(child)
        }
        let child = await #expect(processExitsWith: .failure, observing: [\.standardOutputContent, \.standardErrorContent]) {
            InventoryCacheTests.distinctChild(observable: false)
        }
        return try report(child)
    }

    private func shared() async throws -> SwiftTLATesting.CheckReport {
        let child = await #expect(processExitsWith: .failure, observing: [\.standardOutputContent, \.standardErrorContent]) {
            InventoryCacheTests.sharedChild()
        }
        return try report(child)
    }

    private func reserveOnly() async throws -> SwiftTLATesting.CheckReport {
        let child = await #expect(processExitsWith: .failure, observing: [\.standardOutputContent, \.standardErrorContent]) {
            InventoryCacheTests.reserveChild()
        }
        return try report(child)
    }

    private func removeOnly(_ observable: Bool) async throws -> SwiftTLATesting.CheckReport {
        if observable {
            let child = await #expect(processExitsWith: .failure, observing: [\.standardOutputContent, \.standardErrorContent]) {
                InventoryCacheTests.removeChild(observable: true)
            }
            return try report(child)
        }
        let child = await #expect(processExitsWith: .failure, observing: [\.standardOutputContent, \.standardErrorContent]) {
            InventoryCacheTests.removeChild(observable: false)
        }
        return try report(child)
    }

    private func observableShared() async throws -> SwiftTLATesting.CheckReport {
        let child = await #expect(processExitsWith: .failure, observing: [\.standardOutputContent, \.standardErrorContent]) {
            InventoryCacheTests.observableSharedChild()
        }
        return try report(child)
    }

    private func roles(_ report: SwiftTLATesting.CheckReport) throws -> [LinkedCheckScope] {
        let roles = try #require(report.linkedRoles)
        #expect(report.outcome == .held)
        if report.exploredKeys != nil { #expect(report.replayedLinkedWitnesses == true) }
        return roles
    }

    private func summary(_ role: LinkedCheckScope) throws -> LinkedReductionSummary {
        let summary = try #require(role.reduction)
        try #require(summary.handle != nil && summary.behavior != nil)
        #expect(summary.bytes > 0)
        return summary
    }

    private func verifyDistinct(_ report: SwiftTLATesting.CheckReport, observable: Bool) throws {
        typealias Machine = DistinctInventoryAnalysisStore.Machine
        #expect(report.claims["leftNeverWinsTwice"] == .held)
        #expect(report.claims["finishedBuyersGotFirstAnswer"] == .held)
        #expect(report.claims["bothDone"] == .reached)
        #expect(report.claims["rightWinsTwice"] == (observable ? .reached : .notReached))
        let claim = observable ? "rightWinsTwice" : "bothDone"
        let witness = try #require(report.witnesses[claim])
        let turns = witness.steps.compactMap(\.turn)
        let delivered = turns.flatMap(\.events.delivered)
        for (role, caller, expected) in [
            ("leftStock", "leftBuyer", [TLAValue.bool(true), .bool(false)]),
            ("rightStock", "rightBuyer", [.bool(true), .bool(observable)])
        ] {
            let replies = delivered.filter { $0.sender == role }
            #expect(replies.map(\.receiver) == [caller, caller])
            #expect(replies.map(\.arguments) == expected.map { [$0] })
            #expect(replies.compactMap(\.address).map(\.caller) == [caller, caller])
            #expect(Set(replies.compactMap(\.address).map(\.site)).count == 2)
        }
        let start = try Machine.makeMachine(configuration: .init(rightDebugChangesReserve: observable))
        let property = try #require(Machine.Property.allCases.firstIndex {
            Machine.formalPropertyNames[$0] == claim
        })
        try start.verify(turns, property: property)
    }

    private func verifyShared(_ report: SwiftTLATesting.CheckReport) throws {
        typealias Machine = ReducedInventoryStore.Machine
        #expect(report.claims["noDoubleAllocation"] == .held)
        let start = try Machine.makeMachine()
        for (claim, winner, loser) in [("checkoutWins", "checkout", "warehouse"), ("warehouseWins", "warehouse", "checkout")] {
            #expect(report.claims[claim] == .reached)
            let witness = try #require(report.witnesses[claim])
            let turns = witness.steps.compactMap(\.turn)
            let replies = turns.flatMap(\.events.delivered).filter { $0.sender == "inventory" }
            #expect(replies.map(\.receiver) == [winner, loser])
            #expect(replies.map(\.arguments) == [[.bool(true)], [.bool(false)]])
            #expect(replies.compactMap(\.address).map(\.caller) == [winner, loser])
            let property = try #require(Machine.Property.allCases.firstIndex {
                Machine.formalPropertyNames[$0] == claim
            })
            try start.verify(turns, property: property)
        }
    }

    private func verifySingle(_ report: SwiftTLATesting.CheckReport, observable: Bool?) throws {
        #expect(report.claims["completed"] == .reached)
        let witness = try #require(report.witnesses["completed"])
        let turns = witness.steps.compactMap(\.turn)
        let replies = turns.flatMap(\.events.delivered).filter { $0.sender == "inventory" }
        #expect(replies.map(\.receiver) == ["buyer"])
        #expect(replies.map(\.arguments) == [[.bool(true)]])
        #expect(replies.compactMap(\.address).map(\.operation) == [observable == nil ? "reserve" : "remove"])
        if let observable {
            typealias Machine = RemoveOnlyCacheParent.Machine
            let machine = try Machine.makeMachine(configuration: .init(debugChangesReserve: observable))
            let property = try #require(Machine.Property.allCases.firstIndex {
                Machine.formalPropertyNames[$0] == "completed"
            })
            try machine.verify(turns, property: property)
        } else {
            typealias Machine = ReserveOnlyCacheParent.Machine
            let machine = try Machine.makeMachine()
            let property = try #require(Machine.Property.allCases.firstIndex {
                Machine.formalPropertyNames[$0] == "completed"
            })
            try machine.verify(turns, property: property)
        }
    }

    private func verifyObservableShared(_ report: SwiftTLATesting.CheckReport) throws {
        typealias Machine = ObservableInventoryStore.Machine
        #expect(report.claims["bothWin"] == .reached)
        let witness = try #require(report.witnesses["bothWin"])
        let turns = witness.steps.compactMap(\.turn)
        let replies = turns.flatMap(\.events.delivered).filter { $0.sender == "inventory" }
        #expect(replies.map(\.receiver) == ["warehouse", "checkout"])
        #expect(replies.map(\.arguments) == [[.bool(true)], [.bool(true)]])
        #expect(replies.compactMap(\.address).map(\.operation) == ["remove", "reserve"])
        let machine = try Machine.makeMachine()
        let property = try #require(Machine.Property.allCases.firstIndex {
            Machine.formalPropertyNames[$0] == "bothWin"
        })
        try machine.verify(turns, property: property)
    }

    @Test("Child processes reuse equal inventory analyses across checks and parents, but split different settings")
    func coldWarmAndDifferentParents() async throws {
        let directory = Self.root(pid: getpid())
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }

        let cold = try await distinct(false)
        let coldRoles = try roles(cold)
        try #require(coldRoles.map(\.name) == ["leftStock", "rightStock"])
        let coldLeft = try summary(coldRoles[0])
        let coldRight = try summary(coldRoles[1])
        let common = try #require(coldLeft.handle)
        let reserveBehavior = try #require(coldLeft.behavior)
        #expect(coldRoles.map(\.operations) == [["reserve"], ["reserve"]])
        #expect(coldRight.behavior == reserveBehavior)
        #expect(coldRight.handle == common)
        #expect(coldLeft.built && !coldRight.built && !coldLeft.loaded && !coldRight.loaded)
        #expect(coldLeft.partitioned && !coldRight.partitioned)
        #expect(coldRoles.map(\.states) == [3, 3] && coldRoles.map(\.edges) == [6, 6])
        #expect(coldRoles.map(\.classes) == [2, 2])
        try verifyDistinct(cold, observable: false)

        let warm = try await distinct(false)
        let warmRoles = try roles(warm)
        try #require(warmRoles.map(\.name) == ["leftStock", "rightStock"])
        for role in warmRoles {
            let cached = try summary(role)
            #expect(cached.handle == common && cached.loaded && !cached.built && !cached.partitioned)
            #expect(cached.behavior == reserveBehavior)
        }
        #expect(warm.claims == cold.claims && warm.exploredKeys == cold.exploredKeys)
        try verifyDistinct(warm, observable: false)

        let mixed = try await distinct(true)
        let mixedRoles = try roles(mixed)
        try #require(mixedRoles.map(\.name) == ["leftStock", "rightStock"])
        let mixedLeft = try summary(mixedRoles[0])
        let mixedRight = try summary(mixedRoles[1])
        let changed = try #require(mixedRight.handle)
        let changedBehavior = try #require(mixedRight.behavior)
        #expect(mixedRoles.map(\.operations) == [["reserve"], ["reserve"]])
        #expect(mixedLeft.behavior == reserveBehavior && changedBehavior != reserveBehavior)
        #expect(mixedLeft.handle == common && mixedLeft.loaded && !mixedLeft.built)
        #expect(changed != common && !mixedRight.loaded && mixedRight.built)
        #expect(!mixedLeft.partitioned && mixedRight.partitioned)
        #expect(mixedRoles.map(\.states) == [3, 3] && mixedRoles.map(\.edges) == [6, 6])
        #expect(mixedRoles.map(\.classes) == [2, 2])
        #expect(mixedRoles.allSatisfy { $0.fallback == nil })
        try verifyDistinct(mixed, observable: true)

        let mixedWarm = try await distinct(true)
        let mixedWarmRoles = try roles(mixedWarm)
        try #require(mixedWarmRoles.map(\.name) == ["leftStock", "rightStock"])
        let mixedWarmLeft = try summary(mixedWarmRoles[0])
        let mixedWarmRight = try summary(mixedWarmRoles[1])
        #expect(mixedWarmLeft.handle == common && mixedWarmLeft.loaded && !mixedWarmLeft.built)
        #expect(mixedWarmRight.handle == changed && mixedWarmRight.loaded && !mixedWarmRight.built)
        #expect(!mixedWarmLeft.partitioned && !mixedWarmRight.partitioned)
        #expect(mixedWarmLeft.behavior == reserveBehavior && mixedWarmRight.behavior == changedBehavior)
        #expect(mixedWarm.claims == mixed.claims && mixedWarm.exploredKeys == mixed.exploredKeys)
        try verifyDistinct(mixedWarm, observable: true)

        let anotherReserveParent = try await reserveOnly()
        let reserveRoles = try roles(anotherReserveParent)
        try #require(reserveRoles.map(\.name) == ["inventory"])
        let reserve = try summary(reserveRoles[0])
        #expect(reserveRoles[0].operations == ["reserve"] && reserveRoles[0].edges == 6)
        #expect(reserve.handle == common && reserve.behavior == reserveBehavior && reserve.loaded && !reserve.built)
        try verifySingle(anotherReserveParent, observable: nil)

        let narrowRemove = try await removeOnly(false)
        let removeRoles = try roles(narrowRemove)
        try #require(removeRoles.map(\.name) == ["inventory"])
        let remove = try summary(removeRoles[0])
        let removeHandle = try #require(remove.handle)
        let removeBehavior = try #require(remove.behavior)
        #expect(removeRoles[0].operations == ["remove"])
        #expect(removeRoles[0].states == 3 && removeRoles[0].edges == 6 && removeRoles[0].classes == 2)
        #expect(removeHandle != common && removeBehavior != reserveBehavior && remove.built && !remove.loaded)
        try verifySingle(narrowRemove, observable: false)

        let changedRemove = try await removeOnly(true)
        let changedRemoveRoles = try roles(changedRemove)
        try #require(changedRemoveRoles.map(\.name) == ["inventory"])
        let removeChanged = try summary(changedRemoveRoles[0])
        #expect(changedRemoveRoles[0].operations == ["remove"])
        #expect(changedRemoveRoles[0].states == 3 && changedRemoveRoles[0].edges == 6 && changedRemoveRoles[0].classes == 2)
        #expect(removeChanged.handle != removeHandle && removeChanged.built && !removeChanged.loaded)
        #expect(removeChanged.behavior == removeBehavior)
        try verifySingle(changedRemove, observable: true)

        let widened = try await shared()
        let wideRoles = try roles(widened)
        try #require(wideRoles.map(\.name) == ["inventory"])
        let wide = try summary(wideRoles[0])
        let wideHandle = try #require(wide.handle)
        let wideBehavior = try #require(wide.behavior)
        #expect(wideRoles[0].operations == ["remove", "reserve"])
        #expect(wideHandle != common && wideHandle != removeHandle && wide.built && !wide.loaded)
        #expect(wideBehavior != reserveBehavior && wideBehavior != removeBehavior)
        #expect(wideRoles[0].states == 3 && wideRoles[0].edges == 12 && wideRoles[0].classes == 2)
        try verifyShared(widened)

        let warmWide = try await shared()
        let warmWideRoles = try roles(warmWide)
        try #require(warmWideRoles.map(\.name) == ["inventory"])
        let wideHit = try summary(warmWideRoles[0])
        #expect(warmWideRoles[0].operations == ["remove", "reserve"])
        #expect(wideHit.handle == wideHandle && wideHit.behavior == wideBehavior && wideHit.loaded && !wideHit.built)
        #expect(warmWide.claims == widened.claims && warmWide.exploredKeys == widened.exploredKeys)
        try verifyShared(warmWide)

        let changedWide = try await observableShared()
        let changedWideRoles = try roles(changedWide)
        try #require(changedWideRoles.map(\.name) == ["inventory"])
        let wideChanged = try summary(changedWideRoles[0])
        #expect(changedWideRoles[0].operations == ["remove", "reserve"])
        #expect(wideChanged.handle != wideHandle && wideChanged.built && !wideChanged.loaded)
        #expect(wideChanged.behavior != wideBehavior)
        #expect(changedWideRoles[0].states == 3 && changedWideRoles[0].edges == 12 && changedWideRoles[0].classes == 3)
        try verifyObservableShared(changedWide)
    }
}
