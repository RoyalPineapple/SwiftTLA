/// A reference to a declaration of one kind, as its position in the model's list of that kind.
///
/// Names are resolved once, by the gate. After it, a reference is an ID, never a name string,
/// and an ID of one kind cannot be used where another kind is expected.
public struct ID<Kind>: Hashable, Sendable, Codable, Comparable {
    public let index: Int

    package init(_ index: Int) { self.index = index }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.index < rhs.index }
}

public enum FieldKind {}
public enum ConstantKind {}
public enum ParameterKind {}
public enum LocalKind {}
public enum HelperKind {}
public enum ActionKind {}
public enum MemberOfferKind {}
public enum SettingKind {}

/// A stored `var` of the model: one TLA+ variable.
public typealias FieldID = ID<FieldKind>
/// A `static let` of the model.
public typealias ConstantID = ID<ConstantKind>
/// An `@In` parameter of the action being read.
public typealias ParameterID = ID<ParameterKind>
/// A `let` in a body, or the variable a quantifier binds.
public typealias LocalID = ID<LocalKind>

/// An instance `let` without a value: whoever makes the model gives it.
public typealias SettingID = ID<SettingKind>
/// A computed property or a function of the model that gives a value and changes nothing.
public typealias HelperID = ID<HelperKind>
/// The action selected by an enabledness query.
public typealias ActionID = ID<ActionKind>
/// An operation queried within a member, independent of the holder’s action list.
public typealias MemberOfferID = ID<MemberOfferKind>

/// What something is called: the Swift name, and the TLA+ name if the author gave one with
/// `@TLAName`. Choosing the exported identifier is the writer's job.
public struct Name: Hashable, Sendable, Codable {
    public let swift: String
    public let tla: String?

    /// Use the same key as SwiftSyntax's identifier, preserving the original token in `swift`.
    package var unescapedSwift: String { Self.unescaped(swift) }

    /// The spelling used for lookup when a Swift keyword was written in backticks.
    package static func unescaped(_ name: String) -> String {
        guard name.count > 1, name.hasPrefix("`"), name.hasSuffix("`") else { return name }
        return String(name.dropFirst().dropLast())
    }

    /// Implicit fields yield to operators, generated storage also yields to explicit
    /// fields. Keep conflicts between authored fields intact for source diagnostics.
    package static func fieldSpellings(
        _ fields: [(spelling: String, explicit: Bool, storage: Model.Field.Storage)], reserving names: Set<String>
    ) -> [String] {
        let explicitNames = Set(fields.compactMap { $0.explicit ? $0.spelling : nil })
        var taken = names.union(fields.map(\.spelling))
        return fields.map { base, explicit, storage in
            guard !explicit, names.contains(base) || (storage != .state && explicitNames.contains(base)) else { return base }
            var suffix = 2
            while !taken.insert("\(base)\(suffix)").inserted { suffix += 1 }
            return "\(base)\(suffix)"
        }
    }

    /// An optional report label. Several declarations can share one.
    public let displayLabel: String?

    public init(_ swift: String, tla: String? = nil, displayLabel: String? = nil) {
        self.swift = swift
        self.tla = tla
        self.displayLabel = displayLabel
    }

    /// A report label is presentation: a digest that leaves out source spans (`omitsSourceSpans`) leaves it out too, so
    /// renaming a label keeps the model's identity.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(swift, forKey: .swift)
        try container.encodeIfPresent(tla, forKey: .tla)
        if encoder.userInfo[.omitsSourceSpans] as? Bool != true {
            try container.encodeIfPresent(displayLabel, forKey: .displayLabel)
        }
    }
}
extension ID: CodingKeyRepresentable {
    public var codingKey: any CodingKey { index.codingKey }
    public init?<Key: CodingKey>(codingKey: Key) {
        guard let index = Int(codingKey: codingKey) else { return nil }
        self.init(index)
    }
}
