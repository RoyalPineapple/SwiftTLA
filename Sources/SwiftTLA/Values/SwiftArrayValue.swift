extension Array: TLAValueType, TLAValueConvertible, TypedExpression, StateExprConvertible where Element: TLAValueType {
    public static var defaultValue: Self { [] }
    public static var formalValueShape: FormalValueShape { .sequence(Element.formalValueShape) }
    public var sourceIssue: SourceModelIssue? { lazy.compactMap(\.sourceIssue).first }
    public var tlaValue: TLAValue { .tuple(map(\.tlaValue)) }

    @inlinable public static func _formallyEqual(_ lhs: Self, _ rhs: Self) -> Bool {
        lhs.elementsEqual(rhs, by: Element._formallyEqual)
    }

    @inlinable public static func _formalHash(_ value: Self, into hasher: inout Hasher) {
        _FormalHash.tuple(count: value.count, into: &hasher)
        for element in value { Element._formalHash(element, into: &hasher) }
    }

    public init?(formalValue: TLAValue) {
        guard case .tuple(let members) = formalValue else { return nil }
        self.init()
        for member in members {
            guard let value = Element(formalValue: member), value.preservesFormalValue(member) else { return nil }
            append(value)
        }
    }
}

extension Array: _NativeSetIdentity, FormalCollectionElement where Element: FormalCollectionElement {
    @inlinable public static func equal(_ lhs: Self, _ rhs: Self) -> Bool {
        lhs.elementsEqual(rhs, by: Element.equal)
    }

    @inlinable public static func hash(_ value: Self, into hasher: inout Hasher) {
        hasher.combine(value.count)
        for element in value { Element.hash(element, into: &hasher) }
    }
}

extension Array: FormalTupleValue, FormalSequenceValue where Element: TLAValueType {}
