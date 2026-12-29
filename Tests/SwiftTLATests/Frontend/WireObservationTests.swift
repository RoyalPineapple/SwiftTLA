import SwiftParser
import SwiftSyntax
import SwiftTLAGateCore
import Testing
@testable import SwiftTLACompiler

struct WireObservationTests {
    @Test("Only claims reading a wire or idleness need the observed system, including through a helper")
    func selectedClaims() throws {
        let file = Parser.parse(source: """
            @TLAModel struct Sender {
                @Linked var server = Service()

                @Action mutating func push() throws { try $server.send(.push) }

                @Invariant var withinCapacity: Bool { waiting <= 1 }
                @Reachable var busy: Bool { !self.isIdle }
                @Invariant var localOnly: Bool { true }
                private var waiting: Int { pendingDeliveries.count }
            }
            """)
        let declaration = try #require(file.statements.first?.item.as(StructDeclSyntax.self))
        let system = try #require(try WiredSystemSyntax.read(declaration, checked: Gate.check(declaration: declaration)))
        #expect(system.claims.map(\.name) == ["withinCapacity", "busy", "localOnly"])
        #expect(system.claims.map(\.observesSystem) == [.pending, .idle, .fields])
    }
}
