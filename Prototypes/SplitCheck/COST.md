# Why the split costs more than the full check, and the fix (paper only)

## The cause
The member side checks `M` against an environment that sends **anything at any time** (plus, since R14, a switch
that turns draining on and off). That environment has none of the holder's limits: the teller has one request out at
a time, the counter sends only buzzers on its rack. So the member is explored under input sequences the real system
never produces. On every system so far that graph is larger than the whole system (BankVault harness 11,200 states vs
898 full; ParkingLot 22,400 vs 376; LibraryDesk 38,872 vs 284).

## The fix: the environment is a generated stand-in of the holder
Apply the stand-in construction to `H` with the roles swapped. `E = H` minus every field that can't flow into what
`H` sends `M`, what decides whether `H` takes `M`'s outputs, or when `H` drains them. Tests of dropped fields become
free choices, freed steps become unfair (R1 to R4, mirrored). `E` keeps `H`'s own output handler and drain rule, so it
drains exactly when `H` can (no R14 switch: a drain `H` may never take is unfair in `E` by R4).

- **Soundness:** P3 says "E covers H at the wall". It is the same statement as P1 with the roles swapped. It is
  checked the same way (product form, per state) and is guaranteed by the same construction. It isn't circular:
  `E` comes from `H`'s code, and the member side assumes nothing about `M`. The derived promise `D` is no longer
  needed, because `E` sends only what `H` can send.
- **Open walls:** inputs reaching `H` from outside the pair stay unfair free inputs of `E`.
- **Owned members of `H`** that send to `M` are copied into `E` (P0's one-sender rule still applies).
- **Rounds are unchanged:** `E`'s fair steps become obligations on `H`'s side, as `S`'s do on `M`'s side.

## Worked example, counted by hand
**Teller (H)**
- `pending: Bool` (one request out).
- `served`: a private tally with N+1 values that never leaves H. It changes only by H's own unfair step `tick`, so
  every value can occur in every state.
- `ask`: when not pending, send `.ask` to the vault and set `pending = true`. The handler for the answer sets
  `pending = false`.

**Vault (M)**
- `waiting: Bool`.
- `stock`: K+1 values, private. It decides only whether the answer is `yes` or `no`, which is control flow, so the
  stand-in drops it.
- Its answer step, when waiting: if `stock > 0`, decrement and output `yes`; otherwise refill to K and output `no`.
  Then set `waiting = false`.

**The wall:** inbox capacity 1, outbox capacity 1.

**Full check.** The exchange has four phases:
1. idle;
2. ask in the inbox;
3. vault waiting;
4. answer in the outbox.

In phases 1 to 3 every stock value occurs: 3(K+1) states. In phase 4, `yes` leaves stock at 0..K-1 and `no` leaves
it at K: K+1 states. `served` is independent throughout.

**Full = 4(K+1)(N+1).**

**Split, holder side (H with the vault stand-in).** The stand-in keeps only `waiting` and answers yes or no freely.
That gives phases 1 to 3 plus two answers = 5 wall states, times `served`: **5(N+1)**.

**Split, member side today (any sender, R14 switch).** The inbox and `waiting` vary independently: 4 combinations.
- Outbox empty: 4(K+1).
- Outbox `yes`: 4K.
- Outbox `no`: 4.

That makes 8(K+1), times 2 for the switch: **16(K+1)**.

**Split, member side with E = teller stand-in.** E drops `served` and keeps `pending`, so it sends only when no
request is out. That gives the full system's four phases without the tally: **4(K+1)**.

| N = K | Full 4(K+1)(N+1) | Split today 5(N+1)+16(K+1) | Split with holder stand-in 5(N+1)+4(K+1) |
| ---: | ---: | ---: | ---: |
| 1 | 16 | 42 | 18 |
| 3 | 64 | 84 | **36** |
| 9 | 400 | 210 | **90** |
| 99 | 40,000 | 2,100 | **900** |

With the holder stand-in the split adds instead of multiplying: (wall phases × H's private state) + (wall phases ×
M's private state), against their product. It wins once both sides keep more than a couple of private values.

## When it can't win, and the rule for that
- **Almost nothing is private:** if the generator drops (almost) nothing on either side, then `S ≈ M`, `E ≈ H`, and
  the split checks the system about twice (N = K = 1 above: 18 vs 16). Rule: split a wall only when the generator
  drops something on both sides. Otherwise check in full and say why.
- **The deli** fits the pattern. The counter's stand-in keeps the rack and what is outstanding, and drops the to-go
  window's bags. The kitchen's stand-in drops `onHand`, `vanCalled` and the van. The study's numbers are 343,216 +
  274,395 vs 106,801,791 at 2 fillings. Those were with a hand-written promise environment and buzzers as labels, and
  need re-counting under the room and refusal rules (A1).
- **Not settled:** does `E` need H's data-independence reduction (buzzers as labels) to stay small? On the toy it
  doesn't. On the deli the study used it.
