import SwiftTLACompilerSupport
import Testing
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler
import SwiftSyntax
import SwiftParser
@testable import SwiftTLA
import SwiftTLAMacros

// Shared inputs for parser and DSL-builder comparison tests.

func parseSpecTestExpression(_ source: String) throws -> ExprSyntax {
    try #require(Parser.parse(source: source).statements.first?.item.as(ExprSyntax.self))
}

func parseSpecTestClosure(_ source: String) throws -> ClosureExprSyntax {
    try #require(Parser.parse(source: source).statements.first?.item.as(ClosureExprSyntax.self))
}

func parserTestEnum(
    _ typeName: String,
    cases: TLARecord = .init([]),
    finiteValues: [TLAValue]? = nil
) -> SourceEnum {
    .init(typeName: typeName, cases: cases.fields.map { (name: $0.name, value: $0.value) }, finiteValues: finiteValues)
}

enum ParserNode: String, FiniteTLAValueDomain {
    case left
    case right

    static var defaultValue: Self { .left }
    static let finiteValues: [ParserNode] = [.left, .right]

    var tlaValue: TLAValue { .string(rawValue) }
}

let cameraModeDefinition = parserTestEnum(
    "CameraMode",
    cases: [
        "idle": .string("idle"),
        "live": .string("live"),
        "recording": .string("recording"),
        "playback": .string("playback")
    ]
)

@TLAModel
enum DefinePhaseGeneratedModel {

    enum Mode: String, FiniteTLAValueDomain {
        case define

        static var defaultValue: Self { .define }
        static let finiteValues = [Self.define]
    }

    struct State {
        var mode: Mode
    }

    enum Action: String, CaseIterable, Sendable {
        case stay
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "DefinePhaseGeneratedModel") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                mode: .value(Mode.define))
            let phase = Algorithm(label: "Phase") {
                Do(Action.stay) { Assign(state.mode, to: state.mode) }
            }
            phase
            FormalDefinition("Visible", parameters: [], body: true, plusCalPhase: .define)
            Invariant("Shown") { FormalCall(as: Bool.self, "Visible") }
        }
    }
}

@TLAModel
enum FormalDefinitionFidelityMacro {
    static var spec: TLASpec {
        #spec("FormalDefinitionFidelityMacro") {
            let value = Var<Int>("value")
            Variable(value, 0)
            FormalDefinition("Refines", parameters: [], body: true)
            SwiftTLA.Action("stay") { value.stays }
        }
    }
}

@TLAModel
enum TypedFacadeEnumDomainMacro {
    enum PersonID: String, FiniteTLAValueDomain {
        case alice, bob
        static var defaultValue: Self { .alice }
        static let finiteValues = [Self.alice, .bob]
    }

    enum CarID: String, FiniteTLAValueDomain {
        case carA, carB
        static var defaultValue: Self { .carA }
        static let finiteValues = [Self.carA, .carB]
    }

    enum Direction: String, FiniteTLAValueDomain {
        case up, down
        static var defaultValue: Self { .up }
        static let finiteValues = [Self.up, .down]
    }

    static var spec: TLASpec {
        #spec("TypedFacadeEnumDomainMacro") {
            let floor = Var<Int>("floor")
            Variable(floor, 0)
            SwiftTLA.Action("move", parameters: [
                ActionParameter("person", values: PersonID.finiteValues),
                ActionParameter("car", values: CarID.finiteValues),
                ActionParameter("direction", values: Direction.finiteValues)
            ]) {
                floor.becomes(1)
            }
        }
    }
}

func parsedAuthoredStateSpec(_ declaration: some DeclGroupSyntax & NamedDeclSyntax) throws -> TLASpec {
    let members = declaration.memberBlock.members
    let source = try #require(try ModelSpecificationSyntax.find(in: members, defaultName: declaration.name.text))
    let header = try #require(source.header)
    let metadata = try SourceDeclarationTypes.metadata(in: members, actionNamespace: header.actions)
    let stateName = try #require(header.state)
    let state = try #require(metadata.structs[stateName])
    let typeName = declaration.name.text
    let authoredState = try ParserSession(sourceTypes: metadata, modelTypeName: typeName)
        .authoredStateBinding(header, state: state, closure: source.closure)
    return ParserSession(sourceTypes: metadata, modelTypeName: typeName, authoredState: authoredState)
        .parseSpecClosure(named: source.name, source.closure)
}
