# afm-cli

A Swift command-line interface tool for interacting with macOS Apple Intelligence foundation models.

## Features

- **Generate text** using Apple Intelligence foundation models
- **Structured JSON output** via `--schema` flag using `DynamicGenerationSchema`
- **Multiple input methods**: command-line arguments, files, or stdin (pipe)
- **File validation** to ensure compatible input
- **System prompt** support for controlling response style and format
- **Conversation management** with automatic context window overflow recovery
- **Help** and **Version** commands
- Comprehensive error handling for unsupported systems

## Requirements

- macOS 26.0 (Tahoe) or later
- Apple Silicon Mac (M1, M2, M3, M4, M5 or later)
- Apple Intelligence enabled in System Settings
- Xcode 26.0 or later (only required for building from source)

## Installation

### Homebrew (Recommended)

Install using Homebrew from the custom tap:

```bash
brew tap CreevekCZ/tap
brew install afm-cli
```

Or install in one command:

```bash
brew install CreevekCZ/tap/afm-cli
```

This will:
1. Add the custom tap repository
2. Download and install the pre-built binary
3. Make it available in your PATH

To update to the latest version:

```bash
brew upgrade afm-cli
```

### From Source

Run the install script from the project root:

```bash
./install.sh
```

This will:
1. Build the project in Release mode
2. Install the executable to `/usr/local/bin/afm-cli` (or `~/bin/` if sudo is not available)
3. Make it executable and verify the installation

## Usage

### Help

```bash
afm-cli --help
# or
afm-cli -h
```

### Version

```bash
afm-cli --version
# or
afm-cli -v
```

### Generate Text (Default Behavior)

Generate text using Apple Intelligence foundation models. The `generate` command is the default behavior:

```bash
# Basic usage - prompt as positional argument
afm-cli "What is Swift?"

# Explicit prompt option
afm-cli --prompt "Explain machine learning"

# From file
afm-cli --file prompt.txt

# From stdin (pipe)
echo "What is Apple Intelligence?" | afm-cli

# Multiple words as prompt
afm-cli "Write a short story about a robot learning to paint"

# With system prompt/pre-prompt to define response style
afm-cli --system-prompt "Respond in JSON format" --prompt "List 3 colors"
afm-cli -s "Write as a haiku" "Describe the ocean"
afm-cli --system-prompt "Use technical language" "Explain quantum computing"

# With conversation save/load
afm-cli -c conversation.json "Start a conversation"
afm-cli -c conversation.json "Continue our discussion"
```

### Structured JSON Output

Use `--schema` (or `--json-schema`) to request JSON Schema **Draft 2020-12** output. Apple’s native guidance handles representable shapes and string enums. For objects, use `"additionalProperties": false` when the schema should require a closed list of keys. Open objects use plain JSON generation so arbitrary keys remain available. An independent, lossless validator checks the schema before anything is printed or saved. Model guidance omits non-validation annotations such as `$comment`, `examples`, and extension metadata and bounds descriptions.

Supports all JSON types, boolean schemas, composition, conditional validation, and recursive references. Output is exactly one JSON value, or the command fails with empty stdout. This guarantees validation of emitted output, not that the model can satisfy every schema. `format` uses the standard annotation-only default; `default` and content annotations do not mutate or validate the instance.

`--timeout SECONDS` defaults to **60 seconds per attempt** (1–3600). Invalid JSON or constraint violations can trigger two correction attempts. Context-overflow recovery shares the same **three-call total budget**: up to approximately 180 seconds of model time at the default. Timeout or refusal stops immediately. Timeout exits **124**; other failures exit **1**. Only the final valid response is saved to conversation history. Input text is never truncated to satisfy a string constraint.

Schema preflight has a separate 10-second deadline. Draft 2020-12 is the default when `$schema` is absent. Common Draft 7 schemas using shared object, string, numeric, homogeneous-array and composition keywords are accepted. Draft 7 references, tuple-form `items`, `additionalItems`, and `dependencies` require migration to Draft 2020-12. Schema files can be symlinks to regular files and use UTF-8, UTF-16, or UTF-32, with or without a byte-order mark.

