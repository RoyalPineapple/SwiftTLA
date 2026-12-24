# Example architecture

Examples follow the [language design rules](../Documentation/ModelAuthoring.md#language-design-rules)
and the authoring rules in the [root AGENTS.md](../AGENTS.md#one-way).

- Declare formal state and claims on a `@TLAModel` struct. Use `@Action`
  for inputs and one `@Process` that awaits `@Step` methods for ordered turns.
  Plain functions are helpers. Let the compiler track process positions.
- Declare outputs as an `@Outputs` enum.
- Two models that talk to each other are members of one model with an
  `@Outputs` method for each ([Checking machines together](../Documentation/CheckingMachinesTogether.md)).
- Use a generated machine or generated `Actor` for executable state.
- Keep SwiftUI and Apple framework code as thin event and rendering adapters,
  in `MacApps`. The models package (`ApplePlatformDemo`) must build and pass
  its tests on Linux, so it imports no Apple framework.
- Keep formal state solely in the generated machine; `@State`, delegates, view
  models, timers, and ad-hoc schedulers retain only platform state.
- Delegate transition legality to the generated machine. Dispatch the
  generated action and render its updated state.
- Keep concrete platform handles at the edge, mapped by a typed formal ID.
- Check each model in a Swift test beside it:
  `let report = try await #check(Model.self)`, then `#expect(report…)`.
