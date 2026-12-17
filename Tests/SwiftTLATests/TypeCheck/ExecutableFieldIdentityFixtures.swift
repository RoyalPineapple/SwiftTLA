enum ExecutableFieldIdentityFixtures {
    static let modelName = "ExecutableTwins"

    static let model = #"""
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel
        struct ExecutableTwins {
            var first: Int = 0
            var second: Int = anyOf(Swift.Set<Int>([0, 8]))
            var result: Int = 0
            var unread: Int = 17
            var ready: Bool = true
            var decoy: Bool = false

            @Action("copyTwin") mutating func copyTwin() throws {
                try require(ready)
                first += 1
                second += 1
                result = second
                ready = false
            }

            @Action("failure") mutating func failure() throws {
                try require(ready)
                unread = 19
                first = 9_223_372_036_854_775_807
                result = first + 1
            }
        }
        """#

    static let client = #"""
        import SwiftTLA

        @main struct Client {
            static func main() throws {
                typealias Model = ExecutableTwins
                let starts = try Model.Machine.initialMachines()
                precondition(starts.map(\.state.second).sorted() == [0, 8])
                for entry in [0, 8] {
                    let start = try Model.Machine.makeMachine(.init(second: entry))
                    let before = start.snapshot
                    precondition(start.state == .init(first: 0, second: entry, result: 0, unread: 17, ready: true, decoy: false))

                    var destinations: [Model.Machine.Snapshot] = []
                    var failures: [Model.Action: [NativeMachineEvaluationError]] = [:]
                    var context = CheckingContext(registers: try start.initialCheckingRegisters())
                    context.startRecordingOrderedIntAssignmentFailures()
                    let found = try start.visitValidationOutcomes(checking: &context) { action, next in
                        precondition(action == .copyTwin)
                        destinations.append(next.snapshot)
                        return true
                    } onEvaluationFailure: { action, failure in
                        failures[action, default: []].append(failure)
                        return true
                    }
                    let overflow = NativeMachineEvaluationError.integerOverflow(.addition, operands: [Int.max, 1])
                    precondition(found && failures == [.failure: [overflow]])
                    let events = context.orderedIntAssignmentFailures ?? []
                    precondition(events.count == 1)
                    let event = events[0]
                    precondition(event.assignmentOrdinal == 3 && event.preceding == [19, Int.max] && event.reason == overflow)
                    precondition(start.snapshot == before)

                    var machine = start
                    do {
                        try machine.send(.failure)
                        preconditionFailure("An overflowing action committed")
                    } catch let reason as NativeMachineEvaluationError {
                        precondition(reason == overflow)
                    }
                    precondition(machine.snapshot == before)
                    try machine.send(.copyTwin)
                    precondition(destinations == [machine.snapshot])
                    let expected = 1 + entry
                    precondition(machine.state == .init(first: 1, second: expected, result: expected, unread: 17, ready: false, decoy: false))
                    let committed = machine.snapshot
                    let enabled = try machine.enabledActions()
                    precondition(enabled.isEmpty)
                    do {
                        try machine.send(.copyTwin)
                        preconditionFailure("A disabled action committed")
                    } catch GeneratedMachineError.noMatchingSuccessor {}
                    precondition(machine.snapshot == committed)
                    print("entry", entry, "copied", machine.state.result, "failure", event.assignmentOrdinal, event.preceding)
                }
            }
        }
        """#
}

extension ExecutableFieldIdentityFixtures {
    static let counter = #"""
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel
        struct FieldIdentityCounter {
            var count: Int = 0
            var spare: Int = 47
            var previous: Int = 0
            var seen: Swift.Set<Int> = [0]
            var ready: Bool = true

            @Action("tick") mutating func tick() throws {
                try require(ready)
                count += 1
                seen.insert(count)
                previous = spare
                ready = count < 1
            }
        }
        """#

    static let counterFrameClient = #"""
        import SwiftTLA

        @main struct Client {
            static func main() throws {
                typealias Counter = FieldIdentityCounter
                let entry = try Counter.Machine.makeMachine()
                let before = entry.snapshot
                precondition(entry.state == .init(count: 0, spare: 47, previous: 0, seen: [0], ready: true))
                let expected = Counter.State(count: 1, spare: 47, previous: 47, seen: [0, 1], ready: false)
                var visited: [Counter.Machine.Snapshot] = []
                var context = CheckingContext(registers: try entry.initialCheckingRegisters())
                let found = try entry.visitValidationOutcomes(checking: &context) { label, next in
                    precondition(label == .tick)
                    visited.append(next.snapshot)
                    return true
                } onEvaluationFailure: { _, reason in throw reason }
                precondition(found && entry.snapshot == before)
                var sent = entry
                try sent.send(.tick)
                precondition(visited == [sent.snapshot])
                if sent.state == expected {
                    print("counter frame preserved")
                } else {
                    let state = sent.state
                    print("counter frame changed: count=\(state.count) spare=\(state.spare) previous=\(state.previous) members=\(state.seen.sorted()) ready=\(state.ready)")
                }
            }
        }
        """#

    static let reordered = #"""
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel
        struct FieldIdentityReordered {
            var count: Int = 0
            var spare: Int = 2
            var seen: Swift.Set<Int> = [0]
            var ready: Bool = true

            @Action("tick") mutating func tick() throws {
                try require(ready)
                seen.insert(count)
                count += spare
                ready = false
            }
        }
        """#

    static let flagSet = #"""
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel
        struct FieldIdentityFlagSet {
            var flags: Swift.Set<Bool> = [false]
            var ready: Bool = true
            var decoy: Bool = false

            @Action("tick") mutating func tick() throws {
                try require(ready)
                flags.insert(ready)
                ready = decoy
            }
        }
        """#

    static let collectionClient = #"""
        import SwiftTLA

        @main struct Client {
            static func main() throws {
                // In the hostile build the extension affects this direct Swift call in the same client.
                var ordinary: Swift.Set<Int> = [0]
                ordinary.insert(1)
                var ordinaryFlags: Swift.Set<Bool> = [false]
                ordinaryFlags.insert(true)
                print("host", ordinary.sorted(), ordinaryFlags.contains(true))

                let counter = try FieldIdentityCounter.Machine.initialMachines()
                precondition(counter.count == 1)
                precondition(counter[0].state == .init(count: 0, spare: 47, previous: 0, seen: [0], ready: true))
                let incremented = try execute(counter[0], .tick)
                precondition(incremented.state == .init(count: 1, spare: 47, previous: 47, seen: [0, 1], ready: false))

                let reordered = try FieldIdentityReordered.Machine.initialMachines()
                precondition(reordered.count == 1)
                precondition(reordered[0].state == .init(count: 0, spare: 2, seen: [0], ready: true))
                let beforeIncrement = try execute(reordered[0], .tick)
                precondition(beforeIncrement.state == .init(count: 2, spare: 2, seen: [0], ready: false))

                let flagSet = try FieldIdentityFlagSet.Machine.initialMachines()
                precondition(flagSet.count == 1)
                precondition(flagSet[0].state == .init(flags: [false], ready: true, decoy: false))
                let flagged = try execute(flagSet[0], .tick)
                precondition(flagged.state == .init(flags: [false, true], ready: false, decoy: false))
                print("Counter, Reordered and FlagSet matched their authored states")
            }

            static func execute<Model: PublicDispatchMachine>(_ initial: Model, _ action: Model.Action) throws -> Model {
                var visited: [Model.Snapshot] = []
                var context = CheckingContext(registers: try initial.initialCheckingRegisters())
                let found = try initial.visitValidationOutcomes(checking: &context) { label, next in
                    precondition(label == action)
                    visited.append(next.snapshot)
                    return true
                } onEvaluationFailure: { _, failure in throw failure }
                var machine = initial
                try machine.send(action)
                precondition(found && visited == [machine.snapshot])
                let committed = machine.snapshot
                do {
                    try machine.send(action)
                    preconditionFailure("A disabled action committed")
                } catch GeneratedMachineError.noMatchingSuccessor {}
                precondition(machine.snapshot == committed)
                return machine
            }
        }
        """#
}
