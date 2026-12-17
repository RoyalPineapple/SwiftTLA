import Foundation
import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftTLA
import SwiftTLAModelExpansion
import Testing
@testable import SwiftTLACompiler

struct InitializerFieldIdentityTests {
    @Test("The emitted initializer rejects reading a different, already initialized Int field")
    func directReadCannotUseAnotherIntField() throws {
        typealias Model = InitializerFieldIdentityModel
        let machines = try Model.Machine.initialMachines()
        #expect(machines.map { [$0.state.origin, $0.state.decoy, $0.state.copied] } == [[3, 4, 3], [4, 4, 4]])
        let selected = Model.State(origin: 3, decoy: 4, copied: 3)
        #expect(try Model.Machine.makeMachine(selected).state == selected)

        let fixture = try String(contentsOf: testSourceFile("InitializerFieldIdentityFixtures.swift"), encoding: .utf8)
        let file = Parser.parse(source: fixture)
        let declaration = try #require(file.statements.compactMap { $0.item.as(StructDeclSyntax.self) }.first)
        let compilation = try ModelSourceCompiler.parseAndVerify(declaration)
        let context = BasicMacroExpansionContext(expansionDiscriminator: "__macro_local_", sourceFiles: [
            file: .init(moduleName: "GeneratedConsumer", fullFilePath: "Model.swift")
        ])
        let expanded = try MacroExpansionHost.expandEngineModel(file, in: context)
        try #require(context.diagnostics.isEmpty, "\(context.diagnostics.map(\.message))")
        try NativeInitializerReads.validate(try machineMembers(in: expanded), for: compilation)

        let copy = try slot("copied", in: compilation)
        let origin = try slot("origin", in: compilation)
        let decoy = try slot("decoy", in: compilation)
        let prefix = "let \(copy): \(nativeIntType) = "
        let original = prefix + origin
        let location = try #require(expanded.range(of: original))
        try #require(!expanded[location.upperBound...].contains(original))
        let substituted = expanded.replacingCharacters(in: location, with: prefix + decoy)
        do {
            try NativeInitializerReads.validate(try machineMembers(in: substituted), for: compilation)
            Issue.record("Accepted a same-type replacement for the authored initializer read")
        } catch let error as SourceParseDiagnostic {
            #expect(error.message.contains("initializer '\(copy)' must read resolved field '\(origin)'"), "\(error)")
        }

        // Swift accepts the swapped field when given the already expanded machine.
        let client = """
            @main struct Client {
                static func main() throws {
                    for machine in try InitializerFieldIdentityModel.Machine.initialMachines() {
                        print(machine.state.origin, machine.state.decoy, machine.state.copied)
                    }
                }
            }
            """
        let run = try runExternalGeneratedConsumer(files: [("Model.swift", substituted), ("Client.swift", client)])
        try #require(run.status == 0, "\(run.output)")
        #expect(run.output.split(whereSeparator: \.isNewline).map(String.init) == ["3 4 4", "4 4 4"])
    }

    private func slot(_ field: String, in compilation: MacroCompilation) throws -> String {
        let layout = compilation.program.layout
        let variable = try #require(layout.variables.first { $0.declaration.name == field })
        return try #require(nativeVariableSlots(layout)[variable.id])
    }

    private func machineMembers(in source: String) throws -> [DeclSyntax] {
        let model = try #require(Parser.parse(source: source).statements.compactMap { $0.item.as(StructDeclSyntax.self) }.first)
        let machine = try #require(model.memberBlock.members.compactMap { $0.decl.as(StructDeclSyntax.self) }
            .first { $0.name.text == "Machine" })
        return machine.memberBlock.members.map(\.decl)
    }
}
