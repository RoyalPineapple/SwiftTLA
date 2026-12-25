/// Lets one caller, the composed Checker's outer edge, give a model inputs outside its `@In` values.
///
/// The engine models' `@In` values are the small samples they are checked with; a real search sends them larger
/// state numbers and sets. Everywhere else an input outside `@In` is refused, because the app can't do what the
/// checker can't. Only `_applyBeyondCheckedSizes` turns this on, and only for the one input it applies.
@_documentation(visibility: internal)
public enum _BeyondCheckedSizes {
    @TaskLocal fileprivate static var admitting = false

    /// Whether the input being applied came through `_applyBeyondCheckedSizes`. Generated code reads it only after an
    /// argument was found outside its `@In` values, so an ordinary step never pays for it.
    public static var admitted: Bool { admitting }
}

extension _LinkedModel {
    /// `_apply`, without refusing arguments outside their `@In` values. Used only by the composed Checker's outer
    /// edge: its values (state numbers, sets of claims) go beyond the sizes the engine models were checked at.
    package mutating func _applyBeyondCheckedSizes(_ input: _Input) -> Bool {
        _BeyondCheckedSizes.$admitting.withValue(true) { _apply(input) }
    }
}
