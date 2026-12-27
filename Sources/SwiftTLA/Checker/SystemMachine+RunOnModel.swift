extension SystemMachine {
    /// A model that holds only `@Owned` members runs on its own struct through the one model protocol (`_runOnModel`):
    /// the run loads the struct once, takes each step in place and stores the struct back only when someone needs the
    /// machine. A `@Linked` member at any depth runs on its own actor, which the struct does not hold.
    public mutating func _liveRunOnModel(_ action: Action?, admitted: Bool = false, everyStep: Bool, guarded: Bool, committed: inout Int,
                                         deliver: ([Spec.Output], Self) throws -> Void) throws -> Bool {
        if let root = snapshot.owned {
            let configuration = snapshot.configuration
            guard let model = root.value as? Spec.Model else { throw SystemMachineError.memberMismatch }
            return try _runOnModel(&self, input: action, admitted: admitted, everyStep: everyStep, guarded: guarded,
                                   committed: &committed, loaded: model, store: { value in
                guard let next = value as? any _LinkedComposable else { throw SystemMachineError.memberMismatch }
                return Self(owned: next, configuration: configuration)
            }, deliver: deliver)
        }
        return false
    }
}
