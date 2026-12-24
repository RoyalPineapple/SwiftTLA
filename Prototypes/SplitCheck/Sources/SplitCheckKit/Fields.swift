import Foundation
import SwiftTLA

/// One state as a check report shows it: each field's name (`counter.rack`, `kitchen.inputs waiting`) and its value
/// as Swift prints it. This is `describeFieldsForReport` and `CheckReport.Step.state`.
public typealias Fields = [String: String]

extension StateMachine {
    /// The machine's current state, field by field.
    public var fields: Fields {
        get throws {
            Dictionary(try describeFieldsForReport(snapshot).map { ($0.name, $0.value) }, uniquingKeysWith: { first, _ in first })
        }
    }

    /// The claim's property, found by the name a report gives it: its Swift name (`rightSandwich`,
    /// `kitchen.neverOversold`), else its display or formal name (`NoUnacceptedMessage`).
    public static func property(named claim: String) -> Property? {
        claimSwiftNames.first { $0.value == claim }?.key
            ?? propertyDisplayNames.first { $0.value == claim }?.key
            ?? formalPropertyNames.first { $0.value == claim }?.key
    }

    /// The names of the claims a single state decides (invariants, including the built-in queue claims), as a report
    /// names them. Everything else the machine checks is a behaviour claim.
    public static var safetyClaimNames: Set<String> {
        Set(invariantProperties.compactMap { claimSwiftNames[$0] ?? propertyDisplayNames[$0] ?? formalPropertyNames[$0] })
    }

    /// Every claim the machine checks, as a report names it.
    public static var claimNames: Set<String> {
        Set(Property.allCases.compactMap { claimSwiftNames[$0] ?? propertyDisplayNames[$0] ?? formalPropertyNames[$0] })
    }
}

/// How a piece's state is compared with the full system's.
///
/// What `describeFieldsForReport` gives, at the start of the small deli:
///
///     holder (DeliWithKitchenStandIn)   full (Deli)                     member (KitchenHarness)
///     counter.self.rack                 counter.self.rack
///     counter.self.toGoWindow           counter.self.toGoWindow
///     kitchen.grill                     kitchen.self.grill              kitchen.self.grill
///     kitchen.rail                      kitchen.self.rail               kitchen.self.rail
///                                       kitchen.self.onHand             kitchen.self.onHand
///                                       kitchen.self.vanCalled          kitchen.self.vanCalled
///                                       kitchen.van.called, .stopsMade  kitchen.van.called, .stopsMade
///     kitchen.inputs waiting            kitchen.inputs waiting
///     kitchen.outputs waiting           kitchen.outputs waiting
///                                       kitchen.van.inputs waiting      kitchen.van.inputs waiting
///                                       kitchen.van.outputs waiting     kitchen.van.outputs waiting
///                                                                       self.door, self.deliveredParity, ...
///
/// A model's own fields are under `role.self.` only when the model has members of its own: the real kitchen holds
/// the van, its stand-in does not, so the same field is `kitchen.self.rail` in one and `kitchen.rail` in the other.
/// So a name is compared without its `self` parts (`fieldPath`): `kitchen.rail`, `counter.rack`, `door`. The pieces
/// keep the full system's roles, so after that a field has the same path on both sides, and the projection is the
/// paths both have. A field only one side has (`kitchen.onHand` in the full system, `door` in the harness) is left
/// out. Values print without type names (`[one, two, three]`, `empty`), but a value that names a stand-in type is
/// renamed before it is compared: `CounterWithKitchenStandIn` becomes `Counter`, `KitchenStandIn` becomes `Kitchen`
/// (see `standInRenaming(member:)`).
public struct Projection: Sendable, Equatable {
    /// The fields compared, by name.
    public let names: Set<String>
    /// Text replacements made in the piece's values, in order.
    public let renaming: [Renaming]

    public struct Renaming: Sendable, Equatable {
        public let from: String
        public let to: String
        public init(_ from: String, to: String) {
            self.from = from
            self.to = to
        }
    }

    public init(names: Set<String>, renaming: [Renaming] = []) {
        self.names = names
        self.renaming = renaming
    }

    /// The field paths that a piece's state and the full system's state both have.
    public static func shared(piece: Fields, full: Fields, renaming: [Renaming] = []) -> Projection {
        Projection(names: Set(piece.keys.map(fieldPath)).intersection(full.keys.map(fieldPath)), renaming: renaming)
    }

    /// A piece's state by field path, renamed and cut to the shared fields.
    public func piece(_ fields: Fields) -> Fields {
        var result: Fields = [:]
        for (name, value) in fields where names.contains(fieldPath(name)) {
            var renamed = value
            for rename in renaming { renamed = renamed.replacingOccurrences(of: rename.from, with: rename.to) }
            result[fieldPath(name)] = renamed
        }
        return result
    }

    /// A full system's state by field path, cut to the shared fields.
    public func full(_ fields: Fields) -> Fields {
        var result: Fields = [:]
        for (name, value) in fields where names.contains(fieldPath(name)) { result[fieldPath(name)] = value }
        return result
    }
}

/// A report's field name without its `self` parts: `kitchen.self.rail` and `kitchen.rail` are both `kitchen.rail`,
/// `self.door` is `door`. `self` is a keyword, so no role or field has that name.
public func fieldPath(_ name: String) -> String {
    name.split(separator: ".", omittingEmptySubsequences: false).filter { $0 != "self" }.joined(separator: ".")
}

/// The renaming that undoes split-gen's names for the wall to `member`: `XWith<member>StandIn` is `X`, and
/// `<member>StandIn` is `member`.
public func standInRenaming(member: String) -> [Projection.Renaming] {
    [Projection.Renaming("With\(member)StandIn", to: ""), Projection.Renaming("\(member)StandIn", to: member)]
}
