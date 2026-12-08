# Construct ledger

The construct ledger ties each construct row of
[`LanguageProofPlan.md`](../Semantics/LanguageProofPlan.md) to the Swift tests
that guard it. It is the first of the five backstop layers: a row's status
comes from CI, not from a hand-ticked box.

## Files

- `constructs.json` — the ledger. One entry per checklist row of the plan.
- `STATUS.md` — generated status page. Do not edit it by hand.
- `extract_plan_rows.py` — lists the plan's rows and what each paragraph
  cites (commits, receipts, theorems, test names). Use it to seed new rows.
- [`scripts/check-construct-ledger.py`](../../scripts/check-construct-ledger.py)
  — the checker.

## Entry fields

| field | meaning |
|---|---|
| `id` | the plan row ID, for example `I5ak` |
| `title` | the row's title line |
| `state` | `open` or `closed`; must equal the plan checkbox |
| `tests` | list of `{file, suite, test}`: a `Tests/**/*.swift` file, the suite type name (or `@Suite` display name), the test function name (or `@Test` display name) |
| `layers` | which backstop layers cover the row: `ledger-tests`, `differential`, `corpus`, `in-compiler-validation`, `lemma`. Claim a layer only with evidence: `ledger-tests` exactly when `tests` is non-empty, `lemma` exactly when `lemmas` is non-empty |
| `lemmas` | optional list of `{module, theorem}` in a top-level `Verification/Semantics/*.tla` module (the modules CI's TLAPS job checks) |
| `open` | one line: what the row itself says is still open |

## The rule

A row is closed only while its named tests exist and pass.

- On every pull request and push to `main`, the `Construct ledger` workflow
  runs `python3 scripts/check-construct-ledger.py --check-status`. It fails
  when a named test file, suite, test or lemma disappears, when a row's
  state differs from the plan, or when `STATUS.md` is stale.
- With `--results <swift test log or xUnit XML>`, the checker also fails
  when a named test did not run, was skipped or failed.
- A closed row that names no test is listed under "Closed rows with no
  guarding test" in `STATUS.md`. That list is the work queue. `--strict`
  turns it into an error once the list is empty.

## Adding or changing a row

1. Add or change the row in `LanguageProofPlan.md` as before.
2. Add the matching entry to `constructs.json`. Name the tests that would
   fail if the construct broke. Name only tests you have read.
3. Run `python3 scripts/check-construct-ledger.py --write-status` and commit
   `STATUS.md` with the change.

## Relation to the prose plan

The plan stays the record of what each construct means, how it was broken
and what is still open. The ledger does not replace that prose and does not
copy it; it records only which tests and lemmas guard each row, so CI can
check them. The `open` field is a one-line pointer to the plan's own words.
