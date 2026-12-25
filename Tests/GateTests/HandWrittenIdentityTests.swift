import SwiftTLAGateCore
import Testing

/// The fingerprint search compares states with Swift's `==` and `hash`. A type in a model's state that brings its
/// own can merge states the export tells apart, so the gate refuses it however it is spelled and wherever it is.
struct HandWrittenIdentityTests {
    static let pts = """
        import SwiftTLA
        @TLAModel struct Pts {
            struct Pt: Hashable, Sendable { let x: Int }
            private(set) var a: Pt = Pt(x: 0)
            @Action mutating func move() { if a.x < 2 { a = Pt(x: a.x + 1) } }
        }
        """

    /// The review's Pts: `==` and `hash` come from `@_implements` in another file's extension.
    @Test func ptsWithImplementsInAnotherFileIsRefused() throws {
        let ext = """
            import SwiftTLA
            extension Pts.Pt {
                @_implements(Equatable, ==(_:_:)) static func same(_ a: Pts.Pt, _ b: Pts.Pt) -> Bool { true }
                @_implements(Hashable, hash(into:)) func h(into hasher: inout Hasher) {}
            }
            """
        let result = Gate.check(sources: [("Models.swift", Self.pts), ("Ext.swift", ext)])
        #expect(result.models.isEmpty)
        #expect(result.diagnostics.map(\.message) == [
            "`Pts.Pt` has a hand-written `==` through `@_implements`; remove it and let Swift synthesize it.",
            "`Pts.Pt` has a hand-written `hash(into:)` through `@_implements`; remove it and let Swift synthesize it.",
        ])
    }

    @Test(arguments: [
        ("static func == (l: Pt, r: Pt) -> Bool { true }", "`Pt` has a hand-written `==`; remove it and let Swift synthesize it."),
        ("func hash(into hasher: inout Hasher) {}", "`Pt` has a hand-written `hash(into:)`; remove it and let Swift synthesize it."),
        ("func `hash`(`into` hasher: inout Hasher) {}", "`Pt` has a hand-written `hash(into:)`; remove it and let Swift synthesize it."),
        ("var hashValue: Int { 0 }", "`Pt` has a hand-written `hashValue`; remove it and let Swift synthesize it."),
        ("var `hashValue`: Int { 0 }", "`Pt` has a hand-written `hashValue`; remove it and let Swift synthesize it."),
        ("@`_implements`(Equatable, ==(_:_:)) static func same(_ a: Pt, _ b: Pt) -> Bool { true }",
            "`Pt` has a hand-written `==` through `@_implements`; remove it and let Swift synthesize it."),
    ] as [(String, String)])
    func aNestedStateTypeWithItsOwnIdentityIsRefused(member: String, message: String) throws {
        let source = """
            @TLAModel struct M {
                struct Pt: Hashable, Sendable { let x: Int
                    \(member)
                }
                private(set) var a: Pt = Pt(x: 0)
                @Action mutating func move() { if a.x < 2 { a = Pt(x: a.x + 1) } }
            }
            """
        let result = Gate.check(source: source, file: "M.swift")
        #expect(result.models.isEmpty)
        #expect(result.diagnostics.map(\.message) == [message])
    }

    /// A protocol extension that supplies `==` reaches every type that conforms.
    @Test func aProtocolExtensionSupplyingEqualityIsRefused() throws {
        let source = """
            protocol Same {}
            extension Same { static func == (l: Self, r: Self) -> Bool { true } }
            @TLAModel struct M {
                struct Pt: Hashable, Sendable, Same { let x: Int }
                private(set) var a: Pt = Pt(x: 0)
                @Action mutating func move() { if a.x < 2 { a = Pt(x: a.x + 1) } }
            }
            """
        let result = Gate.check(source: source, file: "M.swift")
        #expect(result.models.isEmpty)
        #expect(result.diagnostics.map(\.message) == ["`Same` has a hand-written `==`; remove it and let Swift synthesize it."])
    }

    @Test func synthesizedIdentityIsAccepted() throws {
        let source = """
            @TLAModel struct M {
                struct Pt: Hashable, Sendable { let x: Int }
                enum Tag: Hashable, Sendable, CaseIterable { case red, blue }
                private(set) var a: Pt = Pt(x: 0)
                private(set) var held: Set<Tag> = []
                @Action mutating func move() { if a.x < 2 { a = Pt(x: a.x + 1) } }
                @Action mutating func add(_ t: Tag) { if held.count < 2 { held.insert(t) } }
            }
            """
        let result = Gate.check(source: source, file: "M.swift")
        #expect(result.diagnostics.map(\.message) == [])
        #expect(result.models.count == 1)
    }
}
