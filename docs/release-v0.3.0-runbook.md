# AFM CLI v0.3.0 release runbook

## Candidate and remaining checks

- The local rehearsal archive is `afm-cli-v0.3.0-darwin-arm64.tar.gz`. Its SHA-256 is `7d7cde1283a636b23c63ca4aa7fd4c365a177fed39ed6333cfbc89e1c0b6b73a`. It carries an Apple Development signature and Gatekeeper rejects it.
- A public archive requires a valid **Developer ID Application** signing identity and an authenticated `notarytool` Keychain profile. The December 1 signing check found Apple Development and Apple Distribution identities only.
- Verify the signed and notarized executable on an Apple Silicon Mac running macOS 26 with Apple Intelligence enabled. The current live tests ran on macOS 27.2.1. The reporter’s exact long input remains unavailable.
- The live [GitHub release](https://github.com/CreevekCZ/afm-cli/releases) and [Homebrew formula](https://github.com/CreevekCZ/homebrew-tap/blob/main/afm-cli.rb) are still on v0.2.0.

## Source and local checks

Review and commit the intended release source when authorized. The candidate includes the CLI and tests, the Xcode project and resolved dependencies, the SwiftPM manifest and lock file, `Vendor/`, `scripts/`, `build-release-tarball.sh`, `README.md`, and the v0.3.0 release documentation. The two binary tarballs are release assets. Check the staged diff before committing, especially untracked source and dependency files. Record the tested commit and build the public archive from a clean checkout of that exact commit.

Run unit tests, the vendored validator suite, and the deadline harness. For the extracted executable, run the issue-specific live smoke and CLI boundaries scripts, `make test-schema`, and a Homebrew upgrade from v0.2.0 in an isolated prefix.

```bash
swift test -Xswiftc -strict-concurrency=complete
swift test --package-path Vendor/swift-json-schema
bash scripts/check-deadline.sh
swiftlint lint --strict --config swiftlint.yml

python3 scripts/live-schema-smoke.py "$executable"
python3 scripts/check-cli-boundaries.py "$executable"
make test-schema AFM="$executable"
```

## Public archive

Use the current `xcode-select` toolchain. Export `AFM_SIGN_IDENTITY` with the full name or hash of the approved Developer ID Application identity. Set `AFM_NOTARY_PROFILE` to the name of an existing `notarytool` Keychain profile. Use a new release output directory so the signed archive and its checksum can be retained.

```bash
AFM_DISTRIBUTION=1 bash scripts/package-release.sh 0.3.0 "$release_output"
archive="$release_output/afm-cli-v0.3.0-darwin-arm64.tar.gz"

work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
tar -xzf "$archive" -C "$work"
bundle="$work/afm-cli-v0.3.0-darwin-arm64"
executable="$bundle/afm-cli"
codesign --verify --strict "$executable"
codesign --display --verbose=4 "$executable"
ditto -c -k --keepParent "$bundle" "$work/afm-cli-notary.zip"
xcrun notarytool submit "$work/afm-cli-notary.zip" \
  --keychain-profile "$AFM_NOTARY_PROFILE" --wait
```

Record the submission ID and confirm `Accepted`. The ZIP is the submission container for the same signed executable carried in the Homebrew tarball. Keep the signed executable byte-for-byte after submission. Gatekeeper can retrieve the ticket online for a bare command-line tool. Test the downloaded or quarantined executable with Gatekeeper enabled and verify the live smoke on macOS 26. Recompute the final tarball SHA-256 and use that value in the tap. [Apple notarization workflow](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)

## Publish after approval

1. Push the tested release commit and explicitly tag that commit `v0.3.0`. Verify the remote tag points to it.
2. Use the product sections in `RELEASE_v0.3.0.md` as the GitHub release body. The sections beginning with “Local archive” describe the development rehearsal. Create a draft release with the final tarball and check its digest before publishing.

   ```bash
   sed '/^## Local archive$/,$d' RELEASE_v0.3.0.md > "$work/github-notes.md"
   gh release create v0.3.0 "$archive" --repo CreevekCZ/afm-cli \
     --verify-tag --draft --title 'AFM CLI v0.3.0' \
     --notes-file "$work/github-notes.md"
   ```

3. Publish the verified release. Then update only the tarball URL, SHA-256, and version in `CreevekCZ/homebrew-tap`’s `afm-cli.rb`. The URL is `https://github.com/CreevekCZ/afm-cli/releases/download/v0.3.0/afm-cli-v0.3.0-darwin-arm64.tar.gz`. Fetch it and verify the bytes against the approved archive before pushing the tap update.
4. Test `brew upgrade CreevekCZ/tap/afm-cli`, `brew test CreevekCZ/tap/afm-cli`, and `afm-cli --version` in a clean prefix against the public URL. Check release and tap links before updating issue #3.

[GitHub CLI release options](https://cli.github.com/manual/gh_release_create)

## December 1, 2026 rehearsal

- SwiftPM strict concurrency and the selected Xcode 27.3 Release build and tests passed. Each runner passed 106 CLI tests. The vendor suite passed 200 tests including 381 conformance fixture groups. Strict lint and shell checks passed.
- The saved archive and a fresh build packaged from the current source both passed the five live issue probes and the CLI boundary suite on Apple Silicon macOS 27.2.1. The saved archive passed 22 legacy checks. Its synthetic 2,121-byte input completed in 0.961 seconds and the one-second deadline exited 124 in 1.075 seconds, preserving history byte-for-byte.
- The isolated Homebrew run installed v0.2.0, upgraded to the saved candidate, and passed `brew test` at both versions. The active v0.3.0 executable and all five notice files matched the archive.
- The packager rejected both a missing identity and the existing Apple Development identity in distribution mode. Local packaging succeeded and the existing archive overwrite check preserved its checksum.
