/// A member's process assertion asks about its own physical turn. Lift the
/// request through each containing value so the normal row owns the attempt,
/// including its choices, synchronous handlers and eventual publication.
struct OwnedProcess<Action: Hashable & Sendable>: Sendable {
    let ask: @Sendable (Action, ProcessQuestion) throws -> Bool
}

struct ProcessQuestion: Sendable {
    var assertion: OwnedAssertion?
    var path: [WireStorage.Role] = []

    func selects(_ turn: _OwnedTurn) -> Bool {
        var current = turn
        for role in path.reversed() {
            guard current.box == role.index, current.copy == role.copy else { return false }
            current = current._memberSite
        }
        return true
    }
}

struct OwnedAssertion: Sendable {
    enum Finding: Error { case failed }

    let owner: ObjectIdentifier
    let site: AuthoredBranchLocation?

    func matches(_ first: _AuthoredAssertions.AssertionPlace) -> Bool {
        first.owner == owner && (site?.locates(file: first.file, line: first.line, column: first.column) ?? true)
    }
}

extension OwnedSource {
    func withMember<Member: SystemMemberMachine, Result>(
        _ child: Member, box: Int, copy: Int?, action: @escaping @Sendable (Member.Action) -> Spec.Action,
        _ body: () throws -> Result
    ) rethrows -> Result {
        guard PendingSource<Member>.readsBindings else { return try body() }
        let process = OwnedProcess<Member.Action> { operation, question in
            var request = question
            // The owned turn roster reserves box zero for the holder's own
            // operations. The stored member array never contains that box.
            let index = Spec.OwnAction.self == Never.self ? box : box + 1
            request.path.append(.init(index: index, copy: copy))
            let lifted = action(operation)
            if let enclosing { return try enclosing.ask(lifted, request) }
            return try _AuthoredEnabledness.$current.withValue(.owned(self)) {
                do {
                    var enabled = false
                    try machine.visitBindings(machine.row, selected: lifted, room: { true }, inputs: false,
                                              reuse: turns, exhaustive: request.assertion != nil, question: request,
                                              enabled: { _ in enabled = true }) { _ in true }
                    return request.assertion == nil && enabled
                } catch let failure as MachineActionEvaluationFailure<Spec.Action> {
                    throw failure.reason
                } catch OwnedAssertion.Finding.failed {
                    return true
                }
            }
        }
        return try PendingSource(child, order: .member, enclosing: process).collect(body)
    }
}
