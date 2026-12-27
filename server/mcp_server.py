#!/usr/bin/env python3
"""
Mac Desktop Control MCP Server (Stdio JSON-RPC 2.0, zero third-party dependencies).
Universal edition: multi-display screenshots, Accessibility UI tree, mouse/keyboard control,
emergency stop (double-Esc + mouse-override guard), permission onboarding, AppleScript,
clipboard, and native local voice recognition.
"""

import atexit
import base64
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

SERVER_DIR = Path(__file__).resolve().parent
HELPER_BIN = SERVER_DIR / "mac-desktop-helper"

SERVER_INFO = {
    "name": "mac-desktop-control",
    "version": "1.1.0",
}

_estop_watcher_proc = None


def start_estop_watcher() -> None:
    """Spawn background double-Esc emergency-stop watcher if helper exists."""
    global _estop_watcher_proc
    if os.environ.get("MAC_DESKTOP_NO_WATCHER") == "1":
        return
    if not HELPER_BIN.exists():
        return
    try:
        _estop_watcher_proc = subprocess.Popen(
            [str(HELPER_BIN), "watch_emergency_stop"],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
    except Exception:
        _estop_watcher_proc = None


def stop_estop_watcher() -> None:
    global _estop_watcher_proc
    if _estop_watcher_proc is not None:
        try:
            _estop_watcher_proc.terminate()
        except Exception:
            pass
        _estop_watcher_proc = None


atexit.register(stop_estop_watcher)

TOOLS = [
    {
        "name": "check_permissions",
        "description": (
            "Check macOS Accessibility, Screen Recording, Microphone, and Speech Recognition "
            "permissions, emergency-stop state, and all active displays with logical bounds and scale."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {
                "prompt": {
                    "type": "boolean",
                    "description": "If true, trigger macOS system permission prompt when missing.",
                    "default": False,
                }
            },
        },
    },
    {
        "name": "open_permission_settings",
        "description": (
            "Open the exact macOS System Settings privacy pane so the user can grant permissions "
            "with one click."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {
                "pane": {
                    "type": "string",
                    "enum": ["accessibility", "screen_recording", "microphone", "speech"],
                    "description": "Privacy settings pane to open.",
                    "default": "accessibility",
                }
            },
        },
    },
    {
        "name": "get_safety_status",
        "description": "Check whether the physical emergency stop (double-Esc or mouse override) is currently active.",
        "inputSchema": {"type": "object", "properties": {}},
    },
    {
        "name": "trigger_emergency_stop",
        "description": "Activate the emergency stop lock immediately, blocking all mouse and keyboard automation.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "reason": {"type": "string", "default": "Triggered by agent or user"}
            },
        },
    },
    {
        "name": "clear_emergency_stop",
        "description": "Clear the emergency stop lock after confirming with the user that automation may resume.",
        "inputSchema": {"type": "object", "properties": {}},
    },
    {
        "name": "list_windows",
        "description": (
            "List visible macOS desktop windows with app name, window_id, title, pid, "
            "frontmost flag, logical bounds, and multi-display layout."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {
                "on_screen_only": {
                    "type": "boolean",
                    "description": "Only list currently on-screen windows (default true).",
                    "default": True,
                }
            },
        },
    },
    {
        "name": "open_or_focus_app",
        "description": "Launch a macOS application or bring an already-running app to the foreground.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "app_name": {
                    "type": "string",
                    "description": "Application name (e.g., 'WeChat', 'Xcode', 'Google Chrome', 'iPhone Mirroring') or bundle ID.",
                }
            },
            "required": ["app_name"],
        },
    },
    {
        "name": "take_screenshot",
        "description": (
            "Capture a macOS display (supports multi-display via display_index) or a specific window_id, "
            "returning the PNG image plus global logical coordinates. Optionally overlay a 100pt global coordinate grid."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {
                "display_index": {
                    "type": "integer",
                    "description": "1-based display index from check_permissions/list_windows (default 1 = main display).",
                    "default": 1,
                },
                "window_id": {
                    "type": "integer",
                    "description": "Optional window_id from list_windows to capture only that window.",
                },
                "grid": {
                    "type": "boolean",
                    "description": "Overlay a 100pt global logical coordinate grid.",
                    "default": False,
                },
                "max_width": {
                    "type": "integer",
                    "description": "Max output image width in pixels (default 1280).",
                    "default": 1280,
                },
            },
        },
    },
    {
        "name": "get_ui_elements",
        "description": (
            "Read interactive UI elements (buttons, text fields, labels, tabs, menus) of the "
            "frontmost app or a specified app via macOS Accessibility API, returning exact global "
            "(center_x, center_y) click coordinates."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {
                "app_name": {
                    "type": "string",
                    "description": "Optional app name; defaults to the currently frontmost app.",
                },
                "filter": {
                    "type": "string",
                    "description": "Optional case-insensitive substring to filter elements by role/title/value.",
                },
                "max_depth": {"type": "integer", "default": 6},
                "max_elements": {"type": "integer", "default": 120},
            },
        },
    },
    {
        "name": "mouse_click",
        "description": "Move the mouse to global logical coordinates (x, y) and click (protected by emergency stop).",
        "inputSchema": {
            "type": "object",
            "properties": {
                "x": {"type": "number", "description": "Global logical X coordinate."},
                "y": {"type": "number", "description": "Global logical Y coordinate."},
                "button": {"type": "string", "enum": ["left", "right", "middle"], "default": "left"},
                "clicks": {"type": "integer", "default": 1},
                "modifiers": {
                    "type": "array",
                    "items": {"type": "string"},
                    "description": "Optional modifier keys, e.g. ['cmd'] or ['shift'].",
                },
            },
            "required": ["x", "y"],
        },
    },
    {
        "name": "mouse_move",
        "description": "Move the mouse cursor to global logical coordinates (x, y) without clicking.",
        "inputSchema": {
            "type": "object",
            "properties": {"x": {"type": "number"}, "y": {"type": "number"}},
            "required": ["x", "y"],
        },
    },
    {
        "name": "mouse_drag",
        "description": "Click and drag smoothly from (from_x, from_y) to (to_x, to_y).",
        "inputSchema": {
            "type": "object",
            "properties": {
                "from_x": {"type": "number"},
                "from_y": {"type": "number"},
                "to_x": {"type": "number"},
                "to_y": {"type": "number"},
                "duration": {"type": "number", "default": 0.3},
            },
            "required": ["from_x", "from_y", "to_x", "to_y"],
        },
    },
    {
        "name": "mouse_scroll",
        "description": "Scroll at optional global logical coordinates (x, y). Negative delta_y scrolls down; positive scrolls up.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "x": {"type": "number"},
                "y": {"type": "number"},
                "delta_x": {"type": "integer", "default": 0},
                "delta_y": {"type": "integer", "default": -3},
            },
        },
    },
    {
        "name": "type_text",
        "description": "Type text into the currently focused field (supports Chinese, English, Emoji, Unicode).",
        "inputSchema": {
            "type": "object",
            "properties": {
                "text": {"type": "string"},
                "press_enter": {"type": "boolean", "default": False},
            },
            "required": ["text"],
        },
    },
    {
        "name": "press_hotkey",
        "description": "Press a keyboard shortcut or special key, e.g. ['cmd', 'c'], ['cmd', 'space'], ['enter'], ['escape'].",
        "inputSchema": {
            "type": "object",
            "properties": {
                "keys": {"type": "array", "items": {"type": "string"}}
            },
            "required": ["keys"],
        },
    },
    {
        "name": "get_clipboard",
        "description": "Read the current plain-text content of the macOS clipboard.",
        "inputSchema": {"type": "object", "properties": {}},
    },
    {
        "name": "set_clipboard",
        "description": "Write plain text to the macOS clipboard.",
        "inputSchema": {
            "type": "object",
            "properties": {"text": {"type": "string"}},
            "required": ["text"],
        },
    },
    {
        "name": "run_applescript",
        "description": "Execute an AppleScript snippet via osascript for fast native macOS app automation.",
        "inputSchema": {
            "type": "object",
            "properties": {"script": {"type": "string"}},
            "required": ["script"],
        },
    },
    {
        "name": "listen_voice",
        "description": (
            "Listen to the user's microphone using macOS native Speech Recognition (zero API cost) "
            "and return the transcribed voice command."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {
                "duration_seconds": {
                    "type": "number",
                    "description": "Max recording duration in seconds (default 8).",
                    "default": 8,
                },
                "silence_timeout": {
                    "type": "number",
                    "description": "Stop automatically after this many seconds of silence following speech (default 1.8).",
                    "default": 1.8,
                },
                "locale": {
                    "type": "string",
                    "description": "Recognition locale, e.g. 'zh-CN' or 'en-US' (default 'zh-CN').",
                    "default": "zh-CN",
                },
            },
        },
    },
]


