# Example architecture

Examples follow the [language design rules](../Documentation/DSLDesign.md#language-design-rules).

- Put formal state, legal transitions, and properties in the typed `#spec` DSL.
- Use a generated machine or generated `Actor` for executable state.
- Keep SwiftUI and Apple framework code as thin event and rendering adapters.
- Keep formal state solely in the generated machine; `@State`, delegates, view
  models, timers, and ad-hoc schedulers retain only platform state.
- Delegate transition legality to the generated machine. Dispatch the
  generated action and render its updated state.
- Extend the typed DSL for new behavior and test parser diagnostics, generated
  Swift execution, native checking, and emitted TLA+ together.
- Keep concrete platform handles at the edge, mapped by a typed formal ID.
- Keep generated verification checks in Swift tests beside the model.
