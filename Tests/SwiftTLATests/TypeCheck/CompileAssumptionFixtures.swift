enum CompileAssumptionFixtures {
    static let modelName = "AssumptionInsertionModel"

    static let model = #"""
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel
        struct AssumptionInsertionModel {
            var count: Int = 0
            var spare: Int = 47
            var maximum: Int = 9_223_372_036_854_775_807
            var seen: Swift.Set<Int> = [0]
            var flags: Swift.Set<Bool> = [false]
            var ready: Bool = true

            @Action("ordered") mutating func ordered() throws {
                try require(ready)
                count += 1
                seen.insert(count)
                ready = count < 0
            }

            @Action("reordered") mutating func reordered() throws {
                try require(ready)
                seen.insert(count)
                count = spare
                ready = false
            }

            @Action("flag") mutating func flag() throws {
                try require(ready)
                flags.insert(ready)
                ready = false
            }

            @Action("fails") mutating func fails() throws {
                try require(ready)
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

                var arrivals: [Model.Action: [Model.Machine.Snapshot]] = [:]
                var failures: [Model.Action: [NativeMachineEvaluationError]] = [:]
                var context = CheckingContext(registers: try start.initialCheckingRegisters())
                let found = try start.visitValidationOutcomes(checking: &context) { action, successor in
                    arrivals[action, default: []].append(successor.snapshot)
                    return true
                } onEvaluationFailure: { action, failure in
                    failures[action, default: []].append(failure)
                    return true
                }
                let overflow = NativeMachineEvaluationError.integerOverflow(.addition, operands: [Int.max, 1])
                let successful: [Model.Action] = [.ordered, .reordered, .flag]
                precondition(found && Set(arrivals.keys) == Set(successful))
                precondition(failures == [.fails: [overflow]])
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

                var rolledBack = start
                do {
                    try rolledBack.send(.fails)
                    preconditionFailure("Overflow committed")
                } catch let failure as NativeMachineEvaluationError {
                    precondition(failure == overflow)
                }
                precondition(rolledBack.snapshot == before)
                print("overflow preserved the full snapshot")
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
