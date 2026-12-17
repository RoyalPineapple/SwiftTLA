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

    @Test("The external macro accepts qualified process and procedure methods and diagnoses either marker on a stored property")
    func externalProcessAndProcedurePlacement() throws {
        let accepted = try runExternalGeneratedConsumer(files: externalFiles(model: processModel()))
        try #require(accepted.status == 0, "\(accepted.output)")
        #expect(accepted.output.split(whereSeparator: \.isNewline).last == "Enter → Bump → Finish → Terminating")

        for marker in ProcessMarker.allCases {
            try requireExternalDiagnostic(in: processModel(misplaced: marker), marker: "\(marker.attribute) var value",
                message: marker == .process
                    ? "Put @Process on an async method of a @TLAModel struct."
                    : "Put @Procedure on a nonthrowing method of a @TLAModel struct.")
        }
    }

    @Test("The model macro diagnoses a foreign qualified checking role at its authored attribute")
    func externalForeignCheckingRole() throws {
        let foreign = [("ForeignRole.swift", Self.foreignRole)]
        let accepted = try runExternalGeneratedConsumer(files: foreign + [("Client.swift", Self.foreignClient)])
        try #require(accepted.status == 0, "\(accepted.output)")

        let marker = "@GeneratedConsumer.Invariant(\"Safe\")"
        try requireExternalDiagnostic(in: processModel(invariant: marker), marker: marker,
            message: "Use @Invariant or @SwiftTLAMacros.Invariant.", additionalFiles: foreign)
    }

    private enum ProcessMarker: String, CaseIterable {
        case process = "Process"
        case procedure = "Procedure"

        var attribute: String {
            let name = self == .process ? "Count" : "Record"
            return "@SwiftTLAMacros.\(rawValue)(\"\(name)\")"
        }
    }

    private func processModel(misplaced: ProcessMarker? = nil, invariant: String = "@SwiftTLAMacros.Invariant(\"Safe\")") -> String {
        let fieldAttribute = misplaced.map { $0.attribute + " " } ?? ""
        let process = misplaced == .process ? "" : ProcessMarker.process.attribute + " "
        let procedure = misplaced == .procedure ? "" : ProcessMarker.procedure.attribute + " "
        return """
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            struct PlacementModel {
                \(fieldAttribute)var value: Int = 0

                \(process)mutating func run() async {
                    await enter()
                    await finish()
                }

                @SwiftTLAMacros.TLAName("Enter")
                mutating func enter() async { await addOne() }

                \(procedure)mutating func addOne() async { await increment() }

                @SwiftTLAMacros.TLAName("Bump")
                mutating func increment() { value += 1 }

                @SwiftTLAMacros.TLAName("Finish")
                func finish() {}

                \(invariant) var safe: Bool { value <= 1 }
            }
            """
    }

    private func requireExternalDiagnostic(
        in source: String, marker: String, message: String, additionalFiles: [(name: String, source: String)] = []
    ) throws {
        let line = try #require(source.split(separator: "\n", omittingEmptySubsequences: false)
            .firstIndex { $0.contains(marker) }) + 1
        let result = try runExternalGeneratedConsumer(files: additionalFiles + externalFiles(model: source), run: false)
        #expect(result.status != 0, "\(result.output)")
        #expect(result.output.split(whereSeparator: \.isNewline).contains {
            $0.contains("PlacementModel.swift:\(line):") && $0.contains("error:") && $0.contains(message)
        }, "\(result.output)")
        #expect(result.output.contains(marker), "\(result.output)")
    }

    private func externalFiles(model: String) -> [(name: String, source: String)] {
        [("PlacementModel.swift", model), ("Client.swift", Self.client)]
    }

    private static let foreignRole = #"""
        @attached(peer)
        macro Invariant(_ name: StaticString) = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

        struct OrdinarySwift {
            struct State {
                @GeneratedConsumer.Invariant("Ordinary") var value: Bool { true }
            }
        }
        """#

    private static let foreignClient = """
        @main struct Client {
            static func main() {
                precondition(OrdinarySwift.State().value)
            }
        }
        """

    private static let client = #"""
        import SwiftTLA

        @main struct Client {
            static func main() throws {
                precondition(Set(PlacementModel.Machine.formalPropertyNames.values) == ["Safe"])
                let pc = TLAStateProjection.Token(validating: "pc")!
                let stack = TLAStateProjection.Token(validating: "stack")!
                let callerFrame: TLAValue = .tuple([.record(["procedure": .string("Record"), "pc": .string("Finish")])])
                var machine = try PlacementModel.Machine.makeMachine()
                let initial = try machine.formalProjection(of: machine.snapshot)
                precondition(initial.value(for: pc) == .string("Enter") && initial.value(for: stack) == .tuple([]))

                let expected: [(name: String, position: String, value: Int, stack: TLAValue)] = [
                    ("Enter", "Bump", 0, callerFrame), ("Bump", "Finish", 1, .tuple([])),
                    ("Finish", "Done", 1, .tuple([])), ("Terminating", "Done", 1, .tuple([]))
                ]
                var names: [String] = []
                for step in expected {
                    let before = machine.snapshot
                    let actions = try machine.enabledActions()
                    precondition(actions.count == 1)
                    let action = actions[0]
                    let call = try machine.formalCall(for: action)
                    precondition(call == .init(name: step.name))
                    let successors = try machine.successors(for: action)
                    try machine.send(action)
                    precondition(successors.map(\.snapshot) == [machine.snapshot])
                    let state = try machine.formalProjection(of: machine.snapshot)
                    precondition(machine.state.value == step.value)
                    precondition(state.value(for: pc) == .string(step.position) && state.value(for: stack) == step.stack)
                    if step.name == "Terminating" { precondition(machine.snapshot == before) }
                    names.append(call.name)
                }
                print(names.joined(separator: " → "))
            }
        }
        """#
}
