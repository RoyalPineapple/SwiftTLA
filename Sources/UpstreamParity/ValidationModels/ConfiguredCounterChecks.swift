import SwiftTLA

extension ConfiguredCounter {
    package static func scenarios() throws -> [CheckRequest<Machine>] {
        let properties = Set(Machine.Property.allCases)
        return [
            .init("completesAtTwo", label: "Completes at two", configuration: try .init(limit: 2, stopAtLimit: true), checking: properties),
            .init("deadlocksAtFour", label: "Deadlocks at four", configuration: try .init(limit: 4, stopAtLimit: false),
                 checking: properties, deadlock: .violated)
        ]
    }
}
