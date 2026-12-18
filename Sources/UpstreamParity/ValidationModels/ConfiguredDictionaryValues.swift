import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct ConfiguredDictionaryValues: Sendable {
    package let jugs: Set<String>
    package let capacity: [String: Int]

    private(set) package var contents: [String: Int]

    init(jugs: Set<String>, capacity: [String: Int]) {
        self.jugs = jugs
        self.capacity = capacity
        contents = capacity
    }

    /// Each jug has exactly one capacity, three or five.
    @Assumption var capacityPerJug: Bool {
        Set(capacity.keys) == jugs && jugs.allSatisfy { jug in Set([3, 5]).contains(capacity[jug]!) }
    }

    @Action mutating func fill(@In(\Self.jugs) jug: String) {
        contents[jug] = capacity[jug]!
    }

    @Invariant var total: Bool {
        Dictionary.all(from: jugs, to: Set([3, 5])).contains(contents)
    }

    @Invariant var sameKey: Bool {
        jugs.allSatisfy { first in
            jugs.allSatisfy { second in first != second || contents[first]! == contents[second]! }
        }
    }

    @Invariant var hasCapacity: Bool {
        jugs.contains { jug in Set([3, 5]).contains { amount in contents[jug]! == amount } } == !jugs.isEmpty
    }
}

extension ConfiguredDictionaryValues {
    package static func scenarios() throws -> [Machine.ValidationScenario] {
        let properties = Set(Machine.Property.allCases)
        let empty = Configuration(jugs: [], capacity: [:])
        let typedEmpty = Configuration(jugs: [], capacity: Dictionary<String, Int>()) // swiftlint:disable:this syntactic_sugar
        let one = Configuration(jugs: ["small"], capacity: ["small": 3])
        let two = Configuration(jugs: ["small", "big"], capacity: ["small": 3, "big": 5])
        return [
            .run("Empty", configuration: empty, checking: properties, deadlock: .violated),
            .run("typedEmpty", label: "Typed empty", configuration: typedEmpty, checking: properties, deadlock: .violated),
            .run("oneJug", label: "One jug", configuration: one, checking: properties),
            .run("twoJugs", label: "Two jugs", configuration: two, checking: properties)
        ]
    }
}
