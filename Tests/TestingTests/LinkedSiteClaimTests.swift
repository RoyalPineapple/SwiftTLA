import Foundation
@testable import SwiftTLA
@testable import SwiftTLATesting
import SwiftTLAMacros
import Testing

@TLAModel
struct LinkedSiteClaimLeaf {
    private(set) var done = false
    private(set) var debug = 0

    @Action mutating func complete() throws {
        try #when(!done)
        let bit = try #oneOf(0...1)
        done = true
        debug = bit
    }

    @Reachable var didWork: Bool { done }
    @Reachable var debugObserved: Bool { debug == 1 }
}

@TLAModel
struct LinkedSiteClaimOwner {
    @Linked var first = LinkedSiteClaimLeaf()
    @Linked var second = LinkedSiteClaimLeaf()
    private(set) var firstSent = false
    private(set) var secondSent = false

    @Action mutating func triggerFirst() throws {
        try #when(!firstSent)
        firstSent = true
        try $first.send(.complete)
    }

    @Action mutating func triggerSecond() throws {
        try #when(!secondSent)
        secondSent = true
        try $second.send(.complete)
    }
}

struct LinkedSiteClaimTests {
    private typealias Machine = LinkedSiteClaimOwner.Machine

    private func property(_ name: String) throws -> Machine.Property {
        let matches = Machine.claimSwiftNames.filter { $0.value == name }
        try #require(matches.count == 1)
        return try #require(matches.first?.key)
    }

    private func leaf(_ state: SystemSnapshot, role: String) throws -> LinkedSiteClaimLeaf.Machine {
        let index = try #require(LinkedSiteClaimOwner._SwiftTLASystem.members.firstIndex { $0.role == role })
        return try #require(state.members[index].base as? LinkedSiteClaimLeaf.Machine)
    }

    @Test("One exploration of both sites’ claims gives each declaration its own reachable partition",
          arguments: [false, true])
    func scopedClaims(observeSecondBit: Bool) throws {
        let first = try property("first.didWork")
        let second = try property(observeSecondBit ? "second.debugObserved" : "second.didWork")
        let selected: Set<Machine.Property> = [first, second]
        let indices = Set(Machine.Property.allCases.enumerated().compactMap {
            selected.contains($0.element) ? $0.offset : nil
        })
        let starts = try Machine.initialMachines()
        let root = try #require(starts.first)
        let nodes = try root.topology(starts.map(\.snapshot), selection: indices, prefix: "")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = ReductionStorage(root: directory)
        let plan = try LinkedSearch(nodes, storage: storage)
        #expect(plan.roles.map(\.name) == ["first", "second"])
        #expect(Machine.capacities == [1, 1])

        // Exploring the union once retains both observations. Only the second
        // site's own debug claim can prevent its debug states from merging.
        #expect(plan.discoveryStates == 3)
        #expect(plan.analyses == 1)
        #expect(plan.roles.map(\.states) == [3, 3])
        #expect(plan.roles.map(\.classes) == (observeSecondBit ? [2, 3] : [2, 2]))
        #expect(plan.roles.first?.fallback == nil)
        #expect(plan.roles.last?.fallback == (observeSecondBit ? "no equivalent states" : nil))

        let summaries = plan.roles.compactMap(\.reduction)
        try #require(summaries.count == 2)
        #expect(summaries.filter { $0.built }.count == 1)
        #expect(summaries.filter { $0.partitioned }.count == (observeSecondBit ? 2 : 1))
        #expect(summaries.allSatisfy { !$0.loaded })
        let handles = summaries.compactMap(\.handle)
        try #require(handles.count == 2)
        #expect(Set(handles).count == (observeSecondBit ? 2 : 1))

        let warm = try LinkedSearch(nodes, storage: storage)
        #expect(warm.analyses == 0 && warm.discoveryStates == 0)
        #expect(warm.roles.map(\.classes) == plan.roles.map(\.classes))
        let cached = warm.roles.compactMap(\.reduction)
        try #require(cached.count == 2)
        #expect(cached.compactMap(\.handle) == handles)
        #expect(cached.allSatisfy { $0.loaded && !$0.built && !$0.partitioned })

        let request = CheckRequest<Machine>("LinkedSiteClaimOwner", checking: selected, deadlock: nil)
        let concrete = try request.checkReport(maximumStates: 100)
        let reduced = try request.checkReport(initial: starts, maximumStates: 100, plan: plan)
        let reused = try request.checkReport(initial: starts, maximumStates: 100, plan: warm)
        guard case .exhausted(let full) = concrete.outcome,
              case .exhausted(let small) = reduced.outcome,
              case .exhausted(let cachedGraph) = reused.outcome else {
            Issue.record("Both concrete and projected searches should exhaust")
            return
        }
        // Each site has independent unsent, queued, and completed states.
        // The concrete graph distinguishes both possible completed debug bits.
        #expect(full.states.count == 16)
        #expect(small.states.count == (observeSecondBit ? 12 : 9))
        #expect(cachedGraph.states.count == small.states.count)
        let fullStarts = try Set(full.initialStates.map(plan.key))
        let smallStarts = try Set(small.initialStates.map(plan.key))
        #expect(fullStarts == smallStarts)
        let fullKeys = try Set(full.states.map(plan.key))
        let smallKeys = try Set(small.states.map(plan.key))
        #expect(fullKeys == smallKeys)
        let cachedKeys = try Set(cachedGraph.states.map(warm.key))
        #expect(cachedKeys == smallKeys)

        for (role, other, goal) in [("first", "second", first), ("second", "first", second)] {
            #expect(concrete.propertyResults[goal]?.observed == .satisfied)
            #expect(reduced.propertyResults[goal]?.observed == .satisfied)
            #expect(reused.propertyResults[goal]?.observed == .satisfied)
            for graph in [small, cachedGraph] {
                guard case .reached(let snapshot) = graph.reachabilityResults[goal] else {
                    Issue.record("The selected claim at \(role) must have a concrete reachability witness")
                    continue
                }
                // The shortest witness can complete this role alone. A cached
                // observation labeled for the other site cannot satisfy this goal.
                let site = try leaf(snapshot, role: role)
                let untouched = try leaf(snapshot, role: other)
                #expect(site.state.done)
                #expect(!untouched.state.done && untouched.state.debug == 0)
                if role == "second" && observeSecondBit {
                    #expect(site.state.debug == 1)
                }
                let witness = Machine(members: snapshot.members, queues: snapshot.queues, configuration: snapshot.configuration)
                let matched = try witness.matchedReachabilityProperties(checking: selected)
                #expect(Set(matched) == [goal])
            }
        }
    }
}
