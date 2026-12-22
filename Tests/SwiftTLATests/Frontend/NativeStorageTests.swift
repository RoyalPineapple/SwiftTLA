import SwiftParser
import SwiftSyntax
import Testing
import enum SwiftTLAGateCore.Gate

struct NativeStorageTests {
    private func storage(_ source: String, resolved: Bool) throws -> Gate.NativeStorage {
        let model = try #require(Parser.parse(source: source).statements.first?.item.as(StructDeclSyntax.self))
        let checked = Gate.check(declaration: model)
        #expect(checked.diagnostics.isEmpty)
        #expect((checked.model != nil) == resolved)
        return Gate.NativeStorage(model, checked: checked)
    }

    @Test func storedIdentifiersSurviveTheSyntaxTree() throws {
        let layout = try storage("""
            @TLAModel struct Batch {
                let left: [Int]
                let right: [Int]
                private(set) var leftTaken = 0
                private(set) var rightTaken = 0
                private(set) var candidate = 0
                private(set) var merged: [Int] = []
            }
            """, resolved: true)
        #expect(layout.state == ["leftTaken", "rightTaken", "candidate", "merged"])
        #expect(layout.settings == ["left", "right"])
    }

    @Test func aProcessResumesOnlyItsAuthoredFieldsAndPosition() throws {
        let layout = try storage("""
            @TLAModel struct Transfer {
                let limit: Int
                let stride = 2
                @TLAName("Total") private(set) var count = 0
                @Process private static func run() async throws {
                    let saved = try await read()
                    try await write(saved)
                }
                @Step private func read() -> Int { count }
                @Step private mutating func write(_ n: Int) { count = n + stride }
            }
            """, resolved: true)
        #expect(layout.hasMachine)
        #expect(layout.state == ["count"])
        #expect(layout.settings == ["limit"])
        #expect(layout.positions.map(\.storage) == ["_swiftTLAPosition"])
        #expect(layout.positions.first?.family == nil)
    }

    @Test func siblingTypesDoNotRequireASecondExpressionReader() throws {
        let layout = try storage("""
            @TLAModel struct Signal {
                let delay: Int
                private(set) var color: Color = .red
                @Action mutating func go() { color = .green }
            }
            """, resolved: false)
        #expect(layout.state == ["color"])
        #expect(layout.settings == ["delay"])
        #expect(layout.positions.isEmpty)
    }

    @Test func anAssumptionModuleNeedsNoLoader() throws {
        let layout = try storage("""
            @TLAModel struct Limits {
                let limit: Int
                @Assumption var positive: Bool { limit > 0 }
            }
            """, resolved: true)
        #expect(!layout.hasMachine)
    }
}
