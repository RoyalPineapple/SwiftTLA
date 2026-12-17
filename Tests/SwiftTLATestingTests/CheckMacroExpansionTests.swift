import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacros
import SwiftTLAModelPluginMacro
import Testing

/// `#check` writes the two child-process calls at the test, copies its arguments into the children's code, and points
/// its issue at the line that names the model.
@Suite("The check macro writes both child processes at the test")
struct CheckMacroExpansionTests {
    private func expand(_ source: String) throws -> String {
        let file = Parser.parse(source: source)
        let context = BasicMacroExpansionContext(sourceFiles: [
            file: .init(moduleName: "Checks", fullFilePath: "/checks/Checks.swift")
        ])
        let node = try #require(file.statements.first?.item.as(MacroExpansionDeclSyntax.self))
        return try CheckMacro.expansion(of: node, in: context).description
    }

    @Test("the expansion runs the check and the traced rerun as exit tests on macOS and Linux")
    func expansion() throws {
        let expanded = try expand("#check(TicketOffice.self)")
        let exitTest = "await #expect(processExitsWith: .failure, observing: [\\.standardErrorContent])"
        #expect(expanded.ranges(of: exitTest).count == 2)
        #expect(expanded.contains(
            #"SwiftTLATesting._runCheckInChild(named: "TicketOffice", { try TicketOffice.Machine.initialMachines() })"#))
        #expect(expanded.contains(
            #"SwiftTLATesting._runTracedCheckInChild(named: "TicketOffice", { try TicketOffice.Machine.initialMachines() })"#))
        #expect(expanded.contains("#if os(macOS) || os(Linux)"))
        #expect(expanded.contains("SwiftTLATesting._recordUnsupportedModelCheck("))
        #expect(expanded.contains(#"fileID: "Checks/Checks.swift", filePath: "/checks/Checks.swift", line: 1, column: 1"#))
        #expect(!Parser.parse(source: "let _ = " + expanded).hasError)
    }

    @Test("a configuration and a state limit are copied into both children")
    func arguments() throws {
        let expanded = try expand("#check(DraftSave.self, configuration: .init(acknowledgeEveryEdit: false), maximumStates: 64)")
        let child = #"named: "DraftSave", maximumStates: 64, "#
            + "{ try DraftSave.Machine.initialMachines(configuration: .init(acknowledgeEveryEdit: false)) }"
        #expect(expanded.ranges(of: child).count == 2)
    }

    @Test("a model named by a value instead of a type is rejected")
    func rejectsValue() {
        #expect(throws: (any Error).self) { try expand("#check(model)") }
    }
}