def call_helper(cmd: str, payload: dict, timeout: int = 25) -> dict:
    if not HELPER_BIN.exists():
        return {"ok": False, "error": f"Helper binary not found at {HELPER_BIN}. Run build-universal.sh first."}
    try:
        proc = subprocess.run(
            [str(HELPER_BIN), cmd],
            input=json.dumps(payload).encode("utf-8"),
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            timeout=timeout,
        )
        out = proc.stdout.decode("utf-8", errors="replace").strip()
        if not out:
            err = proc.stderr.decode("utf-8", errors="replace").strip()
            return {"ok": False, "error": err or f"Helper exited with code {proc.returncode}"}
        return json.loads(out)
    except Exception as exc:
        return {"ok": False, "error": str(exc)}


def handle_tool_call(name: str, arguments: dict) -> dict:
    if name == "take_screenshot":
        fd, tmp_path = tempfile.mkstemp(prefix="mac_desktop_", suffix=".png")
        os.close(fd)
        try:
            args = dict(arguments)
            args["output_path"] = tmp_path
            res = call_helper("screenshot", args)
            if not res.get("ok"):
                return {
                    "content": [{"type": "text", "text": json.dumps(res, ensure_ascii=False)}],
                    "isError": True,
                }
            with open(tmp_path, "rb") as f:
                b64 = base64.b64encode(f.read()).decode("ascii")
            meta = {k: v for k, v in res.items() if k != "path"}
            return {
                "content": [
                    {"type": "image", "data": b64, "mimeType": "image/png"},
                    {"type": "text", "text": json.dumps(meta, ensure_ascii=False)},
                ]
            }
        finally:
            try:
                os.remove(tmp_path)
            except OSError:
                pass

    if name == "run_applescript":
        script = arguments.get("script", "")
        if not script:
            return {
                "content": [{"type": "text", "text": json.dumps({"ok": False, "error": "Missing script"})}],
                "isError": True,
            }
        try:
            proc = subprocess.run(
                ["/usr/bin/osascript", "-e", script],
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                timeout=20,
            )
            ok = proc.returncode == 0
            result = {
                "ok": ok,
                "stdout": proc.stdout.decode("utf-8", errors="replace").strip(),
                "stderr": proc.stderr.decode("utf-8", errors="replace").strip(),
            }
            return {
                "content": [{"type": "text", "text": json.dumps(result, ensure_ascii=False)}],
                "isError": not ok,
            }
        except Exception as exc:
            return {
                "content": [{"type": "text", "text": json.dumps({"ok": False, "error": str(exc)})}],
                "isError": True,
            }

    helper_map = {
        "check_permissions": "check_permissions",
        "open_permission_settings": "open_permission_settings",
        "get_safety_status": "get_safety_status",
        "trigger_emergency_stop": "trigger_emergency_stop",
        "clear_emergency_stop": "clear_emergency_stop",
        "list_windows": "list_windows",
        "open_or_focus_app": "open_or_focus_app",
        "get_ui_elements": "get_ui_elements",
        "mouse_click": "mouse_click",
        "mouse_move": "mouse_move",
        "mouse_drag": "mouse_drag",
        "mouse_scroll": "mouse_scroll",
        "type_text": "type_text",
        "press_hotkey": "press_hotkey",
        "get_clipboard": "get_clipboard",
        "set_clipboard": "set_clipboard",
        "listen_voice": "listen_voice",
    }
    if name not in helper_map:
        return {
            "content": [{"type": "text", "text": json.dumps({"ok": False, "error": f"Unknown tool: {name}"})}],
            "isError": True,
        }

    timeout = 40 if name == "listen_voice" else 25
    res = call_helper(helper_map[name], arguments or {}, timeout=timeout)
    return {
        "content": [{"type": "text", "text": json.dumps(res, ensure_ascii=False)}],
        "isError": not bool(res.get("ok", False)),
    }