References resolve against the supplied schema path or the current directory for inline input. Bundled standard meta-schemas, embedded resources, local files, `$id`, and anchors work offline. JSON Pointer references must identify schema positions. Unresolved HTTP(S) resources fail without network access. Limits are 1 MiB per schema file, 64 files/8 MiB total, 1 MiB of model response, and 256 nested validation evaluations. Exceeding a limit fails the operation.

The validator is a patched, vendored v0.14.0 of `swift-json-schema`; provenance and local changes are in `Vendor/swift-json-schema/AFM-PATCHES.md`. Meta-schemas are embedded in the executable, so a relocated/Homebrew binary does not depend on the build directory or a resource bundle.

Unicode string lengths count code points, and property names use exact Unicode comparison.
One validator representation limit remains explicit: objects containing two distinct but
canonically equivalent keys (for example `é` and `e\u0301` together) are rejected, never merged silently.

The deadline mitigates issue #3’s reported hang. The reporter’s exact long input is still needed to establish its original cause; a watchdog timeout is not treated as a successful hang regression.

Developer checks: `swift test`, `swift test --package-path Vendor/swift-json-schema`,
`bash scripts/check-deadline.sh`, and `swiftlint lint --strict --config swiftlint.yml`.
Build an archive with `bash scripts/package-release.sh VERSION OUTPUT_DIRECTORY`.
Use `auto` to name it after the compiled version. Packaging checks the version and architecture, includes license notices, and refuses to overwrite an archive. It creates a hardened, ad hoc-signed binary for local use by default. For a public archive, set `AFM_DISTRIBUTION=1` and `AFM_SIGN_IDENTITY` to a Developer ID Application identity. This mode checks the identity and requires a secure timestamp. The signed executable still needs notarization before distribution.

```bash
# Inline JSON schema
afm-cli --schema '{"type":"object","properties":{"name":{"type":"string"},"population":{"type":"integer"}},"required":["name","population"]}' \
  "Tell me about Tokyo"

# Schema from a file
afm-cli --schema schema.json "List three Swift features"

# Nested schema (object with array property)
afm-cli --schema '{"type":"object","properties":{"items":{"type":"array","items":{"type":"string"}}}}' \
  "List five fruits"

# Combined with system prompt
afm-cli -s "You are a JSON API" --schema schema.json "Rate Swift as a language"
```

**Example `schema.json`:**
```json
{
  "title": "LanguageRating",
  "type": "object",
  "properties": {
    "name":        { "type": "string",  "description": "Language name" },
    "score":       { "type": "number",  "description": "Score from 0 to 10" },
    "pros":        { "type": "array",   "items": { "type": "string" } },
    "recommended": { "type": "boolean" }
  },
  "required": ["name", "score"]
}
```

The command writes one JSON value. Key order and whitespace can vary.
```json
{
  "name": "Swift",
  "pros": ["Safe", "Fast", "Expressive"],
  "recommended": true,
  "score": 9.2
}
```

**Options:**
- `--schema PATH_OR_JSON` — File path or inline JSON schema string
- `--json-schema PATH_OR_JSON` — Alias for `--schema`

### System Prompt (Pre-Prompt)

You can optionally provide a system prompt to guide the model's response style, format, or tone:

```bash
# Define response format
afm-cli --system-prompt "Respond in JSON format" --prompt "List 3 colors"

# Define writing style
afm-cli -s "Write as a haiku" "Describe the ocean"

# Define tone/approach
afm-cli --system-prompt "Use technical language" "Explain quantum computing"
afm-cli --system-prompt "Explain like I'm 5 years old" "What is gravity?"
```

The system prompt is prepended to your user prompt and helps guide how the model should respond. This is useful for:
- Defining output format (JSON, XML, markdown, etc.)
- Setting writing style (poetry, technical, casual, etc.)
- Specifying tone (professional, friendly, educational, etc.)
- Providing context or constraints

