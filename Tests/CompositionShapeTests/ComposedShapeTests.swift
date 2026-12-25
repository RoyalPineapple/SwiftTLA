import Foundation
@testable import SwiftTLA
import Testing

/// Why the new checker, the link composer over the one model protocol, cannot take a shape yet. It never falls back to
/// the system machine: a shape it cannot take is listed here, and the test fails when that changes either way.
enum ComposerGap: String, Error, Sendable {
    /// The top model is not a `_LinkedComposable`: the macro wrote no composer view of it.
    case notComposable
    /// The top is composable, but some member, at any depth, is not (`_LinkWiring.unread`).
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
    let graph: @Sendable () throws -> Result<ShapeGraph, ComposerGap>
    var testDescription: String { name }

    /// A shape whose top, and the inputs it takes from outside, `make` builds.
    init(_ name: String, gap: ComposerGap? = nil, _ make: @escaping @Sendable () -> (top: Any, inputs: [Any])) {
        self.name = name
        self.gap = gap
        graph = {
            let (top, inputs) = make()
            return try ComposedTop.graph(top, inputs: inputs)
        }
    }

    /// A shape the composer cannot try at all, for `gap`.
    init(_ name: String, gap: ComposerGap) {
        self.name = name
        self.gap = gap
        graph = { .failure(gap) }
    }
}

enum ComposedTop {
    /// The composer's graph of `top` and everything it links, each state observed as the composer writes it.
    static func graph(_ top: Any, inputs: [Any]) throws -> Result<ShapeGraph, ComposerGap> {
        guard let top = top as? any _LinkedComposable else { return .failure(.notComposable) }
        return try open(top, inputs)
    }

    private static func open<Top: _LinkedComposable>(_ top: Top, _ inputs: [Any]) throws -> Result<ShapeGraph, ComposerGap> {
        // An input is the top's own action, as its holder would send it, or already one of its inputs.
        let typed = try inputs.map { input in
            if let action = input as? Top._Action { return Top._linkedInput(action) }
            return try #require(input as? Top._Input, "\(input) is not an input of \(Top.self)")
        }
        guard let composition = LinkedComposition(composing: top, inputs: typed) else { return .failure(.memberNotComposable) }
        let explored = composition.explore()
        let states = explored.states.map { ShapeGraph.observe(composed: composition.formal($0)) }
        return .success(ShapeGraph(states: states, starts: Set(explored.starts), edges: explored.edges.map { ($0.from, $0.to) }))
    }
}

@Suite("Every composition shape on the new checker gives TLC's graph, or is listed as missing")
struct ComposedShapeTests {
    @Test(arguments: composedShapes)
    func composedShape(_ shape: ComposedCase) throws {
        let found = try shape.graph()
        if ProcessInfo.processInfo.environment["COMPOSED_SHAPES_REPORT"] != nil { try report(shape, found) }
        switch (shape.gap, found) {
        case (nil, .success(let graph)):
            let expected = try #require(try ShapeFiles.golden(shape.name).map(ShapeGraph.init(held:)),
                                        "no TLC graph for \(shape.name)")
            #expect(graph.isIsomorphic(to: expected), """
                \(shape.name): composer \(graph.states.count) states, \(graph.edgeCount) edges; \
                TLC \(expected.states.count) states, \(expected.edgeCount) edges
                """)
        case (nil, .failure(let gap)):
            Issue.record("\(shape.name): the composer cannot take it (\(gap)); list it or fix it")
        case (let listed?, .success):
            Issue.record("\(shape.name) is listed as \(listed) but the composer takes it now: remove it from the list")
        case (let listed?, .failure(let gap)):
            #expect(listed == gap, "\(shape.name): listed as \(listed), but the composer says \(gap)")
        }
    }

    /// One line per shape for the count: matched, differs, or the composer's reason, to the file the variable names.
    private func report(_ shape: ComposedCase, _ found: Result<ShapeGraph, ComposerGap>) throws {
        let line: String
        switch found {
        case .failure(let gap): line = "\(shape.name) missing \(gap.rawValue)"
        case .success(let graph):
            if let expected = try ShapeFiles.golden(shape.name).map(ShapeGraph.init(held:)) {
                line = graph.isIsomorphic(to: expected)
                    ? "\(shape.name) matches \(graph.states.count)"
                    : "\(shape.name) differs composer=\(graph.states.count)/\(graph.edgeCount) tlc=\(expected.states.count)/\(expected.edgeCount)"
            } else {
                line = "\(shape.name) noGolden \(graph.states.count)"
            }
        }
        let path = ProcessInfo.processInfo.environment["COMPOSED_SHAPES_REPORT"]!
        let handle = FileHandle(forWritingAtPath: path) ?? {
            _ = FileManager.default.createFile(atPath: path, contents: nil)
            return FileHandle(forWritingAtPath: path)!
        }()
        handle.seekToEndOfFile()
        handle.write(Data((line + "\n").utf8))
        try handle.close()
    }
}
