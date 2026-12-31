import SwiftParser
import SwiftSyntax
import SwiftTLAGateCore
import Testing
@testable import SwiftTLACompiler

/// A copy's service bindings come from the constructor calls written into its dictionary. A copy put in any other way
/// would run and be checked with those bindings, whatever key path it was built with, so the macro refuses it.
struct CopyConstructionSyntaxTests {
    private static func read(_ reopen: String) throws -> WiredSystemSyntax.System? {
        let source = Parser.parse(source: """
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
                    \(reopen)
                }
                private func build(desk: KeyPath<Hall, LinkedDoor<Desk>>) -> Caller { Caller(desk: \\Self.$back) }
                private static func put(_ all: inout [MemberID<Caller>: Caller], _ id: MemberID<Caller>, _ made: Caller) {
                    all[id] = made
                }
            }
            """)
        let declaration = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        return try WiredSystemSyntax.read(declaration, checked: Gate.check(declaration: declaration))
    }

    private static let back = "Caller(desk: \\Self.$back)"

    @Test("A copy with links put in other than by its constructor in place is refused", arguments: [
        "let made = \(back)\n        callers[id] = made",
        "callers[id] = usedBack ? Caller(desk: \\Self.$desk) : \(back)",
        "callers[id] = callers[id] ?? \(back)",
        "callers[id] = \(back) as Caller",
        "callers[id] = build(desk: \\Self.$desk)",
        "callers[id] = Caller.make(desk: \\Self.$back)",
        "callers[id] = callers[other]",
        "(callers[id]) = callers[other]",
        "(self.callers).updateValue(\(back), forKey: id)",
        "callers[id] = callers.values.first",
        "callers.merge([id: \(back)]) { old, _ in old }",
        "callers.updateValue(\(back), forKey: id)",
        "var all = callers\n        all[id] = \(back)\n        callers = all",
        "callers = [id: \(back)]",
        "self.callers = [:]",
        "try callers[id, default: \(back)].poke()",
        "Self.put(&callers, id, \(back))",
        "callers[id]? = \(back)",
        "callers[id]! = \(back)"
    ])
    func indirectRefused(_ reopen: String) {
        #expect {
            _ = try Self.read(reopen)
        } throws: { error in
            "\(error)".contains("Put a copy into `callers` only by calling `Caller(...)` in place")
        }
    }

    @Test("A constructor in parentheses is still read, so its other service is refused")
    func parenthesizedRead() {
        #expect {
            _ = try Self.read("callers[id] = (\(Self.back))")
        } throws: { error in
            "\(error)".contains("Use the same service bindings each time you insert into callers.")
        }
    }

    @Test("Writing a copy in place, taking one out, and reading or calling copies are accepted", arguments: [
        "callers[id] = (Caller(desk: \\Self.$desk))\n        callers[id] = nil",
        "self.callers[id] = Caller(desk: \\Self.$desk)",
        "try callers[id]?.poke()",
        "try #when(callers[id] != nil && !callers.isEmpty && callers.keys.contains(other))",
        "for key in callers.keys.sorted() where callers[key] == nil { usedBack = true }",
        "let all = callers\n        usedBack = all.count > 1"
    ])
    func directAccepted(_ reopen: String) throws {
        #expect(try Self.read(reopen) != nil)
    }
}