**Options:**
- `-s, --system-prompt TEXT` - Provide system prompt directly
- `--pre-prompt TEXT` - Alias for `--system-prompt`

### Conversation Management

Save and load conversation history using JSON files:

```bash
# Start a new conversation (creates file if it doesn't exist)
afm-cli -c conversation.json "Hello, I'm learning Swift"

# Continue the conversation (loads previous messages)
afm-cli -c conversation.json "Can you explain closures?"

# The conversation file stores the full history
cat conversation.json
```

**How it works:**
- If the file doesn't exist, a new conversation is created
- If the file exists, previous messages are loaded and included in the context
- Each exchange (user prompt + assistant response) is automatically saved
- The conversation maintains full context for multi-turn dialogues

**Context window overflow recovery:**
The on-device model has a 4096-token context window. When a long conversation
exceeds this limit, the tool automatically retries the request keeping only the
most recent 6 messages (3 exchanges). A warning is printed to stderr so you
know truncation occurred. The saved history retains all prior messages.

If an existing conversation cannot be loaded, the CLI warns and keeps the file intact. If saving a valid response fails, it reports the problem on stderr and still emits the response with exit status 0.

**Options:**
- `-c, --conversation PATH` - Path to JSON file for saving/loading conversation

### File Input Limitations

When using the `--file` option, the following restrictions apply:

- **Maximum file size**: 1 MB
- **Encoding**: UTF-8 text only
- **Format**: Plain text files only (binary files are rejected)
- **Content validation**:
  - File must not be empty
  - File must contain actual text (not just whitespace)
  - File must not contain null bytes (binary data)
  - File must contain mostly printable characters (≤5% non-printable allowed)

**Examples of invalid files:**
- Binary files (images, executables, etc.)
- Files larger than 1 MB
- Empty files or files with only whitespace
- Files with unsupported encodings (non-UTF-8)

**Error messages** will clearly indicate why a file was rejected.

## Building

### Using Xcode

1. Open `afm-cli.xcodeproj` in Xcode
2. Select the `afm-cli` scheme
3. Build (⌘B) or Run (⌘R)

### Using Command Line

```bash
# Debug build
xcodebuild -project afm-cli.xcodeproj -scheme afm-cli -configuration Debug build

# Release build
xcodebuild -project afm-cli.xcodeproj -scheme afm-cli -configuration Release build
```

## Error Handling

The tool provides detailed error messages for various scenarios:

### System Requirements
- **Framework not available**: Clear message about requirements
- **macOS version too old**: Version check error
- **Not Apple Silicon**: Hardware check error
- **Apple Intelligence not enabled**: Runtime error with guidance
- **Models not downloaded**: Runtime error with troubleshooting steps

### Context Window
The on-device model supports up to **4096 tokens** for the combined total of
instructions, conversation history, prompt, and response. When this limit is hit:

- **With `--conversation`**: The oldest messages are automatically dropped and
  the request is retried once, within the shared three-call budget.
- **Without `--conversation`**: An error is shown with advice to shorten your
  prompt or split the request into smaller parts.

### Schema Errors (`--schema`)
- **Invalid JSON / file not found**: Clear error identifying the input
- **Invalid schema / unsupported dialect**: Fails before inference
- **Unresolved references / invalid regex**: Fails explicitly; no network retrieval
- **Invalid generated JSON**: Up to two bounded repairs, then failure with empty stdout
- **Timeout**: Exit 124, no conversation mutation

### File Input Validation
- **File does not exist**: Clear error with file path
- **File too large**: Shows actual size and maximum allowed (1 MB for prompts)
- **Invalid encoding**: Indicates UTF-8 requirement
- **Binary file detected**: Identifies null bytes or excessive non-printable characters
- **Empty file**: Rejects files with no content or only whitespace
- **File read errors**: Provides specific error details

### Usage Errors
- **No prompt provided**: Shows usage examples
- **Invalid options**: Clear error messages for malformed arguments

## License

This project is licensed under the MIT License - see the [LICENSE](LICENSE) file for details.

Created by Jan Kožnárek on 14.11.2025.
