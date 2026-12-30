/// A member's process assertion asks about its own physical turn. Lift the
/// request through each containing value so the normal row owns the attempt,
/// including its choices, synchronous handlers and eventual publication.
struct OwnedProcess<Action: Hashable & Sendable>: Sendable {
    let failed: @Sendable (Action, OwnedAssertion) throws -> Bool
}

struct OwnedAssertion: Sendable, Equatable {
    enum Finding: Error { case failed }

    let owner: ObjectIdentifier
    let site: AuthoredBranchLocation?
    var path: [WireStorage.Role] = []

    func selects(_ turn: _OwnedTurn) -> Bool {
        var current = turn
        for role in path.reversed() {
            guard current.box == role.index, current.copy == role.copy else { return false }
            current = current._memberSite
        }
        return true
    }

    func matches(_ first: _AuthoredAssertions.AssertionPlace) -> Bool {
        first.owner == owner && (site?.locates(file: first.file, line: first.line, column: first.column) ?? true)
    }
}

extension OwnedSource {
    func member<Member: SystemMemberMachine>(
        _ child: Member, box: Int, copy: Int?, action: @escaping @Sendable (Member.Action) -> Spec.Action
    ) -> PendingSource<Member>? {
        guard PendingSource<Member>.readsBindings || turns.multipleMatches != nil else { return nil }
        let process = OwnedProcess<Member.Action> { operation, assertion in
            var request = assertion
            // The owned turn roster reserves box zero for the holder's own
            // operations. The stored member array never contains that box.
            let index = Spec.OwnAction.self == Never.self ? box : box + 1
            request.path.append(.init(index: index, copy: copy))
            let lifted = action(operation)
            if let enclosing { return try enclosing.failed(lifted, request) }
            do {
                try machine.visitBindings(machine.row, selected: lifted, room: { true }, inputs: false,
                                          reuse: turns, exhaustive: true, assertion: request, enabled: { _ in }) { _ in true }
                return false
            } catch OwnedAssertion.Finding.failed {
                return true
            }
        }
        return PendingSource(child, order: .member, enclosing: process, multipleMatches: turns.multipleMatches)
    }
}
