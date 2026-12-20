import SwiftTLA

extension CheckReport {
    /// Runs the finding through the model's real steps, including deliveries, and returns the machine at the finding.
    public func replay<Spec>(on type: SystemMachine<Spec>.Type) throws -> SystemMachine<Spec>
        where Spec.Configuration == EmptyModelConfiguration {
        try replay(on: type, configuration: EmptyModelConfiguration())
    }

    public func replay<Spec>(on type: SystemMachine<Spec>.Type, configuration: Spec.Configuration) throws -> SystemMachine<Spec> {
        let plan = try replayPlan(type, configuration: configuration)
        var machine = plan.start
        try plan.run(&machine)
        return machine
    }

    /// The actor takes the recorded turns in isolation, including startup and the last edge of a loop.
    /// No background deliveries run. The returned value is the actor's machine after replay.
    public func replay<Spec>(on type: MachineActor<SystemMachine<Spec>>.Type) async throws -> SystemMachine<Spec>
        where Spec.Configuration == EmptyModelConfiguration {
        try await replay(on: type, configuration: EmptyModelConfiguration())
    }

    public func replay<Spec>(on type: MachineActor<SystemMachine<Spec>>.Type,
                             configuration: Spec.Configuration) async throws -> SystemMachine<Spec> {
        let plan = try replayPlan(SystemMachine<Spec>.self, configuration: configuration)
        return try await type.replay(plan)
    }

    private func replayPlan<Spec>(_ type: SystemMachine<Spec>.Type, configuration: Spec.Configuration) throws -> SystemReplay<Spec> {
        guard case .violated(let claim) = outcome, let trace,
              model.split(separator: ".").last.map(String.init) == Spec.name,
              let property = Spec.Property.allCases.first(where: { ClaimSelection<SystemMachine<Spec>>.name($0) == claim }) else {
            throw CounterexampleReplayError.malformedTrace(step: 0)
        }
        let turns = try trace.steps.enumerated().map { index, step in
            guard let turn = step.turn, (step.action == nil) == (turn.call == nil) else {
                throw CounterexampleReplayError.malformedTrace(step: index)
            }
            return turn
        }
        return try .init(configuration: configuration, copies: copies, turns: turns, cycleStart: trace.cycleStart,
                         property: property)
    }
}
