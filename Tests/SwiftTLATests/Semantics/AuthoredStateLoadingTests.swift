import Foundation
import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
@testable import SwiftTLAModelExpansion

/// The machine loads each state it holds into the author's struct without running the author's `init`: `init` only says
/// where the model starts.
@Suite("Loading a state into the author's struct")
struct AuthoredStateLoadingTests {
    @Test("The first checked domain failure stops the traversal and retains only its own prefix",
          arguments: [[1, 0], [0, 1], [1, 0, 2]])
    func firstOfferFault(order: [Int]) throws {
        typealias Machine = CheckedOfferStart.Machine
        let config = CheckedOfferStart.Configuration(order: order)
        let selected = try Machine.makeMachine(.init(prefix: 0, value: Int.max), configuration: config)
        #expect(selected.state == .init(prefix: 0, value: Int.max))
        do {
            _ = try Machine.initialMachines(configuration: config)
            Issue.record("Startup returned machines after an offer fault")
        } catch let event as InitialEvaluationFailure {
            #expect(event.site == .initializer(1))
            #expect(event.failure == .integerOverflow(.addition, operands: [1, Int.max]))
            let bindings = try event.formalBindingsBeforeFailure()
            let token = try #require(TLAStateProjection.Token(validating: "prefix"))
            #expect(bindings.value(for: token) == .int(1))
            #expect(bindings.entries.count == 1)
        }
    }

    #if os(macOS) || os(Linux)
    // Running `init` again with every choice at its first value divides by zero and stops the process, so each check runs
    // in a child process and passes only when the child exits normally.
    @Test("A step and a claim from a good state do not run the author's init")
    func stepsFromStateWhoseInitFails() async {
        await #expect(processExitsWith: .success) {
            AuthoredStateLoadingTests.stepFromDividingStart()
        }
    }

    @Test("A process step and a claim load the control field and the position without the author's init")
    func processStepsFromStateWhoseInitFails() async {
        await #expect(processExitsWith: .success) {
            AuthoredStateLoadingTests.stepProcessFromDividingStart()
        }
    }
    #endif

    /// Steps from the good start and reads its claims. Any thrown error or wrong value stops the process.
    fileprivate static func stepFromDividingStart() {
        do {
            let machineStart = try DividingStartModel.Machine.makeMachine(.init(divisor: 1, quotient: 1, steps: 0))
            precondition(machineStart.state == .init(divisor: 1, quotient: 1, steps: 0))
            var machine = machineStart
            let initial = try machine.violatedInvariants(atLevel: 1)
            precondition(initial.isEmpty)
            try machine.step(.step)
            precondition(machine.state == .init(divisor: 1, quotient: 1, steps: 1))
            let after = try machine.violatedInvariants(atLevel: 2)
            precondition(after.isEmpty)
        } catch {
            preconditionFailure("\(error)")
        }
    }

    /// Runs the process from the good start to its end and reads its claims at each state.
    fileprivate static func stepProcessFromDividingStart() {
        do {
            let machineStart = try DividingStartProcessModel.Machine.makeMachine(.init(divisor: 1, quotient: 1, visits: 0))
            precondition(machineStart.state == .init(divisor: 1, quotient: 1, visits: 0))
            var machine = machineStart
            for (level, action) in [DividingStartProcessModel.Action.arrive, .depart].enumerated() {
                let violated = try machine.violatedInvariants(atLevel: level + 1)
                precondition(violated.isEmpty)
                try machine.step(action)
            }
            let finished = try machine.violatedInvariants(atLevel: 3)
            precondition(finished.isEmpty)
        } catch {
            preconditionFailure("\(error)")
        }
    }

    @Test("The machine builds the author's struct with the loading initializer, which only stores the state")
    func loadingInitializerOnlyStores() throws {
        let members = try compiledFixture(DividingStartModel.self, in: "AuthoredStateLoadingFixtures.swift")
            .nativeMembers().map(\.description).joined(separator: "\n")
        #expect(members.contains("DividingStartModel(_swiftTLALoading: state.state)"))
        #expect(members.components(separatedBy: "DividingStartModel()").count == 2)
        #expect(members.contains("_withInitialBindings"))
        #expect(!members.contains("_nativeIntDivide("))

        #expect(try Self.expandedInitializer(of: "DividingStartModel") == Self.tokens(of: """
            init(_swiftTLALoading _swiftTLAState: State) {
                self.`divisor` = _swiftTLAState.`divisor`
                self.`quotient` = _swiftTLAState.`quotient`
                self.`steps` = _swiftTLAState.`steps`
            }
            """))
        #expect(try Self.expandedInitializer(of: "DividingStartProcessModel") == Self.tokens(of: """
            private init(_swiftTLALoading _swiftTLAState: State, position _swiftTLALoadedPosition: Position? = nil) {
                self.`divisor` = _swiftTLAState.`divisor`
                self.`quotient` = _swiftTLAState.`quotient`
                self.`visits` = _swiftTLAState.`visits`
                if let _swiftTLALoadedPosition { self._swiftTLAPosition = _swiftTLALoadedPosition }
            }
            """))
    }

    /// The tokens of the initializer that `@TLAModel`'s extension role gives the fixture model `name`.
    private static func expandedInitializer(of name: String) throws -> [String] {
        let fixture = try String(contentsOf: testSourceFile("AuthoredStateLoadingFixtures.swift"), encoding: .utf8)
        let model = try #require(Parser.parse(source: fixture).statements.lazy
            .compactMap { $0.item.as(StructDeclSyntax.self) }.first { $0.name.text == name })
        let file = Parser.parse(source: "import SwiftTLA\n" + model.description)
        let context = BasicMacroExpansionContext(expansionDiscriminator: "__macro_local_",
            sourceFiles: [file: .init(moduleName: "Model", fullFilePath: "/Model/Model.swift")])
        let expanded = file.expand(macroSpecs: MacroExpansionHost.macros, contextGenerator: { node in
            BasicMacroExpansionContext(sharingWith: context, lexicalContext: node.allMacroLexicalContexts())
        }, indentationWidth: .spaces(4))
        #expect(context.diagnostics.isEmpty, "\(context.diagnostics.map(\.message))")
        if name == "DividingStartModel" {
            // State queries are emitted by the expansion host, separately
            // from Machine. Check all three readers on the assembled type.
            let source = expanded.description
            for value in ["state.state", "self", "state"] {
                let binding = "SwiftTLA._InitialBinding(\(value).divisor)"
                #expect(source.contains(binding), "Missing restored default \(binding)")
            }
        }
        let initializers = Parser.parse(source: expanded.description).statements
            .compactMap { $0.item.as(ExtensionDeclSyntax.self) }
            .filter { $0.extendedType.trimmedDescription == name }
            .flatMap { $0.memberBlock.members.compactMap { $0.decl.as(InitializerDeclSyntax.self) } }
        let initializer = try #require(initializers.count == 1 ? initializers.first : nil)
        return initializer.tokens(viewMode: .sourceAccurate).map(\.text)
    }

    private static func tokens(of source: String) -> [String] {
        Parser.parse(source: source).tokens(viewMode: .sourceAccurate).map(\.text).filter { !$0.isEmpty }
    }
}
