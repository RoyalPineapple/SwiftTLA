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
                    try current.step(action)
                    let matches = try original.successors(for: action)
                    precondition(matches.map(\.snapshot) == [current.snapshot])
                    print("\(name)=\(current.state.x),\(current.state.y),\(current.state.z),\(current.state.tail)")
                }

                typealias Initial = AssignmentFamilyInitialization
                let accepted = try Initial.Machine.initialMachines(configuration: .init(overflow: 0))
                guard accepted.count == 1, let start = accepted.first else {
                    fatalError("Expected one initialized state")
                }
                print("initial=\(start.state.x),\(start.state.y),\(start.state.z)")
            }
        }
        """#
}
