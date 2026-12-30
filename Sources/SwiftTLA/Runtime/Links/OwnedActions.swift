/// A member's label follows the same typed descriptor as its dispatch. Only the
/// public action wrapper needs to name the whole path back to the root.
@_documentation(visibility: internal)
public func _ownedMemberAction<M: _LinkedComposable>(_: M.Type, _ turn: _OwnedTurn) -> M._Action?
where M._Turn == Int {
    M._ownedAction(turn.turn)
}

@_documentation(visibility: internal)
public func _ownedMemberAction<M: _LinkedComposable>(_: M.Type, _ turn: _OwnedTurn) -> M._Action?
where M._Turn == _OwnedTurn {
    turn.inner.first.flatMap { M._ownedAction($0) }
}

@_documentation(visibility: internal)
public func _ownedMemberAction<M: _LinkedComposable>(_: M.Type, _ turn: _OwnedTurn) -> M._Action? {
    guard let member = turn.member?.turn as? M._Turn else { return nil }
    return M._ownedAction(member)
}

@_documentation(visibility: internal)
@_disfavoredOverload
public func _ownedMemberAction<M: SystemMemberModel>(_: M.Type, _: _OwnedTurn) -> _CheckedSubject<M>.Action? { nil }

extension _OwnedTurn {
    @_documentation(visibility: internal)
    public func _copy<M>(in copies: [MemberID<M>: M]) -> M? {
        guard let copy else { return nil }
        return copies[MemberID(number: copy)]
    }

    @_documentation(visibility: internal)
    public func _copyAction<M, Action, Outer>(_ action: Action?, using lift: (MemberID<M>, Action) -> Outer) -> Outer? {
        guard let action else { return nil }
        guard let copy else { preconditionFailure("An owned copy must identify its member.") }
        return lift(MemberID(number: copy), action)
    }
}
