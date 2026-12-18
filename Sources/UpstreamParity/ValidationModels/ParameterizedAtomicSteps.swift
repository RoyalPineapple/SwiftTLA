import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct ParameterizedAtomicSteps: Sendable {
    @TLADomain(Set<Set<Int>>([Set<Int>([]), Set<Int>([0]), Set<Int>([0, 1])])) package let members: Set<Int>

    private(set) package var value: Int = 0
    private(set) package var copied: Int = 0

    @Action("select") mutating func select(@In(\Self.members) member: Int) {
        value = member
        copied = value
        assert(copied == member)
    }

    @Action("transfer") mutating func transfer(@In(\Self.members) source: Int, @In(\Self.members) destination: Int) throws {
        try require(source != destination && value == source)
        value = destination
        copied = value
        assert(copied == destination)
    }

    @Invariant("ordered") var ordered: Bool { value == copied && value >= 0 && value <= 1 }
}

extension ParameterizedAtomicSteps {
    package static func scenarios() throws -> [Machine.ValidationScenario] {
        let properties = Set(Machine.Property.allCases)
        return [
            .run("Empty", configuration: try .init(members: []), checking: properties, deadlock: .violated),
            .run("One", configuration: try .init(members: [0]), checking: properties),
            .run("Two", configuration: try .init(members: [0, 1]), checking: properties)
        ]
    }
}
