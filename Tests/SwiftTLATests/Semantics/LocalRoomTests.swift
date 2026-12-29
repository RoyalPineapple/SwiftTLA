@testable import CheckFixtures
import SwiftTLA
import SwiftTLADelivery
import Testing

struct LocalRoomTests {
    @Test func theConcreteQueueStillNeedsItsHolderAtTheRoot() throws {
        #expect(DeliveryQueue._swiftTLASentByHolder?.contains("element") == true)
        #expect(DeliveryQueue._sentByHolder(.append(element: 7)))
        #expect(!DeliveryQueue._sentByHolder(.removeFirst))
        let starts = try DeliveryQueue.Machine.initialMachines(configuration: .init(capacity: 1))
        let initial = try #require(starts.first)
        #expect(try !initial.successors().contains { $0.action == .append(element: 7) })
    }

    @Test func outstandingSlotsUsePreStateRoom() {
        var box = SwiftTLADelivery.Mailbox<Int>(capacity: 2)
        #expect(box.admits(1, reserving: 1))
        #expect(!box.admits(2, reserving: 1))
        box.append(9)
        #expect(!box.admits(1, reserving: 1))
        #expect(box.admits(0, reserving: 1))
        #expect(!box.admits(0, reserving: 2))
        #expect(!box.admits(1, reserving: -1))
        #expect(!box.admits(Int.max, reserving: 0))
        #expect(box.pending == [9])
    }

    /// All six checked operations start from the same head. Evaluate the
    /// independent holder rule on every pre-state, including empty destinations.
    @Test(arguments: [1, 2])
    func physicalAdmission(_ capacity: Int) throws {
        let inputs: [DeliveryRoom.Machine.Action] = [
            ._input_either(.either), ._input_both(.both), ._input_optionalPair(.optionalPair),
            ._input_loop(.loop), ._input_bothTargets(.bothTargets), ._input_oneTarget(.oneTarget)
        ]
        let settings = DeliveryRoom.Configuration(capacity: capacity)
        let starts = try DeliveryRoom.Machine.initialMachines(configuration: settings)
        try #require(starts.count == 1)
        let root = try #require(starts.first)
        for used in 0...capacity {
            for out in 0...2 {
                for other in 0...1 {
                    var before = root
                    for slot in [1] + Array(repeating: 2, count: used) + Array(repeating: 3, count: other)
                        + Array(repeating: 4, count: out) {
                        try before.step(._input_prepare(.prepare(slot: slot)))
                    }
                    let model = try before._systemModelForStep()
                    let original = model.structuralIdentity
                    let edges = try before.successors()
                    for (index, input) in inputs.enumerated() {
                        let mode = index + 1
                        let open = out <= (mode == 3 ? 0 : 1) && mode != 4
                            && (mode < 5 || other == 0) && used + (mode == 2 || mode == 3 ? 2 : 1) <= capacity
                        let paths = edges.filter { $0.action == input }
                        let branches = mode == 1 || mode == 3 || mode == 6 ? 2 : 1
                        try #require(paths.count == (open ? branches : 0), "mode \(mode): \(used)/\(capacity), \(out), \(other)")
                        var actual: Set<[[Int]]> = []
                        for step in paths {
                            let next = try step.machine._systemModelForStep()
                            #expect(next.completed && next.head.pending.isEmpty)
                            actual.insert([next.shared.pending, next.other.pending, next.publications.pending])
                        }
                        #expect(actual == (open ? expected(mode, used: used, out: out, other: other) : []))
                        #expect(try before._systemModelForStep().structuralIdentity == original)
                    }
                }
            }
        }
    }

    /// The reference *contents*, independent of the compiled projections and their slot selectors.
    private func expected(_ mode: Int, used: Int, out: Int, other: Int) -> Set<[[Int]]> {
        let prefix = Array(repeating: 8, count: used)
        let side = Array(repeating: 8, count: other)
        let old = Array(repeating: 9, count: out)
        switch mode {
        case 1: return [[prefix + [1], side, old + [5]], [prefix + [2], side, old + [5]]]
        case 2: return [[prefix + [1, 2], side, old + [5]]]
        case 3: return [[prefix, side, old + [5]], [prefix + [2, 1], side, old + [7, 5]]]
        case 5: return [[prefix + [1], side + [4], old + [5]]]
        case 6: return [[prefix + [1], side, old + [5]], [prefix, side + [4], old + [5]]]
        default: return []
        }
    }
}
