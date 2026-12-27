import Foundation
@testable import SwiftTLA
import Testing

/// Why the new checker, the link composer over the one model protocol, cannot take a shape yet. It never falls back to
/// the system machine: a shape it cannot take is listed here, and the test fails when that changes either way.
enum ComposerGap: String, Error, Sendable, CaseIterable {
    /// The top model is not a `_LinkedComposable`: the macro wrote no composer view of it. A holder of links with owned
    /// copies is one (`WiredSystemSyntax.System.holdsOnlyLinked` takes no owned copies yet): the T_OC and WL_OC shapes
    /// whose copies hold or need a link.
    case notComposable
    /// The top is composable, but some member, at any depth, is not (`_LinkWiring.unread`): among them a member that
    /// holds links and owned copies, which has no composer view yet (the WO_OC shapes, and T_OC and WL_OC shapes whose
    /// copies hold a link).
    case memberNotComposable
    /// The top's inputs name members by id (`add(_ id:)`): the composer has no pool of ids to try.
    case copiesNeedIDs
}

/// A shape as the new checker explores it: the composer's graph of the top model's own composer view, or why there is
/// none.
struct ComposedCase: Sendable, CustomTestStringConvertible {
    let name: String
    /// The listed reason the composer cannot take it, if any.
    let gap: ComposerGap?
    /// The composer's graph, with each state as the composer writes it and each edge with its step's name.
    let explored: @Sendable () throws -> Result<ComposedGraph, ComposerGap>
    var testDescription: String { name }

    /// The composer's graph in `ShapeGraph`'s form: unlabelled edges, no copy ids.
    func graph() throws -> Result<ShapeGraph, ComposerGap> { try explored().map(\.observed) }

    /// A shape whose top, and the inputs it takes from outside, `make` builds.
    init(_ name: String, gap: ComposerGap? = nil, _ make: @escaping @Sendable () -> (top: Any, inputs: [Any])) {
        self.name = name
        self.gap = gap
        explored = {
            let (top, inputs) = make()
            return try ComposedTop.graph(top, inputs: inputs)
        }
    }

    /// A shape the composer cannot try at all, for `gap`.
    init(_ name: String, gap: ComposerGap) {
        self.name = name
        self.gap = gap
        explored = { .failure(gap) }
    }
}

/// The composer's graph of a shape: each state as the composer writes it (`LinkedComposition.formal`), the starts, and
/// each edge with the name of its step.
struct ComposedGraph {
    let records: [TLARecord]
    let starts: Set<Int>
    let edges: [(from: Int, step: String, to: Int)]

    var observed: ShapeGraph {
        ShapeGraph(states: records.map(ShapeGraph.observe(composed:)), starts: starts, edges: edges.map { ($0.from, $0.to) })
    }

    func strict(_ detail: StrictShapeGraph.Detail) -> StrictShapeGraph {
        StrictShapeGraph(composed: records, starts: starts, edges: edges, detail: detail)
    }
}

enum ComposedTop {
    /// The composer's graph of `top` and everything it links, each state observed as the composer writes it.
    static func graph(_ top: Any, inputs: [Any]) throws -> Result<ComposedGraph, ComposerGap> {
        guard let top = top as? any _LinkedComposable else { return .failure(.notComposable) }
        return try open(top, inputs)
    }

    private static func open<Top: _LinkedComposable>(_ top: Top, _ inputs: [Any]) throws -> Result<ComposedGraph, ComposerGap> {
        // An input is the top's own action, as its holder would send it, or already one of its inputs.
        let typed = try inputs.map { input in
            if let action = input as? Top._Action { return Top._linkedInput(action) }
            return try #require(input as? Top._Input, "\(input) is not an input of \(Top.self)")
        }
        guard let composition = LinkedComposition(composing: top, inputs: typed) else { return .failure(.memberNotComposable) }
        // The composer tries every input in every state it reaches, so `inputs` must be every action of the top with
        // every argument in its domain: the catalog gives each action with each id of the pool. A missing one shows as
        // a label TLC has and the composer lacks.
        let explored = try composition.explore()
        return .success(ComposedGraph(records: explored.states.map(composition.formal), starts: Set(explored.starts),
                                      edges: explored.edges.map { ($0.from, $0.step, $0.to) }))
    }
}

