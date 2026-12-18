import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct Counter {
    enum Node: String, FiniteTLAValueDomain {
        case only

        static var defaultValue: Self { .only }
        static let finiteValues: [Node] = [.only]

    }

    struct Car: Hashable, Sendable {
        var floor: Int
        let doorsOpen: Bool
    }

    enum CarID: String, FiniteTLAValueDomain {
        case one
        case two

        static var defaultValue: Self { .one }
        static let finiteValues: [CarID] = [.one, .two]
    }

    private(set) var value = 0
    private(set) var cars: [CarID: Car] = [
        CarID.one: Car(floor: 1, doorsOpen: false),
        CarID.two: Car(floor: 2, doorsOpen: false)
    ]
    @Control private(set) var visits: [Node: Int] = [Node.only: 0]

    @Process("counterAlgorithm", label: "Counting algorithm")
    private static func count(@In(Set<Node>([.only])) node: Node) async throws {
        try await advance(node)
    }

    @Step private mutating func advance(_ node: Node) throws {
        try require(value < 1)
        value += 1
        cars[CarID.one]!.floor = 2
        visits[node] = visits[node]! + 1
    }
}

let scenarios = ["complete", "repeated"].map {
    Counter.Machine.ValidationScenario.run($0, label: "Complete run", checking: [], deadlock: nil)
}
guard scenarios.map(\.name) == ["complete", "repeated"],
      scenarios.map(\.displayName) == ["Complete run", "Complete run"] else {
    throw FixtureError.invalidTransition
}
var counter = try Counter.Machine.makeMachine()
try counter.send(.advance(process: .only))
guard counter.state.value == 1,
      counter.state.cars[.one]?.floor == 2,
      counter.state.cars[.one]?.doorsOpen == false else {
    throw FixtureError.invalidTransition
}

try checkPrimitiveShadowing()

private enum FixtureError: Error {
    case invalidTransition
}
