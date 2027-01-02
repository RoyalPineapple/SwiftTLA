extension Op {
    /// Whether Swift can stop the program here for some operands: a zero divisor, an index past
    /// the end, an empty collection, a missing key, `nil` unwrapped, a range whose bounds are the
    /// wrong way round. The export writes a definedness condition for exactly these operations
    /// (`ExportTests` holds the two lists together). Integer overflow is not one: the subset reads
    /// `Int` as the integers, as TLA+ does, and nothing in it is defined by where `Int` ends.
    public var canTrap: Bool {
        switch self {
        case .intDivide, .intRemainder, .closedRange, .halfOpenRange, .setMinimum, .setMaximum, .arraySubscript, .arraySetting,
             .arrayRepeating, .arrayRemovingLast, .arrayPrefix, .arraySuffix, .arrayRemovingAt, .arrayInserting, .arrayRemovingFirst,
             .dictValue, .replacingValue, .optionalUnwrap, .arrays, .sortedArrays, .arrayFormalPrefix, .mapSum:
            true
        case .intAdd, .intSubtract, .intMultiply, .intNegate, .intMinimum, .intMaximum, .intAbsolute, .intLess,
             .intLessOrEqual, .intGreater, .intGreaterOrEqual, .equal, .notEqual, .and, .or, .not, .setContains,
             .powerSet, .setUnion, .setIntersection, .setSubtracting, .setCount, .setIsEmpty, .setIsSubset,
             .setSymmetricDifference, .arrayCount, .arrayAppending, .arrayDroppingLast, .arrayReversed, .arraySorted,
             .setSorted, .arrayConcat, .arrayDroppingFirst, .arrayElements, .dictLookup, .dictValueOrDefault,
             .dictSetting, .dictKeys, .dictCount, .dictIsEmpty, .dictRemoving, .dictValues, .dictAll, .fixedDomain, .optionalSome,
             .optionalIsNil, .lowerBound, .upperBound, .rangeMembers, .rangeArray, .setFlatten, .arrayFlatten, .totalMapAll, .sequences,
             .zeroBasedWords, .recordObservation, .recordReturning, .integerDomain:
            false
        }
    }
}

extension Expr {
    /// A literal or an enum case without values: its value is in the source.
    public var isWrittenOut: Bool {
        switch kind {
        case .bool, .int, .string, .keyValue: true
        case .enumCase:
            if case .enumeration(let declared) = type { !declared.tagged } else { false }
        default: false
        }
    }

    /// Whether evaluating this expression can stop the program, not counting what a helper it
    /// calls does: an operation that can trap, `#choose` (at least one element must match), or a
    /// dictionary literal whose keys are not written out and different.
    public var canTrapItself: Bool {
        switch kind {
        case .enabled, .memberEnabled: return true
        case .apply(let op, _) where op.canTrap: return true
        case .quantified(.choose, _, _, _): return true
        case .dictionaryLiteral(let parts) where parts.count > 2:
            let keys = stride(from: 0, to: parts.count, by: 2).map { parts[$0] }
            if !keys.allSatisfy(\.isWrittenOut) || Set(keys.map(\.kind)).count != keys.count { return true }
        default: break
        }
        return children.contains(where: \.canTrapItself)
    }
}

extension Stmt {
    /// Every expression the statement evaluates, on any path.
    public var expressions: [Expr] {
        switch self {
        case .when(let test, _), .assertion(let test, _): [test]
        case .assign(_, let value, _), .send(_, let value, _), .local(_, let value, _), .pick(_, let value, _): [value]
        case .request(_, let replies, _): replies.map { [$0] } ?? []
        case .branch(let test, let then, let otherwise, _): [test] + (then + otherwise).flatMap(\.expressions)
        case .untranslated(let rest): rest.reads
        }
    }

    /// The fields the statement assigns, on any path. A send to a required
    /// link has no local queue field until its owner resolves the requirement.
    public var writtenFields: Set<Int> {
        switch self {
        case .assign(let field, _, _): [field.index]
        case .when, .assertion, .local, .pick, .request, .send: []
        case .branch(_, let then, let otherwise, _): Set((then + otherwise).flatMap(\.writtenFields))
        case .untranslated(let rest): rest.writes
        }
    }

    /// Whether the statement may refuse its containing action on some path,
    /// including when a linked send cannot enter its inbox.
    public var refuses: Bool {
        switch self {
        case .when, .pick, .send: true
        // A request's replies are the cases of a type, never empty.
        case .assign, .assertion, .local, .request, .untranslated: false
        case .branch(_, let then, let otherwise, _): (then + otherwise).contains(where: \.refuses)
        }
    }
}
