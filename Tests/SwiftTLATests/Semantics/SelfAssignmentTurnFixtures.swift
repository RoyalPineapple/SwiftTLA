enum SelfAssignmentTurnFixtures {
    static let modelName = "SelfAssignmentTurn"

    /// `keep` holds only the self-assignment. `stamp` also writes another field.
    /// Swift rejects `trail = trail` in a method body, so a test must replace that statement before it compiles a client.
    static let model = #"""
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel
        struct SelfAssignmentTurn {
            var ticket: Int = 7
            var trail: Int = 5
            var receipt: Int = 0

            @Process("Customer") static func run() async throws {
                try await keep()
                try await stamp()
            }

            mutating func keep() {
                trail = trail
            }

            mutating func stamp() {
                receipt = ticket + 1
                trail = trail
            }
        }
        """#

    static let client = #"""
        import SwiftTLA

        @main struct Client {
            typealias Machine = SelfAssignmentTurn.Machine

            static func location(_ machine: Machine) throws -> TLAValue? {
                let position = TLAStateProjection.Token(validating: "pc")!
                return try machine.formalProjection(of: machine.snapshot).value(for: position)
            }

            static func main() throws {
                var machine = try Machine.makeMachine()
                precondition(machine.state == .init(ticket: 7, trail: 5, receipt: 0))
                let turns: [(SelfAssignmentTurn.Action, SelfAssignmentTurn.State, String)] = [
                    (.keep, .init(ticket: 7, trail: 5, receipt: 0), "stamp"),
                    (.stamp, .init(ticket: 7, trail: 5, receipt: 8), "Done")
                ]
                for (action, expected, next) in turns {
                    let successors = try machine.successors(for: action).map(\.snapshot)
                    try machine.send(action)
                    precondition(successors == [machine.snapshot])
                    precondition(machine.state == expected)
                    let reached = try location(machine)
                    precondition(reached == .string(next))
                }
                print("keep and stamp each committed once and left trail at 5")
            }
        }
        """#
}
