#!/usr/bin/env node
/**
 * Universal CLI entry point for mac-desktop-mcp.
 *
 * Usage:
 *   npx mac-desktop-mcp                 -> Run MCP stdio server (default)
 *   npx mac-desktop-mcp setup [opts]    -> Auto-install for Antigravity / Cursor / Claude Desktop
 *   npx mac-desktop-mcp voice [--enter] -> Listen via local macOS Speech & type into focused AI chat
 *   npx mac-desktop-mcp estop           -> Trigger emergency stop immediately
 *   npx mac-desktop-mcp resume          -> Clear emergency stop lock
 *   npx mac-desktop-mcp status          -> Check permissions & safety status
 */

const { spawn, spawnSync } = require("child_process");
const path = require("path");
const fs = require("fs");

const ROOT_DIR = path.resolve(__dirname, "..");
const SERVER_PY = path.join(ROOT_DIR, "server", "mcp_server.py");
const HELPER_BIN = path.join(ROOT_DIR, "server", "mac-desktop-helper");

function runHelper(cmd, payload = {}) {
  if (!fs.existsSync(HELPER_BIN)) {
    console.error(`Helper binary missing at ${HELPER_BIN}. Run: npm run build:native`);
    process.exit(1);
  }
  const res = spawnSync(HELPER_BIN, [cmd], {
    input: JSON.stringify(payload),
    encoding: "utf8",
  });
  if (res.stdout) process.stdout.write(res.stdout);
  if (res.stderr) process.stderr.write(res.stderr);
  process.exit(res.status ?? 0);
}

const args = process.argv.slice(2);
const sub = args[0];

if (sub === "setup") {
  const setupScript = path.join(__dirname, "setup.js");
  const child = spawn(process.execPath, [setupScript, ...args.slice(1)], { stdio: "inherit" });
  child.on("exit", (code) => process.exit(code ?? 0));
} else if (sub === "voice") {
  const autoEnter = args.includes("--enter");
  const localeIdx = args.indexOf("--locale");
  const locale = localeIdx !== -1 && args[localeIdx + 1] ? args[localeIdx + 1] : "zh-CN";
  runHelper("listen_voice", {
    duration_seconds: 12,
    silence_timeout: 1.8,
    locale,
    auto_type: true,
    auto_enter: autoEnter,
  });
} else if (sub === "estop") {
  runHelper("trigger_emergency_stop", { reason: "Triggered via CLI estop" });
} else if (sub === "resume") {
  runHelper("clear_emergency_stop", {});
} else if (sub === "status") {
  runHelper("check_permissions", {});
} else if (sub === "--help" || sub === "-h") {
  console.log(`mac-desktop-mcp v1.1.0 - Universal macOS Desktop Control MCP

Commands:
  mac-desktop-mcp                 Start MCP stdio server (default)
  mac-desktop-mcp setup           Install/configure for Antigravity, Cursor, or Claude Desktop
  mac-desktop-mcp voice [--enter] Speak a voice command and type it into the active chat input
  mac-desktop-mcp estop           Trigger emergency stop immediately
  mac-desktop-mcp resume          Clear emergency stop lock
  mac-desktop-mcp status          Check macOS permissions and multi-display info
`);
} else {
  // Default: run stdio MCP server
  const child = spawn("python3", [SERVER_PY], { stdio: "inherit" });
  child.on("exit", (code) => process.exit(code ?? 0));
}
