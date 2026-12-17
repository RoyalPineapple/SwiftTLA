import PortTestScope
import SwiftTLA
import SwiftTLAMacros
import UpstreamParity

private let diagnosticModels: [PortModel] = [
    .init(id: "report-history", file: #filePath, scenarios: {
        typealias Scenario = ReportCommandHistory.Machine.ValidationScenario
        return [
            Scenario.run("byPhase", checking: [.historyBelowTwo], deadlock: nil, view: .phaseKey),
            Scenario.run("full", checking: [.historyBelowTwo], deadlock: nil),
            Scenario.run("expected", checking: [], expectingViolations: [.historyBelowTwo], deadlock: nil),
            Scenario.run("required", checking: [.phaseIsBit], deadlock: nil),
        ]
    }),
    .init(id: "report-clock", file: #filePath, scenarios: {
        ReportCommandClock.scenarios()
    }),
    .init(id: "report-starts", file: #filePath, scenarios: {
        [ExactReportCommandScenario(base: .run("partial", checking: [.phaseIsBit], deadlock: nil)),
         ExactReportCommandScenario(base: .run("sampled", checking: [.phaseIsBit], deadlock: nil), claimsEveryStartWhileSampling: true)]
    }),
    .init(id: "report-constraint", file: #filePath, scenarios: {
        [ReportCommandConstraint.Machine.ValidationScenario.run("excluded", checking: [.belowFour], deadlock: nil)]
    }),
    .init(id: "report-queue", file: #filePath, scenarios: {
        [ReportCommandQueue.Machine.ValidationScenario.run("full", checking: [.NoTwoWaiting], deadlock: nil)]
    }),
]

// The command decodes the complete published manifest before selecting a diagnostic scenario.
let nativeReportCommandCatalog = withPublishedPorts {
    let ports = PortCatalog.current
    return PortCatalog(modelDirectory: ports.modelDirectory, models: ports.models + diagnosticModels,
        assumptions: ports.assumptions, refinements: ports.refinements, linked: ports.linked,
        referenceRecords: ports.referenceRecords, referenceTuples: ports.referenceTuples,
        unnamedReferenceActions: ports.unnamedReferenceActions)
}

@TLAModel
struct ReportCommandHistory {
    var phase = 0
    var history = 0

    @Action("advance") mutating func advance() {
        require(history < 2)
        phase = 1 - phase
        history += 1
    }

    @Invariant("historyBelowTwo") var historyBelowTwo: Bool { history < 2 }
    @Invariant("historyAtZero") var historyAtZero: Bool { history == 0 }
    @Invariant("phaseIsBit") var phaseIsBit: Bool { phase == 0 || phase == 1 }
    @StateView("phaseKey") var phaseKey: Int { phase }
}

@TLAModel
struct ReportCommandClock {
    var hour = 23
    var minute = 59
    var second = 59

    @Action("tick") mutating func tick() {
        require(minute == 59 && second == 59)
        hour = 23
        minute = 0
        second = 0
    }

    @Invariant("validTime") var validTime: Bool {
        (0...23).contains(hour) && (0...59).contains(minute) && (0...59).contains(second)
    }

    static func scenarios() -> [Machine.ValidationScenario] {
        [.run("midnight", checking: [.validTime], deadlock: nil, expectations: [
            .init("midnightRollover", sending: .tick,
                  from: .init(hour: 23, minute: 59, second: 59), toProduce: .init(hour: 0, minute: 0, second: 0))
        ])]
    }
}

@TLAModel
struct ReportCommandConstraint {
    var value: Int = oneOf(0...1)

    @Action("stateExcluded") mutating func stateExcluded() {
        require(value == 0)
        value = 2
    }

    @Action("actionExcluded") mutating func actionExcluded() {
        require(value == 0)
        value = 3
    }

    @Constraint var admitted: Bool { value == 0 }
    @ActionConstraint(on: \Self.value) func allowed(_ before: Int, _ after: Int) -> Bool { after != 3 }
    @Invariant("belowFour") var belowFour: Bool { value < 4 }
}

@TLAEffects
enum ReportCommandQueueEffect: Hashable, Sendable { case message }

/// Two pushes before a delivery break `NoTwoWaiting`. The one-message queue refuses the second push.
@TLAModel
struct ReportCommandQueue {
    static let queueCapacity = 1

    @TLAModel(effects: ReportCommandQueueEffect.self)
    struct Sender {
        var pushes: Int = 0

        @Action("push") mutating func push() {
            require(pushes < 2)
            pushes += 1
            effects.message()
        }
    }

    @TLAModel
    struct Receiver {
        var deliveries: Int = 0

        @Action("receive") mutating func receive() {
            require(deliveries < 2)
            deliveries += 1
        }
    }

    @PairBuilder
    static func pair(sender: MachineInPair<Sender>, receiver: MachineInPair<Receiver>, link: PairLink) -> [any PairComponent] {
        Deliver(sender.effects.message, to: receiver, as: .receive)
        Invariant("NoTwoWaiting") { sender.state.pushes < 2 || receiver.state.deliveries > 0 }
    }
}

struct ExactReportCommandScenario: ModelValidationScenario {
    typealias Machine = ReportCommandHistory.Machine
    typealias Property = Machine.Property

    let base: Machine.ValidationScenario
    var claimsEveryStartWhileSampling = false

    var usesSampledInitialStates: Bool { claimsEveryStartWhileSampling }
    var enumeratesAllInitialStates: Bool { claimsEveryStartWhileSampling }
    static var modelDeclarationName: String { Machine.ValidationScenario.modelDeclarationName }
    var name: String { base.name }
    var displayName: String { base.displayName }
    var compilationIdentity: String { base.compilationIdentity }
    var checking: ModelChecks<Property> {
        .init(properties: base.checking.properties, checkDeadlock: base.checking.checkDeadlock, stateComparison: .exact)
    }
    var behavior: ModelBehavior { base.behavior }
    var formalPropertyNames: [Property: String] { base.formalPropertyNames }
    var expectations: [Property: ValidationExpectation] { base.expectations }
    var deadlockExpectation: ValidationExpectation? { base.deadlockExpectation }

    func externalRunParameters() throws -> TLAStateProjection? { try base.externalRunParameters() }
    func initialMachines() throws -> [Machine] { try base.initialMachines() }
}
