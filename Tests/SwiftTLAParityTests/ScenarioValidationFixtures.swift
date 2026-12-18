import SwiftTLA
import SwiftTLAMacros
import UpstreamParity

@TLAModel
struct DeadlockScenarios {
    private(set) var value = 0

    @Process("blocked", label: "Blocked") private static func run() async throws {
        while true { try await wait() }
    }

    @TLAName("wait") @Step private mutating func wait() throws { try require(value < 0) }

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
struct InitialFailureWithSiblingModel {
    private(set) var divisor: Int = anyOf(Set([0, 1]))
    private(set) var quotient: Int

    init() { quotient = 1 / divisor }

    @Process("algorithm", label: "InitialFailureWithSiblingModel") private static func run() async throws {
        try await stay()
    }

    @TLAName("stay") @Step private mutating func stay() {}

    static func scenarios() -> [Machine.ValidationScenario] {
        [.run("validation", label: "Initial outcomes", checking: [])]
    }
}
