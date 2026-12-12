# Construct ledger

The construct ledger ties active construct rows to the Swift tests that guard
them. The result check uses CI test results to validate the named tests.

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

A row is closed only while its named tests exist and pass.

- On every pull request and push to `main`, the `Construct ledger` workflow
  runs `python3 scripts/check-construct-ledger.py --check-status`. It fails
  when a named test file, suite or test disappears, or when `STATUS.md` is
  stale.
- With `--results <swift test log or xUnit XML>`, the checker also fails
  when a named test did not run, was skipped or failed.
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
