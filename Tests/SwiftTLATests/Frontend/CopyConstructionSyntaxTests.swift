import SwiftParser
import SwiftSyntax
import Testing
@testable import SwiftTLACompiler

/// A copy's service bindings come from the constructor calls written into its dictionary. A copy built anywhere else
/// would run and be checked with those bindings, whatever key path it was built with, so the macro refuses it.
struct CopyConstructionSyntaxTests {
    private static func read(_ reopen: String) throws -> WiredSystemSyntax.System? {
        let source = Parser.parse(source: """
            @TLAModel struct Hall {
                @Linked var desk = Desk()
                @Linked var back = Desk()
                @Owned private(set) var callers: [MemberID<Caller>: Caller] = [:]
                @Action mutating func open(_ id: MemberID<Caller>) throws {
                    try #when(callers[id] == nil)
                    callers[id] = Caller(desk: \\Self.$desk)
                }
                @Action mutating func reopen(_ id: MemberID<Caller>) throws {
                    try #when(callers[id] == nil)
                    \(reopen)
                }
            }
            """)
        let declaration = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        return try WiredSystemSyntax.read(declaration)
    }

    @Test("A copy with links built away from its dictionary is refused", arguments: [
        "let made = Caller(desk: \\Self.$back)\n        callers[id] = made",
        "let made = Caller(desk: \\Self.$back)\n        $callers.insert(made, forKey: id)"
    ])
    func indirectRefused(_ reopen: String) {
        #expect {
            _ = try Self.read(reopen)
        } throws: { error in
            "\(error)".contains("Put a copy into callers by calling its constructor in place")
        }
    }

    @Test("A constructor in parentheses is still read, so its other service is refused")
    func parenthesizedRead() {
        #expect {
            _ = try Self.read("callers[id] = (Caller(desk: \\Self.$back))")
        } throws: { error in
            "\(error)".contains("Use the same service bindings each time you insert into callers.")
        }
    }

    @Test("Removing a copy and writing one in place are both read")
    func directAccepted() throws {
        #expect(try Self.read("callers[id] = (Caller(desk: \\Self.$desk))\n        callers[id] = nil") != nil)
    }
}
