extension AssignmentFamilyTests {
    static let client = #"""
        import SwiftTLA

        @main struct Client {
            static func main() throws {
                typealias Machine = AssignmentFamilyModel.Machine
                let original = try Machine.makeMachine()
                let turns: [(String, Machine.Action)] = [
                    ("equalWrites", .equalWrites), ("differentWrites", .differentWrites),
                    ("nested", .nested), ("parenthesizedNested", .parenthesizedNested),
                    ("qualifiedNested", .qualifiedNested)
                ]
                for (name, action) in turns {
                    var current = original
                    try current.send(action)
                    let matches = try original.successors(for: action)
                    precondition(matches.map(\.snapshot) == [current.snapshot])
                    print("\(name)=\(current.state.x),\(current.state.y),\(current.state.z),\(current.state.tail)")
                }

                typealias Mutant = WrongAssignmentFamilyModel.Machine
                for (name, action) in [("wrongEqualWrites", Mutant.Action.equalWrites),
                                       ("wrongDifferentWrites", Mutant.Action.differentWrites)] {
                    var current = try Mutant.makeMachine()
                    try current.send(action)
                    print("\(name)=\(current.state.x),\(current.state.y),\(current.state.z),\(current.state.tail)")
                }

                var failed = original
                let reason: NativeMachineEvaluationError
                do {
                    try failed.send(.overflow)
                    fatalError("The overflowing turn committed")
                } catch let failure as NativeMachineEvaluationError {
                    reason = failure
                }
                precondition(failed.snapshot == original.snapshot)
                guard case .integerOverflow(.addition, let operands) = reason else {
                    fatalError("The overflowing turn returned the wrong reason")
                }
                var context = CheckingContext(registers: try original.initialCheckingRegisters())
                context.startRecordingOrderedIntAssignmentFailures()
                var failures: [NativeMachineEvaluationError] = []
                _ = try original.visitValidationOutcomes(checking: &context, { action, _ in
                    precondition(action != .overflow, "The failed turn yielded a successor")
                    return true
                }, onEvaluationFailure: { action, failure in
                    precondition(action == .overflow)
                    failures.append(failure)
                    return true
                })
                guard failures == [reason], let rows = context.orderedIntAssignmentFailures, rows.count == 1,
                      let row = rows.first, row.reason == reason else {
                    fatalError("The failing assignment did not retain its ordered observations")
                }
                print("overflow=\(row.assignmentOrdinal):\(operands.map(String.init).joined(separator: ","))"
                    + ":\(row.preceding.map(String.init).joined(separator: ","))"
                    + ":\(failed.state.x),\(failed.state.y),\(failed.state.z),\(failed.state.tail)")

                typealias Initial = AssignmentFamilyInitialization
                let accepted = try Initial.Machine.initialOutcomes(configuration: .init(overflow: 0))
                guard accepted.failures.isEmpty, accepted.states.count == 1, let start = accepted.states.first else {
                    fatalError("Expected one initialized state")
                }
                print("initial=\(start.state.x),\(start.state.y),\(start.state.z)")
                let rejected = try Initial.Machine.initialOutcomes(configuration: .init(overflow: 1))
                guard rejected.states.isEmpty, rejected.failures.count == 1, let failure = rejected.failures.first,
                      case .initializer(let site) = failure.site,
                      case .integerOverflow(.addition, let initialOperands) = failure.failure else {
                    fatalError("Expected a single reached initializer failure and no start")
                }
                let initialized = try failure.formalBindingsBeforeFailure().entries.map { entry in
                    guard case .int(let value) = entry.value else {
                        fatalError("Expected an integer in the initializer failure prefix")
                    }
                    return "\(entry.token)=\(value)"
                }.joined(separator: ",")
                print("initialOverflow=\(site):\(initialOperands.map(String.init).joined(separator: ",")):\(initialized)")
            }
        }
        """#
}
