import Testing
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler
import SwiftSyntax
import SwiftParser
@testable import SwiftTLA
import SwiftTLAMacros

@Suite(.serialized) struct TypedFacadeSyntaxTests {
    @Test("typed facade grammar accepts only its declared module qualification")
    func admitsOnlyDeclaredTypedFacadeQualification() throws {
        let unqualified = try parseSpecTestExpression("SetExpr<Int>()")
        let swiftTLAQualified = try parseSpecTestExpression("SwiftTLA.SetExpr<Int>()")
        let unrelatedQualified = try parseSpecTestExpression("Other.SetExpr<Int>()")
        let unqualifiedParameter = try parseSpecTestExpression(#"Parameter("value")"#)
        let swiftTLAQualifiedParameter = try parseSpecTestExpression(#"SwiftTLA.Parameter("value")"#)
        let unrelatedQualifiedParameter = try parseSpecTestExpression(#"Other.Parameter("value")"#)
        let parameter = StateExpr.variable("value")

        #expect(ModelParser.decodeTypedFacadeValue(unqualified) == .value(.set([])))
        #expect(ModelParser.decodeTypedFacadeValue(swiftTLAQualified) == .value(.set([])))
        #expect(ModelParser.decodeTypedFacadeValue(unrelatedQualified) == nil)
        #expect(ModelParser.decodeTypedFacadeValue(unqualifiedParameter) == parameter)
        #expect(ModelParser.decodeTypedFacadeValue(swiftTLAQualifiedParameter) == parameter)
        #expect(ModelParser.decodeTypedFacadeValue(unrelatedQualifiedParameter) == nil)

        for (source, expected) in [("Int.min", Int.min), ("Int.max", Int.max),
                                   ("Swift.Int.min", Int.min), ("Swift.Int.max", Int.max)] {
            #expect(ModelParser.decodeTypedFacadeValue(try parseSpecTestExpression(source)) == .value(.int(expected)))
        }
        let shadowed = ParserSession(sourceTypes: .init(enums: [
            parserTestEnum("Int", cases: ["min": .int(7), "max": .int(9)]),
        ]))
        #expect(shadowed.decodeTypedFacadeValue(try parseSpecTestExpression("Int.min"), scope: .empty) == .value(.int(7)))
        #expect(shadowed.decodeTypedFacadeValue(try parseSpecTestExpression("Int.max"), scope: .empty) == .value(.int(9)))
    }

    @Test("qualified empty set uses its structural type")
    func parsesQualifiedEmptySet() throws {
        #expect(
            ModelParser.decodeStateExpr(try parseSpecTestExpression("SwiftTLA.SetExpr<Int>()"))
                == .value(.set([]))
        )
    }

    @Test("formal names must be static")
    func rejectsInterpolatedFormalNames() throws {
        #expect(ModelParser.decodeTypedFacadeValue(
            try parseSpecTestExpression(#"FormalCall(as: Bool.self, "Safe\(suffix)")"#)
        ) == nil)
        #expect(ModelParser.decodeTypedFacadeValue(
            try parseSpecTestExpression(#"ModuleCall("Instance\(suffix)", "Value")"#)
        ) == nil)
        #expect(ModelParser.decodeStateExpr(
            try parseSpecTestExpression(#"At("step\(suffix)", worker)"#)
        ) == nil)
    }

    @Test("control locations require a declared label case")
    func requiresDeclaredControlLocation() throws {
        let parser = ParserSession(sourceTypes: .init(enums: [
            parserTestEnum("Label", cases: ["receive": .string("receive")])
        ]))
        let expected = StateExpr.equal(
            .functionApply(.programCounter, .variable("worker")),
            .controlLocation(.init("receive"))
        )

        #expect(parser.decodeStateExpr(
            try parseSpecTestExpression("At(Label.receive, worker)")
        ) == expected)
        for source in [
            #"At("receive", worker)"#,
            "At(.receive, worker)",
            "At(Other.receive, worker)",
            "At(Label.missing, worker)"
        ] {
            #expect(parser.decodeStateExpr(try parseSpecTestExpression(source)) == nil)
        }
    }
}
