# 🚀 Release v0.3.0

Release v0.3.0 of `afm-cli`, a Swift CLI for interacting with macOS Apple Intelligence foundation models.

## ✨ What's New

**Structured JSON Output**
- **JSON Schema Draft 2020-12** — Use `--schema` or `--json-schema` with inline JSON or a schema file. This release adds offline references, composition, boolean schemas, and open objects.
- **Validated replies** — The CLI enforces array item enums and string limits such as `maxLength`. It checks every structured reply before printing it or saving it to history, with up to two correction attempts.
- **Legacy schemas** — Common Draft 7 schemas still work. Draft 7 references, tuple-form `items`, `additionalItems`, and `dependencies` require migration to Draft 2020-12. JSON key order and whitespace can vary.

**Generation Timeouts**
- **`--timeout SECONDS`** — Set a deadline per attempt. It defaults to 60 seconds. A timeout exits with status 124, emits no reply, and preserves conversation history.
- Array enum and string length validation address [issue #3](https://github.com/CreevekCZ/afm-cli/issues/3). The timeout also bounds a stalled attempt.

**Improvements**
- Large schema comments, examples, and defaults stay out of model requests. The validator still checks the full schema.
- Unreadable conversation files stay intact. If saving fails, the CLI reports the error and returns the valid reply.

## 📦 Upgrade

```bash
brew upgrade CreevekCZ/tap/afm-cli
```

Requires macOS 26.0 or later, Apple Silicon, and Apple Intelligence enabled.

The archive uses a Developer ID signature. Gatekeeper rejects the direct download as unnotarized. Use Homebrew to install or upgrade.

## 🔗 Links

- [Documentation](https://github.com/CreevekCZ/afm-cli#readme)
- [License](https://github.com/CreevekCZ/afm-cli/blob/main/LICENSE) (MIT)
