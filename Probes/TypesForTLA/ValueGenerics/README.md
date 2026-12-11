# Value generics for bounds and constants

**Claim.** A domain or a size written in a type is one fact that the generated machine, the
TLA+ export and the `.cfg` all read. They cannot disagree, and a value of the wrong size does
not compile.

- `Bounded<let Low: Int, let High: Int>`: `Bounded<1, 12>` is TLA+'s `1..12`. The export reads
  `Low` and `High` from the type.
- `Ring<let N: Int>`: `Ring<3>` is the model with `CONSTANT N = 3`. Its nodes are
  `Bounded<1, N>`, which is TLA+'s `1..N`; the 1-based convention needs no type-level
  arithmetic. Its slots are `Slots<N, Bool>`, which is TLA+'s `[1..N -> BOOLEAN]`.

`swift run ValueGenericsProbe` prints 12 HourClock states, 9 states for `Ring<3>`, 16 for
`Ring<4>`, and the `CONSTANT N = …` line that each type implies.

## What Swift 6.4.3 accepts (checked with `swiftc -typecheck`)

| Spelling | Result |
|---|---|
| `struct B<let Lo: Int, let Hi: Int>`, read `Lo...Hi` at run time | compiles |
| `B< -2, 3>` (with a space before the minus) | compiles; `B<-2, 3>` does not parse |
| `extension A where N == 3`, `extension B where Lo == Hi` | compiles |
| `func f<let N: Int>(_: InlineArray<N, Int>) -> Int { N }` and `InlineArray<_, Int>` | compiles; `N` is inferred |
| A literal with the wrong count for `InlineArray<3, Int>` | error: expected '3' elements in inline array literal, but got '2' |
| `A<3>` passed where `A<4>` is expected | error: cannot convert value of type 'A<4>' to expected argument type 'A<3>' |
| `B<5, 1>` (empty range) | **compiles**: no requirement can say `Lo <= Hi` |
| `struct A<let N: Int> where N > 0` | error: expected ':' or '==' |
| `InlineArray<N + 1, Int>` | error: no arithmetic in generic arguments |
| `struct A<let N: UInt8>` | error: 'UInt8' is not a supported value type |
| `let n = 3; A<n>()` | error: a run-time value cannot be a generic argument |
| `InlineArray` `==`, `Hashable`, in a `Set` | **errors**: `InlineArray` is neither `Equatable` nor `Hashable`; `Slots` wraps it |

Not checked here: on Apple platforms, `InlineArray`, and possibly any type with a value
parameter, needs the Swift 6.2 runtime (macOS 26 / iOS 26). The product's deployment target is
macOS 14 (`Package.swift`). The coordinator should check this on the Mac with Xcode 27:
`swiftc -typecheck -target arm64-apple-macosx14.0` on `Sources/ValueGenericsProbe`.
