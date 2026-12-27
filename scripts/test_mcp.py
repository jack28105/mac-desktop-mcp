#!/usr/bin/env python3
"""End-to-end test suite for mac-desktop-mcp server."""

import json
import os
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SERVER_PY = ROOT / "server" / "mcp_server.py"


def run_requests(reqs: list[dict]) -> list[dict]:
    env = dict(os.environ)
    env["MAC_DESKTOP_NO_WATCHER"] = "1"
    payload = "\n".join(json.dumps(r) for r in reqs) + "\n"
    proc = subprocess.run(
        ["python3", str(SERVER_PY)],
        input=payload.encode("utf-8"),
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        env=env,
        timeout=20,
    )
    if proc.returncode != 0:
        raise RuntimeError(f"Server exited {proc.returncode}: {proc.stderr.decode()}")
    return [json.loads(line) for line in proc.stdout.decode("utf-8").splitlines() if line.strip()]


def main() -> None:
    reqs = [
        {"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2024-11-05"}},
        {"jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": {}},
        {"jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": {"name": "check_permissions", "arguments": {}}},
        {"jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": {"name": "trigger_emergency_stop", "arguments": {"reason": "unit-test"}}},
        {"jsonrpc": "2.0", "id": 5, "method": "tools/call", "params": {"name": "mouse_move", "arguments": {"x": 100, "y": 100}}},
        {"jsonrpc": "2.0", "id": 6, "method": "tools/call", "params": {"name": "clear_emergency_stop", "arguments": {}}},
        {"jsonrpc": "2.0", "id": 7, "method": "tools/call", "params": {"name": "get_safety_status", "arguments": {}}},
        {"jsonrpc": "2.0", "id": 8, "method": "tools/call", "params": {"name": "list_windows", "arguments": {}}},
    ]

    responses = {r["id"]: r for r in run_requests(reqs)}

    assert responses[1]["result"]["serverInfo"]["version"] == "1.1.0", "Bad server version"
    tools = [t["name"] for t in responses[2]["result"]["tools"]]
    print(f"[PASS] tools/list -> {len(tools)} tools: {tools}")
    assert len(tools) == 19, f"Expected 19 tools, got {len(tools)}"

    perm_data = json.loads(responses[3]["result"]["content"][0]["text"])
    assert perm_data["ok"] is True
    assert "displays" in perm_data["screen"]
    print(f"[PASS] check_permissions -> displays={perm_data['screen']['display_count']}, ax={perm_data['accessibility']}, screen={perm_data['screen_recording']}")

    estop_on = json.loads(responses[4]["result"]["content"][0]["text"])
    assert estop_on["emergency_stop"] is True

    blocked = json.loads(responses[5]["result"]["content"][0]["text"])
    assert blocked["ok"] is False and blocked.get("emergency_stop") is True
    print("[PASS] emergency stop blocked mouse_move as expected")

    estop_off = json.loads(responses[6]["result"]["content"][0]["text"])
    assert estop_off["emergency_stop"] is False

    safety = json.loads(responses[7]["result"]["content"][0]["text"])
    assert safety["emergency_stop"] is False
    print("[PASS] clear_emergency_stop restored normal state")

    wins = json.loads(responses[8]["result"]["content"][0]["text"])
    assert wins["ok"] is True
    print(f"[PASS] list_windows -> frontmost={wins['frontmost_app']}, count={len(wins['windows'])}")
    print("\nALL TESTS PASSED!")


if __name__ == "__main__":
    main()
