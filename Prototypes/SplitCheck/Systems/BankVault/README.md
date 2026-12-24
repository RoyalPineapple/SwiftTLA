# BankVault

> Historical: the measurements and harness behaviour below are from the first hand-written pieces (old rules: a door
> harness holding the member `@Owned`). `Split/` now holds split-gen's output (DESIGN.md, "Pieces of one wall"); the
> current verdicts, premises and sizes are in `../../RESULTS.md`.

A teller (`Teller`, the holder) and the vault behind the counter (`Vault`, the member), one wall:
`@Linked(capacity: 1) var vault = Vault()`. Two customers, three amounts (10, 20, 30); the vault starts with two
tens and one twenty and is never refilled. The vault keeps its notes (`tens`, `twenties`) to itself and answers each
withdrawal slip, in order, with `paid(customer:amount:)` or `refused(customer:)`.

The stand-in keeps `pending` (each answer's payload comes from `pending[0]`) and drops `tens` and `twenties`: every
test of a note count becomes `try #oneOf([true, false])`. No `#when` loses a condition, so every claim, liveness
included, is decided on the split.

## Claims

| Claim | Model | Says |
| --- | --- | --- |
| `rightAmount` | Teller | every handout on the counter is the amount the customer asked for |
| `waitingOrServed` | Teller | no customer is both waiting for the vault and has cash on the counter |
| `everyCustomerLeaves` | Teller | always eventually, each customer is neither waiting nor has cash on the counter |
| `vault.notesNeverNegative` | Vault | the note counts never go below zero |
| `vault.everySlipIsAnswered` | Vault | always eventually, no slip of each customer waits in the vault |
| `NoUnacceptedMessage` | built in | the teller never sends a second slip for a customer whose slip is pending (the guard at `Bank.swift:28`, kept) |

## Variants

| Folder | Kind | What changed |
| --- | --- | --- |
| `BankVaultBugTellerGuard` | bug in H | `ask` checks only `waiting`, so a customer with cash still on the counter asks again |
| `BankVaultBugShortPay` | bug in M, seen only by H's claims | asked for thirty with no ten left, the vault pays one twenty and says `paid(.twenty)` |
| `BankVaultHoldsFirstAlwaysPaid` | must hold | the teller claims `firstAnswerIsPaid`: the first answer is never `refused` (true: the vault starts full) |

## Measured (release, this container, shared CPUs)

| System / variant | Full | H side (`TellerWithVaultStandIn`) | M side (`VaultHarness`) | Split verdict by DESIGN.md | Equals full? |
| --- | --- | --- | --- | --- | --- |
| BankVault | held, 898 states, 0.39 s | held, 288 states, 0.14 s | held, 130 states, 0.14 s | held (split) | yes |
| BugTellerGuard | violated `waitingOrServed`, 85 states, 0.10 s | violated `waitingOrServed`, 116 states, 0.06 s | held, 130 states, 0.06 s | violated (replayed: the H-side run is a run of the system) | yes |
| BugShortPay | violated `rightAmount`, 713 states, 0.27 s | violated `rightAmount`, 79 states, 0.08 s | held, 130 states, 0.08 s | violated (H side; the shortest H-side run lets the free choice short-pay the first slip, which the real vault cannot, so the replay fails and the claim is checked in full: violated) | yes, by the full fallback |
| HoldsFirstAlwaysPaid | held, 898 states, 0.39 s | violated `firstAnswerIsPaid`, 53 states, 0.05 s (spurious) | held, 130 states, 0.05 s | held (replay of the spurious run fails, checked in full) | yes, by the full fallback |

The vault's side never stops (unlike the other three systems): the vault's process runs whenever `pending` is not
empty, and an owned member's process blocks the harness's inputs, so every delivery finds `pending` empty and the
guard at `Bank.swift:28` can never fail in the harness. `setAsideRefused` is unreachable here.
