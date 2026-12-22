import SwiftTLAGateCore
import Testing

/// The gate and the macros read a model's marks from the struct's own body. A mark in an extension, in the model's
/// file or another, would be read by neither, so it is refused at the mark.
struct ExtensionMarkTests {
    private static let model = """
        @TLAModel struct Counter {
            private(set) var count = 0
            @Action mutating func tick() { count += 1 }
        }
        """

    static let members: [(mark: String, member: String)] = [
        ("Action", "@Action mutating func reset() { count = 0 }"),
        ("Step", "@Step private mutating func advance() { count += 1 }"),
        ("Process", "@Process private static func run() async throws {}"),
        ("Outputs", "@Outputs(of: \\Self.child) private mutating func said(_ output: Out) {}"),
        ("Invariant", "@Invariant var small: Bool { count < 3 }"),
        ("Reachable", "@Reachable var two: Bool { count == 2 }"),
        ("Eventually", "@Eventually var three: Bool { count == 3 }"),
        ("AlwaysEventually", "@AlwaysEventually var zero: Bool { count == 0 }"),
        ("EventuallyAlways", "@EventuallyAlways var settles: Bool { count == 3 }"),
        ("LeadsTo", "@LeadsTo(from: \\Self.started) var finishes: Bool { count == 3 }"),
        ("Temporal", "@Temporal var grows: TemporalProperty { .always(true) }"),
        ("Constraint", "@Constraint var bounded: Bool { count < 4 }"),
        ("ActionConstraint", "@ActionConstraint func allowed(next: Self) -> Bool { true }"),
        ("Assumption", "@Assumption var holds: Bool { true }"),
        ("Fairness", "@Fairness func fair(_ id: Int) -> Bool { true }"),
        ("Symmetry", "@Symmetry var ids: Set<Int> { [] }"),
        ("StateView", "@StateView var view: Int { count }"),
        ("Refinement", "@Refinement var spec: Int { count }"),
        ("Fair", "@Fair mutating func push() { count += 1 }"),
        ("Unfair", "@Unfair private mutating func slip() { count += 1 }"),
        ("SwiftTLAMacros.Action", "@SwiftTLAMacros.Action mutating func clear() { count = 0 }")
    ]

    private static func message(_ mark: String) -> String {
        "SwiftTLA reads @\(mark.split(separator: ".").last.map(String.init) ?? mark) only in the @TLAModel struct's own body, "
            + "not in an extension. Move this into the struct."
    }

    private static func extending(_ member: String) -> String {
        "extension Counter {\n    \(member)\n}"
    }

    @Test("A mark in an extension in the model's file is refused at the mark", arguments: members)
    func sameFile(_ mark: String, member: String) {
        let found = Gate.check(source: Self.model + "\n" + Self.extending(member), file: "Counter.swift").diagnostics
        let refusal = found.first { $0.message == Self.message(mark) }
        #expect(refusal?.line == 6, "\(found)")
        #expect(refusal?.column == 5, "\(found)")
    }

    @Test("A mark in an extension in another file is refused at the mark", arguments: members)
    func otherFile(_ mark: String, member: String) {
        let found = Gate.check(sources: [("Counter.swift", Self.model), ("Counter+More.swift", Self.extending(member))]).diagnostics
        let refusal = found.first { $0.message == Self.message(mark) }
        #expect(refusal?.span.file == "Counter+More.swift", "\(found)")
        #expect(refusal?.line == 2, "\(found)")
    }

    @Test("An outputs enum and a plain helper may sit in a model's extension")
    func plainMembersAccepted() {
        let found = Gate.check(sources: [
            ("Counter.swift", Self.model),
            ("Counter+More.swift", "extension Counter {\n    @Outputs enum Said: Hashable, Sendable { case ticked }\n    static let limit = 3\n}")
        ]).diagnostics
        #expect(!found.contains { $0.message.contains("not in an extension") }, "\(found)")
    }
}
