import SwiftTLACheckedModel
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

/// A process is named by its function. `@TLAName("Name") @Process` gives it another TLA+ name, as for an action.
struct ProcessNameTests {
    private static func model(_ process: String) -> String {
        """
        @TLAModel struct Counting {
            private(set) var count = 0
            \(process) private static func run() async throws {
                try await advance()
            }
            @Step private mutating func advance() { count += 1 }
        }
        """
    }

    private static func processNames(_ process: String) throws -> [String] {
        try checkedModel(source: model(process), declaration: "Counting").processes.map(\.formalName)
    }

    @Test("Without @TLAName the process takes its function's name")
    func functionName() throws {
        #expect(try Self.processNames("@Process") == ["run"])
    }

    @Test("@TLAName on the process function names the process")
    func renamedProcess() throws {
        #expect(try Self.processNames(#"@TLAName("Counter") @Process"#) == ["Counter"])
    }

    @Test("A name or label argument on @Process is rejected with the new spelling", arguments: [
        #"@Process("Counter")"#,
        #"@Process("Counter", label: "Counting")"#,
        #"@Process(label: "Counting")"#
    ])
    func oldProcessArguments(attribute: String) throws {
        let error = try #require(throws: SourceParseDiagnostic.self) {
            _ = try CompiledModel(source: Self.model(attribute), declarationNamed: "Counting")
        }
        #expect(error.message.contains("@Process takes no arguments. The process is named by its function; "
            + "write `@TLAName(\"Name\") @Process` to give it another TLA+ name."))
    }
}
