import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct ParameterizedAtomicSteps: Sendable {
    package let members: Set<Int>

    private(set) package var value: Int = 0
    private(set) package var copied: Int = 0

    @Action mutating func select(@In(\Self.members) member: Int) {
        value = member
        copied = value
        assert(copied == member)
    }

    @Action mutating func transfer(@In(\Self.members) source: Int, @In(\Self.members) destination: Int) throws {
        try require(source != destination && value == source)
        value = destination
        copied = value
        assert(copied == destination)
    }

    @Invariant var ordered: Bool { value == copied && value >= 0 && value <= 1 }
}

extension ParameterizedAtomicSteps {
    package static func scenarios() throws -> [Machine.ValidationScenario] {
        let properties = Set(Machine.Property.allCases)
        return [
            .run("Empty", configuration: .init(members: []), checking: properties, deadlock: .violated),
            .run("One", configuration: .init(members: [0]), checking: properties),
            .run("Two", configuration: .init(members: [0, 1]), checking: properties)
        ]
    }
}
