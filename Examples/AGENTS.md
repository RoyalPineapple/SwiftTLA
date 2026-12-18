# Example architecture

Examples follow the [language design rules](../Documentation/ModelAuthoring.md#language-design-rules).

- Declare formal state and properties on a `@TLAModel` struct. Use `@Action`
  for independent transitions and `@Process` for ordered turns. Mark each
  method the process awaits `@Step`. Let the compiler
  track process positions. Use `@Procedure` for a framed call that returns to the
  calling turn's continuation.
- Use a generated machine or generated `Actor` for executable state.
- Keep SwiftUI and Apple framework code as thin event and rendering adapters.
- Keep formal state solely in the generated machine; `@State`, delegates, view
  models, timers, and ad-hoc schedulers retain only platform state.
- Delegate transition legality to the generated machine. Dispatch the
  generated action and render its updated state.
- Express new behavior in the supported Swift model syntax. Test parser
  diagnostics, generated Swift execution, native checking, and emitted TLA+
  together.
- Keep concrete platform handles at the edge, mapped by a typed formal ID.
- Keep generated verification checks in Swift tests beside the model.
