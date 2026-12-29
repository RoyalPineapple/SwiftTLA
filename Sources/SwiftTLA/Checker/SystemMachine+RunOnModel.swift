extension SystemMachine {
    public static var _requiresOldestFirst: Bool {
        (Spec.Model.self as? any _TurnScheduling.Type)?._requiresOldestFirst == true
    }

    /// An owned root has the typed turns of the authored model. The same
    /// scheduler asks the mounted topology for turns when it has wires.
    public mutating func _liveRunOnModel(_ action: Action?, services: ServiceCalls?, admitted: Bool, everyStep: Bool, guarded: Bool, committed: inout Int, schedule: inout _TurnOrder,
                                         deliver: ([Spec.Output], Self) throws -> Void) throws {
        guard let root = snapshot.owned else {
            try MachineRun.bindings(&self, input: action, services: services, admitted: admitted, everyStep: everyStep, guarded: guarded,
                                    committed: &committed, schedule: &schedule, deliver: deliver)
            return
        }
        let configuration = snapshot.configuration
        func execute<Model: _LinkedComposable>(_ model: Model) throws {
            guard Model.self == Spec.Model.self, Model._Input.self == Action.self, Model._Said.self == Spec.Output.self else {
                throw SystemMachineError.memberMismatch
            }
            try _runOnModel(&self, input: action.map { $0 as! Model._Input }, admitted: admitted, everyStep: everyStep,
                            guarded: guarded, committed: &committed, schedule: &schedule, services: services, loaded: model,
                            store: { Self(owned: $0, configuration: configuration) },
                            deliver: { try deliver($0 as! [Spec.Output], $1) })
        }
        try execute(root)
    }
}
