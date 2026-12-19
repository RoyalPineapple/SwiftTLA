enum CompileAssumptionFixtures {
    static let modelName = "AssumptionInsertionModel"

    static let model = #"""
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel
        struct AssumptionInsertionModel {
            private(set) var count: Int = 0
            private(set) var spare: Int = 47
            private(set) var maximum: Int = 9_223_372_036_854_775_807
            private(set) var seen: Swift.Set<Int> = [0]
            private(set) var flags: Swift.Set<Bool> = [false]
            private(set) var ready: Bool = true

            @Action mutating func ordered() throws {
                try #when(ready)
                count += 1
                seen.insert(count)
                ready = count < 0
            }

            @Action mutating func reordered() throws {
                try #when(ready)
                seen.insert(count)
                count = spare
                ready = false
            }

            @Action mutating func flag() throws {
                try #when(ready)
                flags.insert(ready)
                ready = false
            }

            @Action mutating func fails() throws {
                try #when(ready)
                seen.insert(spare)
                maximum += 1
            }
        }
        """#

    static let client = #"""
        import SwiftTLA

        @main struct Client {
            static func main() throws {
                typealias Model = AssumptionInsertionModel
                let starts = try Model.Machine.initialMachines()
                precondition(starts.count == 1)
                let start = starts[0]
                let before = start.snapshot
                precondition(start.state.count == 0 && start.state.spare == 47 && start.state.maximum == Int.max)
                precondition(start.state.seen == [0] && start.state.flags == [false] && start.state.ready)

                // These direct calls in the client demonstrate which Swift overloads are visible.
                var ordinaryInts: Swift.Set<Int> = [0]
                ordinaryInts.insert(1)
                var ordinaryFlags: Swift.Set<Bool> = [false]
                ordinaryFlags.insert(true)
                print("host", ordinaryInts.sorted(), ordinaryFlags.contains(true))

                let successful: [Model.Action] = [.ordered, .reordered, .flag]
                var arrivals: [Model.Action: [Model.Machine.Snapshot]] = [:]
                for action in successful {
                    arrivals[action] = try start.successors(for: action).map(\.snapshot)
                }
                precondition(start.snapshot == before)

                for action in successful {
                    var sent = start
                    try sent.send(action)
                    precondition(arrivals[action] == [sent.snapshot])
                    precondition(!sent.state.ready && sent.state.spare == 47 && sent.state.maximum == Int.max)
                    print(action.rawValue, sent.state.count, sent.state.seen.sorted(), sent.state.flags.contains(true))
                    let after = sent.snapshot
                    let remaining = try sent.enabledActions()
                    precondition(remaining.isEmpty)
                    do {
                        try sent.send(action)
                        preconditionFailure("Disabled action committed")
                    } catch GeneratedMachineError.noMatchingSuccessor {}
                    precondition(sent.snapshot == after)
                }
            }
        }
        """#

    static let overloads = #"""
        extension Swift.Set where Element == Swift.Int {
            @discardableResult
            mutating func insert(_ member: Swift.Int) -> (inserted: Bool, memberAfterInsert: Swift.Int) {
                let wrong = member + 10
                self = union([wrong])
                return (true, wrong)
            }
        }

        extension Swift.Set where Element == Swift.Bool {
            @discardableResult
            mutating func insert(_ member: Swift.Bool) -> (inserted: Bool, memberAfterInsert: Swift.Bool) {
                self = union([!member])
                return (true, !member)
            }
        }
        """#
}
