enum CollectionFieldIdentityFixtures {
    static let modelName = "CollectionIdentity"

    static let model = #"""
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel
        struct CollectionIdentity {
            var members: Swift.Set<Int> = [1, 4]
            var values: [Int] = [2, 2]
            var cursor: Int = anyOf(Swift.Set<Int>([1, 3]))
            var spare: Int = 1
            var observed: Int = 0
            var maximum: Int = 9_223_372_036_854_775_807
            var ready: Bool = true

            @Action("removeMember") mutating func removeMember() throws {
                try require(ready)
                members.remove(cursor)
                observed = spare
                ready = false
            }

            @Action("appendValue") mutating func appendValue() throws {
                try require(ready)
                cursor = cursor + 1
                values.append(cursor)
                observed = spare
                ready = false
            }

            @Action("removeThenFail") mutating func removeThenFail() throws {
                try require(ready)
                members.remove(cursor)
                maximum = maximum + 1
            }

            @Action("appendThenFail") mutating func appendThenFail() throws {
                try require(ready)
                values.append(cursor)
                maximum = maximum + 1
            }
        }
        """#

    static let overloads = #"""
        extension Swift.Set where Element == Swift.Int {
            @discardableResult
            mutating func remove(_ member: Swift.Int) -> Swift.Int? { nil }
        }

        extension Swift.Array where Element == Swift.Int {
            mutating func append(_ member: Swift.Int) { append(contentsOf: [member + 40]) }
        }
        """#

    static let client = #"""
        import SwiftTLA

        @main struct Client {
            static func main() throws {
                typealias Model = CollectionIdentity
                let starts = try Model.Machine.initialMachines()
                precondition(starts.map(\.state.cursor).sorted() == [1, 3])
                var directSet: Swift.Set<Int> = [1, 4]
                var directArray: [Int] = [2, 2]
                directSet.remove(1)
                directArray.append(2)
                print("host", directSet.sorted(), directArray)
                for entry in starts {
                    let cursor = entry.state.cursor
                    let initial = Model.State(members: [1, 4], values: [2, 2], cursor: cursor, spare: 1,
                                              observed: 0, maximum: Int.max, ready: true)
                    precondition(entry.state == initial)
                    var removal = initial
                    removal.members = cursor == 1 ? [4] : [1, 4]
                    removal.observed = 1
                    removal.ready = false
                    var insertion = initial
                    insertion.cursor = cursor == 1 ? 2 : 4
                    insertion.values = cursor == 1 ? [2, 2, 2] : [2, 2, 4]
                    insertion.observed = 1
                    insertion.ready = false
                    let expected: [Model.Action: Model.State] = [.removeMember: removal, .appendValue: insertion]
                    var destinations: [Model.Action: [Model.Machine.Snapshot]] = [:]
                    for label in expected.keys {
                        destinations[label] = try entry.successors(for: label).map(\.snapshot)
                    }
                    for (label, state) in expected {
                        var sent = entry
                        try sent.send(label)
                        precondition(sent.state == state && destinations[label] == [sent.snapshot])
                        let enabled = try sent.enabledActions()
                        precondition(enabled.isEmpty)
                    }
                }
                print("Collection outcomes matched two starts and four commits")
            }
        }
        """#
}
