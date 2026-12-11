# Typestate

**Claim.** When every guard of a step begins with `phase == .x`, the emitter can generate a typed
facade. In that facade an action that is disabled in a phase has no method in that phase. An
application then cannot send that action: the line does not compile. The model, the checker and
the TLA+ do not change, and every facade method calls the one `step` body.

- `Model.swift`: the model as SwiftTLA writes it, with one `State`, one `Action` and one step
  body.
- `Typestate.swift`: the facade. `Session<P>` is `~Copyable` and its transitions are
  `consuming`, so the stale handle disappears after each step. When the successor's phase
  depends on a value (`connect` needs `retries < 2`), the method returns an enum that the caller
  must `switch` over.

`swift run TypestateProbe`: the application retries twice and stops; the checker explores the
same step body and finds 7 states.

Rejected uses, recorded from Swift 6.4.3:

    closed.send()
    error: referencing instance method 'send()' on 'Session' requires the types 'Closed' and 'Open' be equivalent

    _ = closed.connect(); _ = closed.connect()
    error: 'closed' consumed more than once

The first error is readable only after you learn the pattern. The emitter should name phase
types after the model's cases, as here.
