enum ExecutableFieldIdentityFixtures {
    static let modelName = "ExecutableTwins"

    static let model = #"""
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel
        struct ExecutableTwins {
            private(set) var first: Int = 0
            private(set) var second: Int = #anyOf(Swift.Set<Int>([0, 8]))
            private(set) var result: Int = 0
            private(set) var unread: Int = 17
            private(set) var ready: Bool = true
            private(set) var decoy: Bool = false

            @Action mutating func copyTwin() throws {
                try #when(ready)
                first += 1
                second += 1
                result = second
                ready = false
            }

            @Action mutating func failure() throws {
                try #when(ready)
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
                    precondition(start.state == .init(first: 0, second: entry, result: 0, unread: 17, ready: true, decoy: false))
                    let destinations = try start.successors(for: .copyTwin).map(\.snapshot)

                    var machine = start
                    try machine.step(.copyTwin)
                    precondition(destinations == [machine.snapshot])
                    let expected = 1 + entry
                    precondition(machine.state == .init(first: 1, second: expected, result: expected, unread: 17, ready: false, decoy: false))
                    let committed = machine.snapshot
                    let enabled = try machine.enabledActions()
                    precondition(enabled.isEmpty)
                    do {
                        try machine.step(.copyTwin)
                        preconditionFailure("A disabled action committed")
                    } catch GeneratedMachineError.noMatchingSuccessor {}
                    precondition(machine.snapshot == committed)
                    print("entry", entry, "copied", machine.state.result)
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
            private(set) var count: Int = 0
            private(set) var spare: Int = 47
            private(set) var previous: Int = 0
            private(set) var seen: Swift.Set<Int> = [0]
            private(set) var ready: Bool = true

            @Action mutating func tick() throws {
                try #when(ready)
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
                try sent.step(.tick)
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
            private(set) var count: Int = 0
            private(set) var spare: Int = 2
            private(set) var seen: Swift.Set<Int> = [0]
            private(set) var ready: Bool = true

            @Action mutating func tick() throws {
                try #when(ready)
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
            private(set) var flags: Swift.Set<Bool> = [false]
            private(set) var ready: Bool = true
            private(set) var decoy: Bool = false

            @Action mutating func tick() throws {
                try #when(ready)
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
                try machine.step(action)
                precondition(found && visited == [machine.snapshot])
                let committed = machine.snapshot
                do {
                    try machine.step(action)
                    preconditionFailure("A disabled action committed")
                } catch GeneratedMachineError.noMatchingSuccessor {}
                precondition(machine.snapshot == committed)
                return machine
            }
        }
        """#
}
