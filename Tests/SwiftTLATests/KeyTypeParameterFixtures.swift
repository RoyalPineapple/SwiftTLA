import Foundation
import SwiftParser
import SwiftSyntax
import SwiftTLA
import SwiftTLAMacros
import Testing

/// A model generic over its keys. `insert` adds one configured key to `seen` and to the end of `last`,
/// once. Its states are the sequences of distinct keys.
@TLAModel
enum KeyedVisit<Key: TLAKey> {
    struct Configuration: Sendable {
        let keys: Set<Key>
    }

    struct State {
        var seen: Set<Key> = []
        var last: [Key] = []
    }

    enum Action: Hashable, Sendable {
        case insert(key: Key)
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self) { state, config in
            Do(Action.Label.insert, over: config.keys) { key in
                Guard(!state.seen.contains(key))
                Assign(state.seen, to: state.seen.inserting(key))
                Assign(state.last, to: state.last.appending(key))
            }
            Invariant("seenIsConfigured") { state.seen.isSubset(of: config.keys) }
            Invariant("lastIsSeen") { state.last.count == state.seen.count }
        }
    }
}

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

/// This file, which holds the source the compiler reads.
let keyTypeParameterFixtures = URL(fileURLWithPath: #filePath)

/// The source of `KeyedVisit`, as the macro reads it.
let keyedVisitSource: String = {
    let file = (try? String(contentsOf: keyTypeParameterFixtures, encoding: .utf8)) ?? ""
    let declaration = Parser.parse(source: file).statements.compactMap { $0.item.as(EnumDeclSyntax.self) }
        .first { $0.name.text == "KeyedVisit" }
    return declaration?.trimmedDescription ?? ""
}()

/// The model declaration in `source`.
func modelDeclaration(_ source: String) throws -> EnumDeclSyntax {
    try #require(Parser.parse(source: source).statements.compactMap { $0.item.as(EnumDeclSyntax.self) }.first)
}

/// `keyedVisitSource` with `original` replaced by `replacement`, which must occur in it.
func keyedVisit(replacing original: String, with replacement: String) throws -> String {
    try #require(keyedVisitSource.contains(original), "\(original)")
    return keyedVisitSource.replacingOccurrences(of: original, with: replacement)
}
