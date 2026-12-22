/// Which TLC graph a spool reads, and how it labels the graph's actions. `compare spool-tlc --kind` takes it as
/// `upstream`, `reference` or `native`, with `-unnamed` when every action is recorded under one label.
package struct SpoolKind: Hashable, Sendable {
    package enum Source: String, Sendable {
        /// TLC's graph of the spec SwiftTLA exported, compared with an upstream reference.
        case upstream
        /// TLC's graph of the upstream reference spec, which keeps the spec's own action names.
        case reference
        /// TLC's graph of the exported spec, compared with the native checker's graph.
        case native
    }

    package let source: Source
    /// Every action is recorded under one label, for a reference spec that names its steps only by its next-state
    /// relation.
    package let unnamedActions: Bool

    package init(_ source: Source, unnamedActions: Bool = false) {
        self.source = source
        self.unnamedActions = unnamedActions
    }

    package static let upstream = Self(.upstream)
    package static let reference = Self(.reference)
    package static let native = Self(.native)

    private static let unnamedSuffix = "-unnamed"

    /// The kind as `--kind` writes it.
    package var argument: String { source.rawValue + (unnamedActions ? Self.unnamedSuffix : "") }

    /// The kind `--kind` names, or `nil` for any other text.
    package init?(argument: String) {
        let unnamed = argument.hasSuffix(Self.unnamedSuffix)
        guard let source = Source(rawValue: unnamed ? String(argument.dropLast(Self.unnamedSuffix.count)) : argument)
        else { return nil }
        self.init(source, unnamedActions: unnamed)
    }
}
