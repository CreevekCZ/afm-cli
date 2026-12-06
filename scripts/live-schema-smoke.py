"""Live Foundation Models checks. Pass the exact newly built CLI executable."""
import json
import subprocess
import sys
import time

binary = sys.argv[1]
taxonomy = ["technical", "policy", "governance", "performance", "security", "compliance"]
schema = {"type": "object", "properties": {
    "labels": {"type": "array", "items": {"type": "string", "enum": taxonomy}},
    "reason": {"type": "string"}}, "required": ["labels", "reason"]}
cases = [
    ("issue-3-enum", schema, "Classify: The new encryption library has a buffer overflow vulnerability."),
    ("issue-3-native-enum", {**schema, "additionalProperties": False},
     "Classify: The new encryption library has a buffer overflow vulnerability."),
    ("maxLength", {"type": "object", "properties": {"summary": {"type": "string", "maxLength": 80}}, "required": ["summary"]},
     "Explain what a compiler does in a concise summary."),
    ("maxLength200", {"type": "object", "properties": {"summary": {"type": "string", "maxLength": 200}}, "required": ["summary"]},
     "Explain the responsibilities of a compiler, including parsing, type checking, optimization and code generation."),
    ("synthetic-long-input", schema, "Classify the following report: " +
     "The engineering team reviewed software performance, documented policy decisions, and measured response times. " * 19)
]
failed = False
for name, specification, prompt in cases:
    started = time.monotonic()
    # Allow 10 seconds of preflight + three 60-second attempts + process overhead.
    result = subprocess.run([binary, "--timeout", "60", "--schema", json.dumps(specification), "--prompt", prompt],
                            capture_output=True, text=True, timeout=200)
    print(json.dumps({"case": name, "seconds": round(time.monotonic() - started, 3),
                      "exit": result.returncode, "stdout": result.stdout, "stderr": result.stderr}), flush=True)
    if result.returncode != 0:
        assert result.stdout == "", "Failure leaked output"
        failed = True
        continue
    value = json.loads(result.stdout)
    if name in ("maxLength", "maxLength200"):
        maximum = specification["properties"]["summary"]["maxLength"]
        assert isinstance(value["summary"], str) and len(value["summary"]) <= maximum
    else:
        assert isinstance(value["labels"], list) and value["labels"] and all(label in taxonomy for label in value["labels"])
        assert isinstance(value["reason"], str)
sys.exit(1 if failed else 0)
