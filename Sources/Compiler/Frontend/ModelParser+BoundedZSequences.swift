import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

extension ParserSession {
    struct ZSequenceWordsArguments {
        let alphabet: ExprSyntax
        let maximumLength: ExprSyntax
    }

    func zSequenceWordsArguments(_ call: FunctionCallExprSyntax, scope: TypedFacadeScope) -> ZSequenceWordsArguments? {
        guard authoredState.namesFieldsBare, let callee = call.calledExpression.as(MemberAccessExprSyntax.self),
              callee.declName.baseName.sourceIdentifierName == "words", let base = callee.base,
              let path = Self.sourceTypePath(base),
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
              call.arguments.map({ $0.label?.text }) == ["over", "maximumLength"],
              let alphabet = call.arguments.first?.expression,
              let maximumLength = call.arguments.last?.expression else { return nil }
        if path == ["ZSequences"] {
            guard !scope.containsBinding(named: "ZSequences"), sourceTypes.aliases["ZSequences"] == nil,
                  sourceTypes.structs["ZSequences"] == nil,
                  !sourceTypes.enums.contains(where: { $0.typeName == "ZSequences" }) else { return nil }
        } else if path != ["SwiftTLA", "ZSequences"] {
            return nil
        }
        return .init(alphabet: alphabet, maximumLength: maximumLength)
    }

    func decodeZSequenceWords(_ arguments: ZSequenceWordsArguments, at call: FunctionCallExprSyntax,
                              scope: TypedFacadeScope) -> StateExpr? {
        guard let alphabet = choiceDomain(arguments.alphabet, scope: scope),
              typedFacadeValueType(arguments.maximumLength, scope: scope) == .int,
              let bound = decodeTypedFacadeValue(arguments.maximumLength, scope: scope) else { return nil }
        // ZSeq ranges over the same imported Nat at every use in this module.
        if let existing = boundedZSequencesMaximumLength, existing != bound {
            linkedLibraryDiagnostic = linkedLibraryDiagnostic ?? .init(
                message: "ZSequences.words calls in the same model must use the same maximumLength for the ZSequences.Nat override.",
                source: call)
            return nil
        }
        boundedZSequencesMaximumLength = bound
        return .recursiveCall("ZSeq", [alphabet.domain])
    }

    func registerBoundedZSequences(into specification: inout TLASpec) {
        guard let bound = boundedZSequencesMaximumLength else { return }
        specification.imports.append(ZSequences.module)
        specification.importConfigurations.append(ZSequences.boundedNaturalNumbers(through: Expr<Int>(bound)))
    }
}
