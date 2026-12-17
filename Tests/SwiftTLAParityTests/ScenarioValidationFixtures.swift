import SwiftTLA
import SwiftTLAMacros
import UpstreamParity

@TLAModel
struct DeadlockScenarios {
    var value = 0

    @Process("blocked", label: "Blocked") static func run() async throws {
        while true { try await wait() }
    }

    @TLAName("wait") mutating func wait() throws { try require(value < 0) }

    static func scenarios() -> [Machine.ValidationScenario] {
        [
            .run("unexpectedDeadlock", label: "Unexpected deadlock", checking: []),
            .run("expectedDeadlock", label: "Expected deadlock", checking: [], deadlock: .violated)
        ]
    }
}

struct IncompleteCounterScenario: ModelValidationScenario {
    typealias Machine = ConfiguredCounter.Machine
    typealias Property = ConfiguredCounter.Machine.Property
    let original: ConfiguredCounter.Machine.ValidationScenario
    static var modelDeclarationName: String { ConfiguredCounter.Machine.ValidationScenario.modelDeclarationName }
    var compilationIdentity: String { original.compilationIdentity }
    var name: String { original.name }
    var displayName: String { original.displayName }
    var checking: ModelChecks<Property> { original.checking }
    var behavior: ModelBehavior { original.behavior }
    var expectations: [Property: ValidationExpectation] { [:] }
    var deadlockExpectation: ValidationExpectation? { original.deadlockExpectation }
    func initialMachines() throws -> [Machine] { try original.initialMachines() }
    func externalRunParameters() throws -> TLAStateProjection? { try original.externalRunParameters() }
    var formalPropertyNames: [Property: String] { original.formalPropertyNames }
}

@TLAModel
struct RecordedOverflowModel {
    var count = 9_223_372_036_854_775_807

    @Process("algorithm", label: "RecordedOverflowModel") static func run() async throws {
        try await advance()
    }

    @TLAName("advance") mutating func advance() { count += 1 }

    static func scenarios() -> [Machine.ValidationScenario] {
        [.run("validation", label: "Overflow", checking: [])]
    }
}

@TLAModel
struct InitialFailureWithSiblingModel {
    var divisor: Int = anyOf(Set([0, 1]))
    var quotient: Int

    init() { quotient = 1 / divisor }

    @Process("algorithm", label: "InitialFailureWithSiblingModel") static func run() async throws {
        try await stay()
    }

    @TLAName("stay") mutating func stay() {}

    static func scenarios() -> [Machine.ValidationScenario] {
        [.run("validation", label: "Initial outcomes", checking: [])]
    }
}
