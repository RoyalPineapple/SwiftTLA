/// Carrying an expression from one model into another: a member's code into the model that holds it.
///
/// The gate reads a member once, as a model of its own. The model holding it reuses that reading:
/// each reference is translated to what it is in the holder (a member's field becomes a part of the
/// holder's field for the member, a member's `let` becomes a new `let` of the holder), and every
/// other node keeps its kind and its type. A translated reference has the type of the reference it
/// replaces, so the result is as well typed as the original.
package struct Move {
    /// What a reference of the member's is in the holder.
    package var field: (FieldID, SourceSpan) -> Expr
    package var constant: (ConstantID, SourceSpan) -> Expr
    package var setting: (SettingID, SourceSpan) -> Expr
    package var parameter: (ParameterID, SourceSpan) -> Expr
    package var local: (LocalID) -> LocalID
    package var helper: (HelperID) -> HelperID
    package var enabled: ((ActionID) -> MemberOfferID)?
    package var memberEnabled: ((MemberOfferID) -> MemberOfferID)?
    /// What a reading of a local is, when it is a value rather than another local: the id a claim per id is about.
    package var localValue: ((LocalID, SourceSpan) -> Expr?)?

    package init(
        field: @escaping (FieldID, SourceSpan) -> Expr, constant: @escaping (ConstantID, SourceSpan) -> Expr,
        setting: @escaping (SettingID, SourceSpan) -> Expr, parameter: @escaping (ParameterID, SourceSpan) -> Expr, local: @escaping (LocalID) -> LocalID,
        helper: @escaping (HelperID) -> HelperID, localValue: ((LocalID, SourceSpan) -> Expr?)? = nil,
        enabled: ((ActionID) -> MemberOfferID)? = nil, memberEnabled: ((MemberOfferID) -> MemberOfferID)? = nil
    ) {
        self.enabled = enabled
        self.memberEnabled = memberEnabled
        self.localValue = localValue
        self.field = field
        self.constant = constant
        self.setting = setting
        self.parameter = parameter
        self.local = local
        self.helper = helper
    }
}
