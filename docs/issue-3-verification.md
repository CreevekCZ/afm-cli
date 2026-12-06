# Issue 3: implementation and verification

Verified 2026-09-18 on macOS 27.0 (26A428) / Xcode 27 (27A266a), Apple Silicon. Source changes are on
the existing checkout; no release was published and no existing v0.2.0 artifact
was overwritten.

## Contract

- String enums reach native Foundation Models guidance, including array items.
- Original Draft 2020-12 schemas remain the validation authority. Non-projectable
  schemas use plain JSON generation. Invalid output is never printed or saved.
- Lossless numeric validation, code-point lengths, ECMA-262 patterns, offline
  references, and fail-closed evaluation errors are covered by regressions.
- Three model invocations maximum, shared across schema repair and overflow.
  The default deadline is 60 seconds per invocation; timeout/refusal is terminal.
- Preflight is bounded separately at 10 seconds. Model tasks own no stdout or
  persistence. Cancellation-unaware late results cannot commit.
- Meta-schemas are embedded: the released executable needs no resource bundle.

## Evidence

- 97 CLI tests pass with complete Swift concurrency checking. After correcting
  the executable regression scripts, 28 focused schema, lifecycle, and
  conversation tests were rerun and passed.
- 200 vendored validator tests pass, including 381 Draft 2020-12 conformance
  groups. Local corrections and the changed vocabulary regression expectation
  are documented in `Vendor/swift-json-schema/AFM-PATCHES.md`.
- Strict SwiftLint passes. The SwiftUI heuristic audit was reviewed: this CLI
  has no view update paths; synchronous input reads precede generation, and the
  intentionally detached deadline task has synchronized completion and explicit
  caller cancellation handling.
- A fresh SwiftPM Release build passed on September 18. Xcode Release build/test
  evidence is from September 15; it was not rerun for the script-only correction.
- A standalone harness with a backend that never completes exits 124 with empty
  stdout in 0.292 seconds (0.1-second deadline plus process startup).
- `check-cli-boundaries.py` now uses ISO-8601 dates accepted by the conversation
  loader. The old numeric-date fixture was rejected and did not establish
  preservation of a successfully loaded conversation. A successful load/save
  probe on a separate copy now verifies the original message and creation date
  survive and the new response is appended. Failure checks reject load warnings.
- Five invalid-input executable checks, an unsatisfiable enum/length schema
  exhausting three attempts, and a live one-second timeout all pass with empty
  failure stdout and byte-identical original conversation data. The timeout
  exits 124 in 1.074 seconds. Temporary files are isolated from user history.
- A relocated standalone Release executable, with no resource bundle, passed:
  - Original issue enum prompt: `labels: ["security"]`, 0.624 seconds.
  - `maxLength: 80`: `Translates source code into machine code.`, 0.626 seconds.
  - `maxLength: 200`: `Parses code, checks types, optimizes, and generates executable code.`, 0.707 seconds.
  - Synthetic approximately 2 KiB input: in-taxonomy labels, 1.197 seconds.
- Both Python scripts pass syntax checks; strict SwiftLint reports zero
  violations and `git diff --check` passes. Review increased the live smoke
  harness outer watchdog to 200 seconds to include preflight and process
  overhead; the CLI's 60-second per-attempt contract is unchanged.

## Remaining boundaries

The issue reporter's exact long input is not attached to the issue. The original
macOS 26.5.2 stall has therefore not been reproduced or attributed; the watchdog
is verified containment, not a claim of root-cause resolution. Live checks here
used macOS 27, not the reporter's OS/runtime.

These are issue-specific checks, not proof of exhaustive JSON Schema conformance
or generation reliability. The main vendor conformance runner excludes optional
fixtures, and its coverage does not substitute for full CLI integration coverage.
Refusal non-retry behavior is supported by source inspection and a generic
terminal-error test, not a live reproduction of the reporter's exact refusal.
The deadline is per attempt: three attempts can approach 180 seconds of model
time plus preflight. The macOS 27 modernization proposals remain separate work.

The upstream object representation cannot retain two distinct canonically
equivalent keys in one object. Such inputs now fail explicitly instead of being
merged. This limit and resource/depth limits are documented in the README.

## Reproduce

```sh
swift test -Xswiftc -strict-concurrency=complete
swift test --package-path Vendor/swift-json-schema
swiftlint lint --strict --config swiftlint.yml
bash scripts/check-deadline.sh
bash scripts/package-release.sh VERSION OUTPUT_DIRECTORY
python3 scripts/live-schema-smoke.py /absolute/path/to/afm-cli
python3 scripts/check-cli-boundaries.py /absolute/path/to/afm-cli
```

The live scripts deliberately make on-device model requests. Other tests do not.
