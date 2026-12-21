import SwiftSyntax

extension Gate {
    /// A stored property has a single role, even when a sibling type is unavailable
    /// to the attached macro. The initializer, state loader and exporter share it.
    package enum Storage {
        case state
        case setting
        case constant(ExprSyntax)

        package init?(_ variable: VariableDeclSyntax, _ binding: PatternBindingSyntax) {
            guard binding.accessorBlock == nil else { return nil }
            if variable.bindingSpecifier.tokenKind == .keyword(.let), let value = binding.initializer?.value {
                self = .constant(value)
                return
            }
            guard !variable.modifiers.contains(where: { $0.name.tokenKind == .keyword(.static) }) else { return nil }
            self = variable.bindingSpecifier.tokenKind == .keyword(.var) ? .state : .setting
        }
    }
}
