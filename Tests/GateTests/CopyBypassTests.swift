import Foundation
import SwiftTLAGateCore
import Testing

/// A copy's service bindings come from the constructor calls written in place into its dictionary. A copy put in any
/// other way could be written with one service and run with another. `#check` needs the gate's record, so the gate's
/// refusal is what keeps such a model from being checked, or built with the gate plugin.
struct CopyBypassTests {
    static let cases = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("CopyBypassCases")

    private static func read(_ name: String) throws -> (file: String, source: String) {
        let url = cases.appendingPathComponent(name + ".swift")
        return (url.path, try String(contentsOf: url, encoding: .utf8))
    }

    private static func check(_ name: String) throws -> (source: String, result: Gate.Result) {
        let own = try read(name)
        return (own.source, Gate.check(sources: [try read("Models"), own], copies: ["ms": 2]))
    }

    /// The lines that put the copy written with `svc2`: `addB`'s body and every line that names `$svc2` in a call.
    private static func bypassLines(_ source: String) -> Set<Int> {
        let lines = source.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var found: Set<Int> = []
        var inside = false
        for (index, line) in lines.enumerated() {
            if line.contains("func addB") { inside = true; continue }
            if inside, line.contains("usedB = true") { inside = false }
            if inside || line.contains("(svc: \\Self.$svc2)") { found.insert(index + 1) }
        }
        return found
    }

    /// The bypasses of the third review of PR 625 (soundness/review-625c): the `@TLAModel` macro accepts each, and
    /// before the gate's own read a check routed the copy written with `svc2` to `svc`. The gate refuses each at the
    /// write, so there is no record and no check.
    @Test("A copy put in a way other than a constructor in place is refused at the write", arguments: [
        "YKeyPathSub", "YKeyPathWhole", "YKeyPathVar", "YDotSelfInsert", "YDotSelf", "YDotSelfOpt", "YSwapDotSelf",
        "YTuple", "YTupleKeyed", "YParenSelf", "YSelfSelf", "YSelfAlias", "YInoutSelf", "YLocalFunc", "YClosureSelf",
        "YExtension", "YUnderscore", "ZKeyPathDoor", "ZParenSelf", "ZVarDoor", "ZSelfAlias"
    ])
    func bypassRefused(_ name: String) throws {
        let (source, result) = try Self.check(name)
        #expect(!result.models.contains { $0.name.swift == name }, "the gate accepts \(name)")
        let errors = result.diagnostics.filter { $0.severity == .error && $0.span.file.hasSuffix("/\(name).swift") }
        let lines = Self.bypassLines(source)
        #expect(errors.contains { lines.contains($0.line) }, "\(name): \(result.diagnostics)")
    }

    /// The same model with both copies written with `svc` is read: the refusals above come from the bypass alone.
    @Test func controlAccepted() throws {
        let (_, result) = try Self.check("ZControl")
        #expect(result.diagnostics.filter { $0.severity == .error }.isEmpty, "\(result.diagnostics)")
        #expect(result.models.contains { $0.name.swift == "ZControl" })
    }

    /// The forms the second review of PR 625 found (soundness/review-611-625b), on owned copies of a caller with a link.
    /// `reopen`'s body starts on line 22.
    private static func hall(_ reopen: String, _ helpers: String = "") -> String {
        """
        @TLAModel struct Desk {
            private(set) var issued = 0
            @Action mutating func issue() { issued = 1 }
        }
        @TLAModel struct Caller {
            @Linked var desk: Desk
            private(set) var got = 0
            @Action mutating func ask() throws { try $desk.send(.issue) }
            @Action mutating func poke() { got = 1 }
        }
        @TLAModel struct Hall {
            @Linked var desk = Desk()
            @Linked var back = Desk()
            @Owned private(set) var callers: [MemberID<Caller>: Caller] = [:]
            private(set) var usedBack = false
            @Action mutating func open(_ id: MemberID<Caller>) throws {
                try #when(callers[id] == nil)
                callers[id] = Caller(desk: \\Self.$desk)
            }
            @Action mutating func reopen(_ id: MemberID<Caller>, _ other: MemberID<Caller>) throws {
                try #when(callers[id] == nil)
                \(reopen)
            }
        \(helpers)
        }
        """
    }

    private static let back = "Caller(desk: \\Self.$back)"
    private static let build = "    private func build(desk: KeyPath<Hall, LinkedDoor<Desk>>) -> Caller { Caller(desk: \\Self.$back) }"
    private static let put = """
            private static func put(_ all: inout [MemberID<Caller>: Caller], _ id: MemberID<Caller>, _ made: Caller) {
                all[id] = made
            }
        """

    @Test("A copy with links put in other than by its constructor in place is refused in reopen", arguments: [
        ("let made = \(back)\n        callers[id] = made", ""),
        ("callers[id] = usedBack ? Caller(desk: \\Self.$desk) : \(back)", ""),
        ("callers[id] = callers[id] ?? \(back)", ""),
        ("callers[id] = \(back) as Caller", ""),
        ("callers[id] = build(desk: \\Self.$desk)", build),
        ("callers[id] = Caller.make(desk: \\Self.$back)", ""),
        ("callers[id] = callers[other]", ""),
        ("callers[id] = callers.values.first", ""),
        ("callers.merge([id: \(back)]) { old, _ in old }", ""),
        ("callers.updateValue(\(back), forKey: id)", ""),
        ("var all = callers\n        all[id] = \(back)\n        callers = all", ""),
        ("callers = [id: \(back)]", ""),
        ("self.callers = [:]", ""),
        ("try callers[id, default: \(back)].poke()", ""),
        ("Self.put(&callers, id, \(back))", put),
        ("callers[id]? = \(back)", ""),
        ("callers[id]! = \(back)", ""),
        ("callers[id] = (\(back))", "")
    ])
    func indirectRefused(_ reopen: String, _ helpers: String) {
        let result = Gate.check(source: Self.hall(reopen, helpers), file: "Hall.swift", copies: ["callers": 1])
        #expect(!result.models.contains { $0.name.swift == "Hall" })
        let body = 22..<(22 + reopen.split(separator: "\n").count)
        #expect(result.diagnostics.contains { $0.severity == .error && body.contains($0.line) }, "\(result.diagnostics)")
    }

    /// The gate reads only the plain spelling: `self.callers[id] = …` and a constructor in parentheses are refused too.
    @Test("Writing a copy in place, taking one out, and calling a copy are read", arguments: [
        "callers[id] = Caller(desk: \\Self.$desk)\n        try callers[id]?.poke()",
        "callers[id] = Caller(desk: \\Self.$desk)\n        callers[other] = nil"
    ])
    func directAccepted(_ reopen: String) {
        let result = Gate.check(source: Self.hall(reopen), file: "Hall.swift", copies: ["callers": 1])
        #expect(result.diagnostics.filter { $0.severity == .error }.isEmpty, "\(result.diagnostics)")
    }
}
