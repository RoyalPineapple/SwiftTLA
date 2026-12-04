import SwiftSyntax

/// Resolve a helper's declared parameters against the values actually available at its call.
func nativeActionCaptures<Value>(
    _ part: FunctionDeclSyntax?, from available: [Value], named name: (Value) -> String
) -> [Value]? {
    guard let part else { return nil }
    let parameters = part.signature.parameterClause.parameters
    let names = parameters.compactMap { $0.secondName?.text }
    guard names.count == parameters.count, names.suffix(2) == ["updates", "emit"] else { return nil }
    let wanted = Set(names.dropLast(2))
    let selected = available.filter { wanted.contains(name($0)) }
    return selected.map(name).elementsEqual(names.dropLast(2)) ? selected : nil
}
