#!/bin/bash
# Build a relocatable archive with its distribution notices.
set -euo pipefail
requested="${1:?Usage: package-release.sh VERSION|auto OUTPUT_DIRECTORY}"
output_dir="${2:?Usage: package-release.sh VERSION|auto OUTPUT_DIRECTORY}"
case "$requested" in *[!a-zA-Z0-9._-]*|'') echo 'Invalid version' >&2; exit 1;; esac

identity="${AFM_SIGN_IDENTITY:--}"
distribution="${AFM_DISTRIBUTION:-0}"
case "$distribution" in 0|1) ;; *) echo 'AFM_DISTRIBUTION must be 0 or 1' >&2; exit 1;; esac
if [[ "$distribution" == 1 ]]; then
    identities="$(/usr/bin/security find-identity -v -p codesigning)"
    if ! awk -v requested="$identity" '
        /"Developer ID Application:/ {
            name = $0
            sub(/^[^"]*"/, "", name)
            sub(/"$/, "", name)
            if ($2 == requested || name == requested) matched = 1
        }
        END { exit !matched }
    ' <<< "$identities"; then
        echo 'Distribution requires AFM_SIGN_IDENTITY to name a valid Developer ID Application identity or its hash.' >&2
        exit 1
    fi
fi

repo_dir="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$output_dir"
output_dir="$(cd "$output_dir" && pwd)"

cd "$repo_dir"
build=(swift build -c release)
if [[ -n "${AFM_BUILD_SCRATCH:-}" ]]; then build+=(--scratch-path "$AFM_BUILD_SCRATCH"); fi
"${build[@]}" --product afm-cli
bin_dir="$("${build[@]}" --show-bin-path)"
binary="$bin_dir/afm-cli"
reported="$("$binary" --version)"
if [[ "$reported" =~ ^afm-cli\ ([0-9]+\.[0-9]+\.[0-9]+)$ ]]; then
    version="${BASH_REMATCH[1]}"
else
    echo "Unexpected executable version: $reported" >&2
    exit 1
fi
if [[ "$requested" != auto && "$requested" != "$version" ]]; then
    echo "Requested version $requested differs from executable version $version" >&2
    exit 1
fi
if [[ "$(/usr/bin/lipo -archs "$binary")" != arm64 ]]; then
    echo "Release executable must be macOS arm64" >&2
    exit 1
fi

name="afm-cli-v${version}-darwin-arm64"
archive="$output_dir/$name.tar.gz"
if [[ -e "$archive" || -L "$archive" ]]; then
    echo "Refusing to overwrite $archive" >&2
    exit 1
fi

staging="$(mktemp -d "$output_dir/.afm-package.XXXXXX")"
trap 'rm -rf -- "$staging"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
mkdir "$staging/$name"
executable="$staging/$name/afm-cli"
cp "$binary" "$executable"
timestamp=--timestamp=none
if [[ "$distribution" == 1 || ( "$identity" != - && "${AFM_SIGN_TIMESTAMP:-0}" == 1 ) ]]; then
    timestamp=--timestamp
fi
/usr/bin/codesign --force --sign "$identity" --identifier afm-cli --options runtime "$timestamp" "$executable"
/usr/bin/codesign --verify --strict "$executable"
if [[ "$distribution" == 1 ]]; then
    signature="$(/usr/bin/codesign --display --verbose=4 "$executable" 2>&1)"
    if ! grep -q '^Authority=Developer ID Application:' <<< "$signature" ||
       ! grep -q '^Timestamp=' <<< "$signature"; then
        echo 'Distribution signing must produce a Developer ID Application signature with a secure timestamp.' >&2
        exit 1
    fi
fi
cp LICENSE "$staging/$name/"
cp Vendor/swift-json-schema/LICENSE "$staging/$name/LICENSE-JSONSchema"
cp Vendor/swift-collections-LICENSE.txt "$staging/$name/LICENSE-SwiftCollections.txt"
cp Vendor/JSONSchemaSpec-LICENSE.txt "$staging/$name/LICENSE-JSONSchemaSpec.txt"
cp Vendor/swift-json-schema/AFM-PATCHES.md "$staging/$name/NOTICE.md"
COPYFILE_DISABLE=1 tar -czf "$staging/$name.tar.gz" -C "$staging" "$name"
# Same-filesystem hard link publishes the complete archive without clobbering it.
ln -h "$staging/$name.tar.gz" "$archive"
shasum -a 256 "$archive"