def send_response(msg: dict) -> None:
    sys.stdout.write(json.dumps(msg, ensure_ascii=False) + "\n")
    sys.stdout.flush()


def main() -> None:
    start_estop_watcher()
    for raw_line in sys.stdin:
        line = raw_line.strip()
        if not line:
            continue
        try:
            req = json.loads(line)
        except json.JSONDecodeError:
            continue

        req_id = req.get("id")
        method = req.get("method", "")
        params = req.get("params") or {}

        if req_id is None:
            continue

        if method == "initialize":
            client_version = params.get("protocolVersion", "2024-11-05")
            send_response(
                {
                    "jsonrpc": "2.0",
                    "id": req_id,
                    "result": {
                        "protocolVersion": client_version,
                        "capabilities": {"tools": {}},
                        "serverInfo": SERVER_INFO,
                    },
                }
            )
        elif method == "ping":
            send_response({"jsonrpc": "2.0", "id": req_id, "result": {}})
        elif method == "tools/list":
            send_response({"jsonrpc": "2.0", "id": req_id, "result": {"tools": TOOLS}})
        elif method == "tools/call":
            tool_name = params.get("name", "")
            tool_args = params.get("arguments") or {}
            res = handle_tool_call(tool_name, tool_args)
            send_response({"jsonrpc": "2.0", "id": req_id, "result": res})
        else:
            send_response(
                {
                    "jsonrpc": "2.0",
                    "id": req_id,
                    "error": {"code": -32601, "message": f"Method not found: {method}"},
                }
            )


if __name__ == "__main__":
    main()
