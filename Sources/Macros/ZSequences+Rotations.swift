import SwiftTLA
import SwiftTLAStandardLibraries

extension ZSequences {
    public typealias Rotation<Element: TLAValueType> = ZeroBasedSequenceOperators.Rotation<Element>

    public static func rotations<Element: TLAValueType>(
        of sequence: some TypedExpression<ZeroBasedSequence<Element>>
    ) -> Expr<Set<Rotation<Element>>> {
        Expr(.recursiveCall("Rotations", [sequence.stateExpr]))
    }
}
