// How a value reads in text: in a report, in an output's description and in a running app's errors. Plain Swift
// over `Mirror`, so it needs nothing from the checker.

/// A value as a report shows it: cases by their own names, a set's and a dictionary's members in one order every run,
/// strings in quotes. Swift prints the members of a collection by their full type names, in hash order. A type that
/// describes itself keeps its own description.
@_documentation(visibility: internal)
public func _reportValue<Value>(_ value: Value) -> String {
    if let text = value as? String { return String(reflecting: text) }
    let mirror = Mirror(reflecting: value)
    func fields(_ children: Mirror.Children) -> String {
        children.map { child in
            let shown = _reportValue(child.value)
            guard let label = child.label, !label.hasPrefix(".") else { return shown }
            return label + ": " + shown
        }.joined(separator: ", ")
    }
    switch mirror.displayStyle {
    case .optional:
        return mirror.children.first.map { _reportValue($0.value) } ?? "nil"
    case .collection:
        return "[" + mirror.children.map { _reportValue($0.value) }.joined(separator: ", ") + "]"
    case .set:
        return "[" + _reportSorted(mirror.children.map(\.value), by: { $0 }).map(_reportValue).joined(separator: ", ") + "]"
    case .dictionary:
        let pairs = mirror.children.compactMap { child -> (key: Any, value: Any)? in
            let pair = Array(Mirror(reflecting: child.value).children)
            return pair.count == 2 ? (pair[0].value, pair[1].value) : nil
        }
        guard !pairs.isEmpty else { return "[:]" }
        return "[" + _reportSorted(pairs, by: \.key).map { _reportValue($0.key) + ": " + _reportValue($0.value) }
            .joined(separator: ", ") + "]"
    case .tuple:
        return "(" + fields(mirror.children) + ")"
    case .enum where !(value is CustomStringConvertible):
        guard let payload = mirror.children.first, let name = payload.label else { return String(describing: value) }
        let inner = Mirror(reflecting: payload.value)
        return name + (inner.displayStyle == .tuple ? "(" + fields(inner.children) + ")" : "(" + _reportValue(payload.value) + ")")
    case .struct where !(value is CustomStringConvertible):
        // `value as Any` asks for the dynamic type. A member arrives here as `Any`, and `type(of:)` on a generic
        // parameter bound to `Any` names `Any` itself.
        return "\(type(of: value as Any))(" + fields(mirror.children) + ")"
    default:
        return String(describing: value)
    }
}

/// The items in the order a report shows them: a `CaseIterable` id in the order its type lists its cases, a number by
/// value, and anything else by its text.
private func _reportSorted<Item>(_ items: [Item], by id: (Item) -> Any) -> [Item] {
    func positions<Cases: CaseIterable>(_: Cases.Type) -> [AnyHashable: Int] {
        Dictionary(Cases.allCases.enumerated().compactMap { position, value in
            (value as? AnyHashable).map { ($0, position) }
        }) { first, _ in first }
    }
    let listed: [AnyHashable: Int]
    if let first = items.first, let cases = type(of: id(first)) as? any CaseIterable.Type {
        listed = positions(cases)
    } else {
        listed = [:]
    }
    var ranked: [(position: Int, text: String, item: Item)] = items.map { item in
        let key = id(item)
        let position = (key as? AnyHashable).flatMap { listed[$0] } ?? Int.max
        return (position, _reportValue(key), item)
    }
    ranked.sort { lhs, rhs in
        if lhs.position != rhs.position { return lhs.position < rhs.position }
        return _reportOrder(lhs.text, rhs.text)
    }
    return ranked.map(\.item)
}

/// Numbers by value, so `2` comes before `10`; anything else by its text.
private func _reportOrder(_ lhs: String, _ rhs: String) -> Bool {
    func number(_ text: String) -> Int? { Int(text.prefix { $0 == "-" || $0.isNumber }) }
    if let left = number(lhs), let right = number(rhs), left != right { return left < right }
    return lhs < rhs
}

/// The ids of a claim made for each id, in one order. Two sets with the same members can list them in different
/// orders, and a report finds the failing id by its position.
@_documentation(visibility: internal)
public func _claimIds<Ids: Sequence>(_ ids: Ids) -> [Ids.Element] {
    _reportSorted(Array(ids)) { $0 }
}
