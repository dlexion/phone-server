#!/usr/bin/env python3
import json
import re
import sys

# Forbidden targets defined in AGENTS.md Section 3:
# - ~/.config/rclone/rclone.conf
# - ~/phone-server/.secrets/*
# - ~/phone-server/.secrets/
FORBIDDEN_PATTERN = re.compile(
    r"(\.secrets/|\.secrets\b|rclone\.conf|(?<![\w.-])[\w-]*\.env\b(?!\.example\b))",
    re.IGNORECASE,
)

# Non-I/O UI/planning tools that cannot read/write files or run commands.
EXEMPT_TOOLS = {
    "update_focus",
    "update_steps",
    "ask_question",
    "enter_plan_mode",
    "exit_plan_mode",
}


def emit(decision, reason=None):
    payload = {"decision": decision}
    if reason:
        payload["reason"] = reason
    print(json.dumps(payload))


def iter_strings(value):
    if isinstance(value, str):
        yield value
    elif isinstance(value, dict):
        for item in value.values():
            yield from iter_strings(item)
    elif isinstance(value, list):
        for item in value:
            yield from iter_strings(item)


def main():
    try:
        raw_input = sys.stdin.read()
        if not raw_input.strip():
            emit("deny", "SECURITY GUARD ERROR: Empty hook payload (fail-closed).")
            return
        data = json.loads(raw_input)
        if not isinstance(data, dict) or not isinstance(data.get("toolCall"), dict):
            emit("deny", "SECURITY GUARD ERROR: Unexpected hook payload schema (fail-closed).")
            return
    except Exception as exc:
        emit("deny", f"SECURITY GUARD ERROR: Failed to parse hook payload ({exc}) (fail-closed).")
        return

    tool_call = data["toolCall"]
    name = tool_call.get("name", "")
    args = tool_call.get("args", {})

    if name in EXEMPT_TOOLS:
        emit("allow")
        return

    for text in iter_strings(args):
        match = FORBIDDEN_PATTERN.search(text)
        if match:
            emit(
                "deny",
                f"SECURITY VIOLATION (AGENTS.md Section 3): Tool '{name}' attempted to access forbidden secrets target ('{match.group(0)}').",
            )
            return

    emit("allow")


if __name__ == "__main__":
    main()
