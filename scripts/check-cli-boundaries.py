"""Executable-level failure, timeout, and persistence checks using temporary files."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import time

binary = str(Path(sys.argv[1]).resolve())


def assert_no_load_failure(result):
    assert b'Cannot load conversation' not in result.stderr, result


def assert_preserved_failure(result, expected_exit, conversation, original):
    assert result.returncode == expected_exit, result
    assert result.stdout == b'', result.stdout
    assert_no_load_failure(result)
    assert conversation.read_bytes() == original, 'Failure modified conversation bytes'


with tempfile.TemporaryDirectory(prefix="afm-boundaries-") as directory:
    conversation = Path(directory) / "conversation.json"
    timestamp = "2026-09-18T08:00:00Z"
    fixture = {"messages": [{"role": "user", "content": "Hello", "timestamp": timestamp}],
               "createdAt": timestamp, "updatedAt": timestamp}
    original = json.dumps(fixture).encode()
    conversation.write_bytes(original)

    # Prove this fixture is loaded, not silently replaced with a new conversation.
    # Use a separate copy so failure checks always start with the original bytes.
    probe = Path(directory) / "load-probe.json"
    probe.write_bytes(original)
    result = subprocess.run([binary, "--timeout", "10", "--conversation", str(probe),
                             "--schema", '{"type":"object","properties":{"answer":{"type":"string","enum":["ok"]}},"required":["answer"],"additionalProperties":false}',
                             "--prompt", "Return the requested object."], capture_output=True, timeout=45)
    assert result.returncode == 0, result
    assert_no_load_failure(result)
    assert json.loads(result.stdout) == {"answer": "ok"}
    saved = json.loads(probe.read_bytes())
    assert saved['createdAt'] == fixture['createdAt'], saved
    assert saved['messages'][:1] == fixture['messages'], saved
    assert len(saved['messages']) == 3, saved
    assert saved['messages'][1]['role'] == 'user', saved
    assert saved['messages'][2]['role'] == 'assistant', saved
    assert json.loads(saved['messages'][2]['content']) == json.loads(result.stdout), saved

    cases = [["--schema"], ["--timeout", "-1"], ["--timeout", "0"],
             ["--schema", '{"maxLength":-1}'],
             ["--schema", '{"$ref":"https://example.test/not-loaded"}']]
    for options in cases:
        result = subprocess.run([binary, *options, "--conversation", str(conversation), "--prompt", "Hello"],
                                capture_output=True, timeout=15)
        # Malformed options fail before loading; invalid schemas fail after loading.
        assert_preserved_failure(result, 1, conversation, original)

    # Contradictory constraints force validation failure, not a successful model answer.
    impossible = {"type": "object", "properties": {
        "value": {"type": "string", "enum": ["x"], "maxLength": 0}}, "required": ["value"], "additionalProperties": False}
    result = subprocess.run([binary, "--timeout", "10", "--conversation", str(conversation),
                             "--schema", json.dumps(impossible), "--prompt", "Return the requested object."],
                            capture_output=True, timeout=45)
    assert_preserved_failure(result, 1, conversation, original)
    assert b'No valid JSON after 3 attempts' in result.stderr, result

    started = time.monotonic()
    result = subprocess.run([binary, "--timeout", "1", "--conversation", str(conversation), "--prompt",
                             "Write a detailed 1500-word original story about a botanist exploring a peaceful island."],
                            capture_output=True, timeout=5)
    assert_preserved_failure(result, 124, conversation, original)
    print(f'PASS: valid conversation load/save probe; 5 invalid-input cases, exhausted repairs, '
          f'and live timeout ({time.monotonic()-started:.3f}s); failure stdout empty and original conversation bytes unchanged')
