import SwiftParser
import SwiftSyntax
import SwiftTLAGateCore
import Testing
@testable import SwiftTLACompiler

struct LinkedSendOperationSyntaxTests {
    @Test func directCasesAndUnknownArgumentsUseTheExistingDoorScan() throws {
        let source = Parser.parse(source: """
            @TLAModel struct Sender {
                @Linked var known = Service()
                @Linked var dynamic = Service()
                @Linked var reversed = Service()
                @Linked var unused = Service()
                @Linked var forwarded: Service

                @Action mutating func first() throws {
                    try $known.send(.refresh)
                    try self.$known.send(.submit(value: 2))
                    try $forwarded.send(.`switch`)
                    let selected = Service.Action.refresh
                    try $dynamic.send(selected)
                    try $reversed.send(.refresh)
                }

                @Action mutating func second() throws {
                    try $known.send(.refresh)
                    try $dynamic.send(.submit(value: 1))
                    let selected = Service.Action.refresh
                    try $reversed.send(selected)
                }
            }
            """)
        let declaration = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        let system = try #require(try WiredSystemSyntax.read(declaration, checked: Gate.check(declaration: declaration)))
        #expect((system.sentOperations["known"] ?? nil) == Set(["refresh", "submit"]))
        #expect((system.sentOperations["forwarded"] ?? nil) == Set(["switch"]))
        #expect(Set(system.sentOperations.keys) == ["known", "forwarded", "dynamic", "reversed"])
        #expect((system.sentOperations["dynamic"] ?? nil) == nil)
        #expect((system.sentOperations["reversed"] ?? nil) == nil)
        #expect(system.sendSites["reversed"] == ["self.first", "self.second"])
        #expect(system.sendSites["known"] == ["self.first", "self.second"])
        #expect(system.sendSites["forwarded"] == ["self.first"])
        #expect(system.sendSites["dynamic"] == ["self.first", "self.second"])
    }
}
