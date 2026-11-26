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

def main():
    try:
        raw_input = sys.stdin.read()
        if not raw_input.strip():
            print(json.dumps({"decision": "allow"}))
            return
        data = json.loads(raw_input)
    except Exception:
        # Fallback to allow if payload parsing fails
        print(json.dumps({"decision": "allow"}))
        return

    tool_call = data.get("toolCall", {})
    name = tool_call.get("name", "")
    args = tool_call.get("args", {})

    # 1. File inspection tools (read_file, view_file)
    if name in ("read_file", "view_file"):
        path = args.get("Path") or args.get("AbsolutePath") or ""
        if FORBIDDEN_PATTERN.search(path):
            print(
                json.dumps(
                    {
                        "decision": "deny",
                        "reason": f"SECURITY VIOLATION (AGENTS.md Section 3): Direct access to forbidden file '{path}' is strictly blocked.",
                    }
                )
            )
            return

    # 2. File modification tools
    if name in ("edit_file", "write_file", "replace_file_content", "multi_replace_file_content", "write_to_file"):
        path = args.get("Path") or args.get("TargetFile") or ""
        if FORBIDDEN_PATTERN.search(path):
            print(
                json.dumps(
                    {
                        "decision": "deny",
                        "reason": f"SECURITY VIOLATION (AGENTS.md Section 3): Modifying secrets file '{path}' is strictly blocked.",
                    }
                )
            )
            return

    # 3. Command execution (run_command)
    if name == "run_command":
        command_line = args.get("CommandLine", "")
        if FORBIDDEN_PATTERN.search(command_line):
            print(
                json.dumps(
                    {
                        "decision": "deny",
                        "reason": "SECURITY VIOLATION (AGENTS.md Section 3): Command accesses forbidden secrets path (.secrets or rclone.conf). The agent is strictly prohibited from reading or modifying secrets directly.",
                    }
                )
            )
            return

    # Default allow
    print(json.dumps({"decision": "allow"}))

if __name__ == "__main__":
    main()
