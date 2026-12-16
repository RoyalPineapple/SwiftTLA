import SwiftParser
import SwiftSyntax
import SwiftTLA
import Testing
@testable import SwiftTLACompiler

struct TransitionPlacementTests {
    private func model(member: String) -> String {
        """
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel
        struct TransitionPlacementModel {
            \(member)
            @Action("tick") mutating func tick() { value += 1 }
        }
        """
    }

    @Test("Transition markers belong on methods", arguments: ["Action", "Process", "Procedure"])
    func rejectsNonMethodMarkers(role: String) throws {
        let bare = "@\(role)(\"misplaced\")"
        let qualified = "@SwiftTLAMacros.\(role)(\"misplaced\")"
        for marker in [bare, qualified] {
            let source = model(member: marker + " var value: Int = 0")
            let declaration = try #require(Parser.parse(source: source).statements.compactMap { $0.item.as(StructDeclSyntax.self) }.first)
            do {
                _ = try ModelSourceCompiler.parseAndVerify(declaration)
                Issue.record("Ignored a misplaced @\(role) marker")
            } catch let diagnostic as SourceParseDiagnostic {
                #expect(diagnostic.message == "Put @\(role) on an instance method of a @TLAModel struct.")
                #expect(diagnostic.source.contains(marker))
            }
        }
    }

    @Test("The model macro reports the misplaced action and accepts the legal method")
    func macroPlacement() throws {
        let client = """
            @main struct Client {
                static func main() throws {
                    var machine = try TransitionPlacementModel.Machine.makeMachine()
                    try machine.send(.tick)
                    print(machine.state.value)
                }
            }
            """
        let accepted = try runExternalGeneratedConsumer(model(member: "var value: Int = 0") + "\n" + client)
        try #require(accepted.status == 0, "\(accepted.output)")
        #expect(accepted.output.split(whereSeparator: \.isNewline).last == "1")

        let rejected = try runExternalGeneratedConsumer(model(member: "@Action(\"misplaced\") var value: Int = 0") + "\n" + client)
        #expect(rejected.status != 0, "\(rejected.output)")
        #expect(rejected.output.contains("Put @Action on an instance method of a @TLAModel struct."))
        #expect(rejected.output.contains("@Action(\"misplaced\") var value"))
    }
}
