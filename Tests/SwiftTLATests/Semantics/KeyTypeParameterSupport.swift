import Foundation
import SwiftParser
import SwiftSyntax
import SwiftTLA
import Testing

/// An app's own key type. It conforms to `TLAKey` with one empty extension: its formal value is its raw value.
struct ModuleName: RawRepresentable, Hashable, Sendable {
    let rawValue: String
}

extension ModuleName: TLAKey {}

/// The states of `KeyedVisit` over `count` keys, counted by hand: a state is a sequence of distinct
/// keys, in the order they were inserted, and `seen` is its set. There are `count! / (count - k)!`
/// sequences of length `k`.
func keyedVisitStateCount(keys count: Int) -> Int {
    (0...count).reduce(0) { total, length in
        total + (0..<length).reduce(1) { product, index in product * (count - index) }
    }
}

let keyTypeParameterFixtures = testSourceFile("KeyTypeParameterFixtures.swift")

/// The source of `KeyedVisit`, as the macro reads it.
let keyedVisitSource: String = {
    let file = (try? String(contentsOf: keyTypeParameterFixtures, encoding: .utf8)) ?? ""
    let declaration = Parser.parse(source: file).statements.compactMap { $0.item.as(StructDeclSyntax.self) }
        .first { $0.name.text == "KeyedVisit" }
    return declaration?.trimmedDescription ?? ""
}()

/// The model declaration in `source`.
func modelDeclaration(_ source: String) throws -> StructDeclSyntax {
    try #require(Parser.parse(source: source).statements.compactMap { $0.item.as(StructDeclSyntax.self) }.first)
}

/// `keyedVisitSource` with `original` replaced by `replacement`, which must occur in it.
func keyedVisit(replacing original: String, with replacement: String) throws -> String {
    try #require(keyedVisitSource.contains(original), "\(original)")
    return keyedVisitSource.replacingOccurrences(of: original, with: replacement)
}
