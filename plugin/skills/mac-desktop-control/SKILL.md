---
name: mac-desktop-control
description: Control and inspect the local macOS desktop (multi-display screen capture, Accessibility UI tree, windows, mouse, keyboard, clipboard, AppleScript, emergency stop, permission onboarding, and native local voice input) via the mac-desktop-control MCP server. Use whenever the user asks to view their Mac screen, collect information from native desktop apps, click/type inside desktop applications, or give local voice commands.
---

# Mac Desktop Control Skill

Use the `mac-desktop-control` MCP server tools to inspect and operate native macOS applications safely and accurately.

## Recommended Workflow

1. **Permissions & onboarding**
   - Call `check_permissions` to verify `accessibility`, `screen_recording`, `microphone`, and `speech_recognition`, as well as multi-display geometry.
   - If a required permission is missing, call `open_permission_settings(pane=...)` so the user's Mac jumps straight to the exact System Settings page.

2. **Multi-display & structured inspection**
   - Call `list_windows` to inspect open desktop apps and display layout (`displays`).
   - Call `open_or_focus_app` to bring the target app to the foreground.
   - Prefer `get_ui_elements` (optionally with `filter`) to obtain exact global logical `(center_x, center_y)` coordinates.
   - For visual inspection or custom canvases, call `take_screenshot` (specify `display_index` for external monitors, and `grid: true` for a 100pt global coordinate grid).

3. **Safe execution & Emergency Stop**
   - Always use global logical coordinates reported by `get_ui_elements` or `take_screenshot`.
   - The server enforces a **physical emergency stop**: double-pressing `Escape` or moving the physical mouse >90pt during an action sequence immediately locks all mouse/keyboard actions.
   - If a tool reports `emergency_stop: true`, **stop immediately**, inform the user, and only call `clear_emergency_stop` after the user explicitly asks you to resume.
   - Always confirm with the user before irreversible actions (sending messages, deleting files, payments, system security changes).

4. **Native local voice input**
   - When the user asks to speak a command, call `listen_voice(locale="zh-CN")` (or `"en-US"`) to capture local speech via macOS Speech Recognition with zero external API cost.
