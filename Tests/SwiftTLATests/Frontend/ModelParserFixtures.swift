import SwiftTLACompilerSupport
import Testing
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler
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
