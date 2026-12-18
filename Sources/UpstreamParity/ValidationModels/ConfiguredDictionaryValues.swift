import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct ConfiguredDictionaryValues: Sendable {
    @TLADomain(Set<Set<String>>([Set<String>([]), Set<String>(["small"]), Set<String>(["small", "big"])]))
    package let jugs: Set<String>
    @TLADomain(keys: \Self.jugs, values: Set<Int>([3, 5])) package let capacity: [String: Int]

    private(set) package var contents: [String: Int]

    init(jugs: Set<String>, capacity: [String: Int]) {
        self.jugs = jugs
        self.capacity = capacity
        contents = capacity
    }

    @Action("fill") mutating func fill(@In(\Self.jugs) jug: String) {
        contents[jug] = capacity[jug]!
    }

    @Invariant("total") var total: Bool {
        Dictionary.all(from: jugs, to: Set([3, 5])).contains(contents)
    }

    @Invariant("sameKey") var sameKey: Bool {
        jugs.allSatisfy { first in
            jugs.allSatisfy { second in first != second || contents[first]! == contents[second]! }
        }
    }

    @Invariant("hasCapacity") var hasCapacity: Bool {
        jugs.contains { jug in Set([3, 5]).contains { amount in contents[jug]! == amount } } == !jugs.isEmpty
    }
}

extension ConfiguredDictionaryValues {
    package static func scenarios() throws -> [Machine.ValidationScenario] {
        let properties = Set(Machine.Property.allCases)
        let empty = try Configuration(jugs: [], capacity: [:])
        let typedEmpty = try Configuration(jugs: [], capacity: Dictionary<String, Int>()) // swiftlint:disable:this syntactic_sugar
        let one = try Configuration(jugs: ["small"], capacity: ["small": 3])
        let two = try Configuration(jugs: ["small", "big"], capacity: ["small": 3, "big": 5])
        return [
            .run("Empty", configuration: empty, checking: properties, deadlock: .violated),
            .run("typedEmpty", label: "Typed empty", configuration: typedEmpty, checking: properties, deadlock: .violated),
            .run("oneJug", label: "One jug", configuration: one, checking: properties),
            .run("twoJugs", label: "Two jugs", configuration: two, checking: properties)
        ]
    }
}
