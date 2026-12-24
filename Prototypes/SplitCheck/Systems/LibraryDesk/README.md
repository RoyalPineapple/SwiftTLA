# LibraryDesk

> Historical: the measurements and harness behaviour below are from the first hand-written pieces (old rules: a door
> harness holding the member `@Owned`). `Split/` now holds split-gen's output (DESIGN.md, "Pieces of one wall"); the
> current verdicts, premises and sizes are in `../../RESULTS.md`.

A lending desk (`Desk`, the holder) and the catalogue it asks (`Catalogue`, the member), one wall:
`@Linked(capacity: 2) var catalogue = Catalogue()`. Two readers, two books with one copy each. The catalogue counts
copies on the shelf (`copies`, private) and keeps a queue of holds (`holds`); it answers `request` with `lend` or
`onHold`, takes `giveBack`, and its process serves the front hold when a copy is back.

Two design notes found by the full check while building it (not library findings):
- `request` must not lend a copy that a hold is waiting for (`!(holds.contains { hold in hold.book == book })`),
  or a reader who asks again keeps jumping the hold and `everyReaderGetsABook` fails.
- With capacity 1 the hold can still starve: a loan waiting in the outbox switches `serveHold` off (a full queue
  delays a step), so it is not continuously enabled and weak fairness does not force it. Capacity 2 fixes it.

The stand-in keeps `holds` (the served hold is the payload of `lend`) and drops `copies`: the test in `request`
becomes a free choice, `giveBack` keeps an empty body and loses its guard (`Library.swift:38`), and the fair step
`serveHold` keeps only the conjunct `!holds.isEmpty` of its guard (`Library.swift:49`). So the desk's liveness claim
is not decided on the split.

## Claims

| Claim | Model | Says |
| --- | --- | --- |
| `noMixUps` | Desk | every `lend` is for a reader who is asking or on hold, for the book they want; every `onHold` is for a reader who is asking, for that book |
| `everyReaderGetsABook` | Desk | always eventually, each reader is neither asking nor on hold |
| `catalogue.copiesStayInRange` | Catalogue | each book has 0 or 1 copies on the shelf |
| `NoUnacceptedMessage` | built in | the desk never sends a request from a reader with a hold (`Library.swift:27`, kept) or a `giveBack` of a book whose copy is on the shelf (`Library.swift:38`, lost by the stand-in) |

## Variants

| Folder | Kind | What changed |
| --- | --- | --- |
| `LibraryDeskBugForgetHold` | bug in H | on `onHold` the desk marks the reader idle, so the reader asks again while the hold stands |
| `LibraryDeskBugDoubleLend` | bug in M, seen only by H's claims | serving a hold, the catalogue lends the copy but never crosses the hold off |
| `LibraryDeskHoldsOneReaderPerBook` | must hold | the desk claims `oneReaderPerBook` (true: one copy each, and the copy goes back after the desk marks the reader idle) |

## Measured (release, this container, shared CPUs)

M side: the literal DESIGN.md harness stops once it sets a refused message aside (a `giveBack` of a book on the
shelf, or a second request from a reader with a hold). With `afterRefusal` (`Systems/HarnessAfterRefusal`) the
catalogue's side holds: 2044 states, 0.50 s.

| System / variant | Full | H side (`DeskWithCatalogueStandIn`) | M side (`CatalogueHarness`) | Split verdict by DESIGN.md | Equals full? |
| --- | --- | --- | --- | --- | --- |
| LibraryDesk | held, 284 states, 0.19 s | held, 444 states, 0.32 s | stopped, 65 states, 0.19 s | `noMixUps` held (split); `everyReaderGetsABook` full (lost condition); the catalogue's claim undecided (harness stops) | yes for what the split decides |
| BugForgetHold | violated `NoUnacceptedMessage`, 100 states, 0.10 s; `noMixUps` alone: stopped (the refused request leaves nothing to run), 201 states | violated `NoUnacceptedMessage`, 64 states, 0.11 s; `noMixUps` alone: violated, 146 states | stopped, 65 states | violated: the H-side run has the free choice say `onHold` with the copy on the shelf, so it does not replay; checked in full: violated | yes, by the full fallback |
| BugDoubleLend | violated `NoUnacceptedMessage`, 318 states, 0.28 s; `noMixUps` alone: violated, 384 states | violated `noMixUps`, 324 states, 0.28 s | stopped, 65 states | violated: the H-side run serves the hold twice in a row (the stand-in lost `copies > 0`), which the system cannot; checked in full: violated | yes, by the full fallback (note the full check's first finding is a different claim) |
| HoldsOneReaderPerBook | held, 284 states, 0.18 s | violated `oneReaderPerBook`, 176 states, 0.09 s (spurious) | stopped, 65 states | held (replay fails, checked in full) | yes, by the full fallback |
