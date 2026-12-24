/// Which TLC graph a spool reads, and how it labels the graph's actions. `compare spool-tlc --kind` takes it as
/// `upstream`, `reference` or `native`, with `-merged` when actions are labeled as the case's reference names them.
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
    /// Actions are labeled as the case's reference spec names them: the port catalog lists the cases whose reference
    /// names all or some of its steps only by its next-state relation, and those steps are recorded under one label.
    package let mergedActions: Bool

    package init(_ source: Source, mergedActions: Bool = false) {
        self.source = source
        self.mergedActions = mergedActions
    }

    package static let upstream = Self(.upstream)
    package static let reference = Self(.reference)
    package static let native = Self(.native)

    private static let mergedSuffix = "-merged"

    /// The kind as `--kind` writes it.
    package var argument: String { source.rawValue + (mergedActions ? Self.mergedSuffix : "") }

    /// The kind `--kind` names, or `nil` for any other text.
    package init?(argument: String) {
        let merged = argument.hasSuffix(Self.mergedSuffix)
        guard let source = Source(rawValue: merged ? String(argument.dropLast(Self.mergedSuffix.count)) : argument)
        else { return nil }
        self.init(source, mergedActions: merged)
    }
}
