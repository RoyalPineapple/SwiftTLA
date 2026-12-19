# Construct ledger

The construct ledger records the Swift test declarations associated with
active construct rows. Product CI reports test execution separately.

## Files

- `constructs.json` — the ledger. One entry per construct row.
- `STATUS.md` — generated status page. Do not edit it by hand.
- [`scripts/check-construct-ledger.py`](../../scripts/check-construct-ledger.py)
  — the checker.

## Entry fields

| field | meaning |
|---|---|
| `id` | the row ID, for example `I5ak` |
| `title` | the row's title line |
| `state` | `open`, `closed` or `retired` |
| `tests` | list of `{file, suite, test}`: a `Tests/**/*.swift` file, the suite type name (or `@Suite` display name), the test function name (or `@Test` display name) |
| `layers` | which backstop layers cover the row: `ledger-tests`, `differential`, `corpus`, `in-compiler-validation`. Claim a layer only with evidence: `ledger-tests` exactly when `tests` is non-empty |
| `open` | one line: what the row itself says is still open |
| `note` | optional scope and evidence details. Required for a retired row, where it explains which implementation or proof was removed |

## The rule

Closed rows should name guarding tests.

- On every pull request and push to `main`, the `Construct ledger` workflow
  runs `python3 scripts/check-construct-ledger.py --check-status`. It fails
  when a named test file, suite or test disappears, or when `STATUS.md` is
  stale.
- A closed row that names no test is listed under "Closed rows with no
  guarding test" in `STATUS.md`. That list is the work queue. `--strict`
  turns it into an error once the list is empty.
- Keep the ID of a retired row in the ledger. A retired row records a historical
  obligation tied to a removed implementation or proof artifact. Leave its
  tests and layers empty. Current coverage of related behavior belongs to the
  active row that describes that behavior.

## Adding or changing a row

1. Add or change the entry in `constructs.json`. Name the tests that would
   fail if the construct broke. Name only tests you have read.
2. Run `python3 scripts/check-construct-ledger.py --write-status` and commit
   `STATUS.md` with the change.

## Authored Swift vocabulary

The `language` section of [constructs.json](constructs.json) records the
[Train 11 entry vocabulary](https://github.com/RoyalPineapple/SwiftTLA/tree/62fc3ff0bb6fc53cec8dd1f629cc86898ce77f5f).
Its 84 case IDs describe placements and combinations in the public authoring
surface and the checking APIs needed to interpret their results. Each case
records the entry disposition, a source-based rule, production anchors,
related historical obligations, test leads and evidence still due. The 37
entry macro signatures have their own case cross-references, including
compiler-only roles. Keep all existing case IDs and record explicit
additions, withdrawals or tighter placement rules.

| Entry disposition | Cases |
| --- | ---: |
| Supported | 70 |
| Conditional | 6 |
| Rejected | 5 |
| Outside the public authoring surface | 2 |
| Ownership decision pending | 1 |

The historical implementation and proof ledger retains all 121 rows,
including the retired obligations. Its closed-row count measures those
obligations and carries no language coverage credit. A test lead names
a source to review. A recorded observation identifies an executed result
by its revision, artifact digest and scope.

At the batch 2 review base `4bb5bb5f`, the inventory establishes zero fully
qualified cases out of the 76 claimed supported or conditional cases and
zero fully qualified rejections out of the five rejected cases. Partial
older results remain recorded. In particular, the direct-process diagnostic
passed for separate clients, the guard/no-op test compared enabledness,
public sends and native edges, and a pending transfer passed its separate
configured TLC check. A zero-member process fixture passed, with the
zero-process Bakery comparison still due. These observations apply to the
revisions identified in the ledger. The new placement, range, key lookup
and suspension controls await the assembled candidate's test run.

For a new or revised case, include the motivating model, precise rule,
supported example and a boundary or negative example. Attach results from
the generated machine and public dispatch, plus independent configured
TLC when the result is in the formal model. A compiler-only diagnostic
or a host effect can have a different comparison boundary. Explain that
boundary in the row.
