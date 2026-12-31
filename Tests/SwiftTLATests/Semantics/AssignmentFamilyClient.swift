extension AssignmentFamilyTests {
    static let client = #"""
        import SwiftTLA

        @main struct Client {
            static func main() throws {
                typealias Machine = AssignmentFamilyModel
                let original = try Machine(configuredWith: .init())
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
                    print("\(name)=\(current.x),\(current.y),\(current.z),\(current.tail)")
                }

                typealias Initial = AssignmentFamilyInitialization
                let accepted = try Initial.initialMachines(configuration: .init(overflow: 0))
                guard accepted.count == 1, let start = accepted.first else {
                    fatalError("Expected one initialized state")
                }
                print("initial=\(start.x),\(start.y),\(start.z)")
            }
        }
        """#
}
