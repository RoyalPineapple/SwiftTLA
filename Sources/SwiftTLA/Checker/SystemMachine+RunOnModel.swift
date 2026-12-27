extension SystemMachine {
    /// A model that holds only `@Owned` members runs on its own struct through the one model protocol (`_runOnModel`):
    /// the run loads the struct once, takes each step in place and stores the struct back only when someone needs the
    /// machine. A `@Linked` member at any depth runs on its own actor, which the struct does not hold.
    public mutating func _liveRunOnModel(_ action: Action?, admitted: Bool = false, everyStep: Bool, guarded: Bool, committed: inout Int,
                                         deliver: ([Spec.Output], Self) throws -> Void) throws -> Bool {
        guard let model = Spec.Model.self as? any _LinkedModel.Type, model._holdsTurnState,
              snapshot.queues.isEmpty, layout.runners.isEmpty else { return false }
        // An owned member that links or holds copies, at any depth, sends to members no actor of this struct runs.
        guard Spec.members.allSatisfy({ !$0.isLinked && $0.copyRoles.isEmpty && $0.linkedRunners.isEmpty }) else { return false }
        let shape = self
        return try _runOnModel(&self, input: action, admitted: admitted, everyStep: everyStep, guarded: guarded, committed: &committed,
                               loaded: try _systemModelForStep(), store: { try shape._systemStored($0) }, deliver: deliver)
    }
}