/// How a shape's child process ends: the composer's graph is TLC's, differs from it, or the composer cannot take the
/// shape for the reason with that raw value. A crash ends it with a signal and fails only that shape.
enum ComposedOutcome {
    static let matches: CInt = 100
    static let differs: CInt = 101
    static func missing(_ gap: ComposerGap) -> CInt { 110 + CInt(ComposerGap.allCases.firstIndex(of: gap)!) }
}

@Suite("Every composition shape on the new checker gives TLC's graph, or is listed as missing")
struct ComposedShapeTests {
    /// Each shape runs in a child process of its own, so that a shape that traps fails alone.
    @Test(arguments: composedShapes)
    func composedShape(_ shape: ComposedCase) async {
        let expected = shape.gap.map(ComposedOutcome.missing) ?? ComposedOutcome.matches
        let name: String = shape.name
        // Every way the child ends counts as a failure, so the result, and what the child wrote, comes back for a
        // trap too: the child's own outcomes are exit codes that are never 0.
        let ended = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            [name = name as String] in
            exit(try ComposedShapeTests.outcome(of: name))
        }
        guard let result = ended else { return Self.record("\(name) error exit 0") }
        // Exactly one report line per shape, whatever happened to it: the child's own line, or how it ended.
        let said = String(decoding: result.standardErrorContent, as: UTF8.self).split(separator: "\n")
        let last = said.last { $0.contains("Fatal error") || $0.contains("error:") } ?? said.last ?? ""
        switch result.exitStatus {
        case .exitCode(let code):
            let own = said.last { $0.hasPrefix(name + " ") }
            Self.record(own.map(String.init) ?? "\(name) error exit \(code): \(last)")
            #expect(code == expected, "\(name): outcome \(code), listed as \(expected)")
        case .signal(let signal):
            Self.record("\(name) crash signal \(signal): \(last)")
            Issue.record("\(name) trapped: \(last)")
        @unknown default:
            Self.record("\(name) ended \(result.exitStatus)")
            Issue.record("\(name) ended with \(result.exitStatus)")
        }
    }

    /// The shape's outcome, with a line on standard error saying what it found, which the parent puts in the report.
    static func outcome(of name: String) throws -> CInt {
        let shape = try #require(composedShapes.first { $0.name == name }, "no shape \(name)")
        let line: String
        let code: CInt
        switch try shape.explored() {
        case .failure(let gap):
            line = "\(name) missing \(gap.rawValue)"
            code = ComposedOutcome.missing(gap)
        case .success(let explored):
            let held = try #require(try ShapeFiles.golden(name), "no TLC graph for \(name)")
            let graph = explored.observed, expected = try ShapeGraph(held: held)
            // The old comparison, kept in the line so a change of verdict is visible: unlabelled, ids dropped.
            let loose = graph.isIsomorphic(to: expected)
            // The verdict: labelled edges and copy ids kept, messages compared by content.
            let strict = explored.strict(.contents).mismatch(with: try StrictShapeGraph(held: held, detail: .contents))
            let lengths = explored.strict(.lengths).mismatch(with: try StrictShapeGraph(held: held, detail: .lengths))
            line = "\(name) \(strict == nil ? "matches" : "differs") composer=\(graph.states.count)/\(graph.edgeCount) "
                + "tlc=\(expected.states.count)/\(expected.edgeCount) loose=\(loose ? "matches" : "differs") "
                + "lengths=\(lengths == nil ? "matches" : "differs") strict=\(strict ?? "matches")"
                + (lengths.map { " lengthsWhy=\($0)" } ?? "")
            code = strict == nil ? ComposedOutcome.matches : ComposedOutcome.differs
        }
        FileHandle.standardError.write(Data((line + "\n").utf8))
        return code
    }

    /// Appends `line` to the report file that `COMPOSED_SHAPES_REPORT` names, when it is set, in one write to a file
    /// opened for appending, so that lines from children running at once never mix.
    static func record(_ line: String) {
        guard let path = ProcessInfo.processInfo.environment["COMPOSED_SHAPES_REPORT"] else { return }
        let file = open(path, O_WRONLY | O_APPEND | O_CREAT, 0o644)
        guard file >= 0 else { return }
        defer { close(file) }
        let bytes = Array((line + "\n").utf8)
        _ = bytes.withUnsafeBytes { write(file, $0.baseAddress, $0.count) }
    }
}
