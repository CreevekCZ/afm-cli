# AFM CLI v0.3.0

## Structured output

- Enforces string enums in arrays and validates `maxLength` in Unicode code points. Invalid output can trigger up to two correction attempts. Every successful structured reply passes schema validation before reaching stdout or conversation history.
- Supports Draft 2020-12 schemas, offline references, boolean schemas, composition, and open objects. An empty fragment on `$id` resolves the same way as an identifier without a fragment. The native Apple schema guides closed, representable shapes. Other shapes use plain JSON generation with the same validator.
- Accepts common Draft 7 schemas using shared keywords. Draft 7 references, tuple-form `items`, `additionalItems`, and `dependencies` require migration. Schema files can be symlinks to regular files and can use UTF-8, UTF-16, or UTF-32.
- Keeps large comments, examples, defaults, and extension metadata out of model requests. Post-validation still uses the full schema. JSON whitespace and object key order can vary.

## Generation and conversation history

- `--timeout SECONDS` sets the deadline for each attempt. It defaults to 60 seconds and exits 124 on timeout. Schema repairs and conversation overflow recovery share a maximum of three model calls.
- Conversation truncation still warns on stderr. Unreadable conversation files remain intact. If saving a valid reply fails, the CLI reports the error and still returns the reply.
- The enum and string-length changes address [issue #3](https://github.com/CreevekCZ/afm-cli/issues/3). The timeout bounds a stuck attempt. The exact long-input stall reported on macOS 26.5.2 still needs reproduction on that runtime.

## Local archive

Build with `bash scripts/package-release.sh 0.3.0 OUTPUT_DIRECTORY`. The archive includes the executable and dependency notices. The default signature is hardened and ad hoc for local validation. A public distribution needs its release signature and notarization checked separately.

The December 1 rehearsal archive is `afm-cli-v0.3.0-darwin-arm64.tar.gz` at the repository root. The Developer ID release candidate is built separately.

The rehearsal archive SHA-256 is `7d7cde1283a636b23c63ca4aa7fd4c365a177fed39ed6333cfbc89e1c0b6b73a`.

## December 1 rehearsal verification

- SwiftPM strict-concurrency checking and the selected Xcode 27.3 Release build and test passed. Both runners passed 106 CLI tests. The vendor suite passed 200 tests and 381 Draft 2020-12 fixture groups.
- The relocated package passed 22 legacy schema smoke checks on arm64 macOS 27.2.1. The original enum prompt returned `security`. The 80- and 200-code-point cases returned 80 and 156 code points. The 2,121-byte synthetic issue input completed in 0.916 seconds. The live one-second deadline returned status 124 in 1.074 seconds and preserved the existing history byte-for-byte.
- The differential run reproduced out-of-enum and overlength replies in v0.2.0. It also checked open keys, annotations, Draft 7, UTF-16, symlinks, old prompt entry points, history recovery, and both reference-sibling regressions through the packaged executable.
- An isolated Homebrew install and upgrade switched the active executable from v0.2.0 to v0.3.0. The linked binary and all five notice files matched the archive, and a separate `brew test` passed. Homebrew's subsequent core tap clone was stopped after the new keg was active.
- The rehearsal executable declares macOS 26.0 as its minimum and passes strict signature verification with the same Apple Development team as v0.2.0. Gatekeeper rejects the rehearsal signature. See the [release runbook](docs/release-v0.3.0-runbook.md) for distribution checks.
