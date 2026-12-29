#!/usr/bin/env node
/**
 * One-click installer for Antigravity, Cursor, and Claude Desktop on macOS.
 * Usage:
 *   node bin/setup.js --client antigravity|cursor|claude|all [--open-permissions]
 */

const fs = require("fs");
const os = require("os");
const path = require("path");
const { spawnSync } = require("child_process");

const ROOT_DIR = path.resolve(__dirname, "..");
const HOME = os.homedir();
const HELPER_BIN = path.join(ROOT_DIR, "server", "mac-desktop-helper");
const SERVER_PY = path.join(ROOT_DIR, "server", "mcp_server.py");

function ensureBuilt() {
  if (!fs.existsSync(HELPER_BIN)) {
    console.log("Universal binary not found, compiling native helper...");
    const res = spawnSync("bash", [path.join(ROOT_DIR, "scripts", "build-universal.sh")], {
      stdio: "inherit",
    });
    if (res.status !== 0) {
      console.error("Failed to build native helper.");
      process.exit(1);
    }
  }
}

function copyDirSync(src, dst) {
  fs.mkdirSync(dst, { recursive: true });
  for (const entry of fs.readdirSync(src, { withFileTypes: true })) {
    const s = path.join(src, entry.name);
    const d = path.join(dst, entry.name);
    if (entry.isDirectory()) {
      copyDirSync(s, d);
    } else {
      fs.copyFileSync(s, d);
    }
  }
}

function installAntigravity() {
  const pluginDir = path.join(HOME, ".gemini", "config", "plugins", "mac-desktop");
  const serverDir = path.join(pluginDir, "server");
  fs.mkdirSync(serverDir, { recursive: true });

  copyDirSync(path.join(ROOT_DIR, "plugin"), pluginDir);
  fs.copyFileSync(SERVER_PY, path.join(serverDir, "mcp_server.py"));
  fs.copyFileSync(HELPER_BIN, path.join(serverDir, "mac-desktop-helper"));
  fs.chmodSync(path.join(serverDir, "mcp_server.py"), 0o755);
  fs.chmodSync(path.join(serverDir, "mac-desktop-helper"), 0o755);
  spawnSync("codesign", ["--force", "--sign", "-", path.join(serverDir, "mac-desktop-helper")], {
    stdio: "ignore",
  });

  const mcpCfg = {
    mcpServers: {
      "mac-desktop-control": {
        command: "python3",
        args: [path.join(serverDir, "mcp_server.py")],
      },
    },
  };
  fs.writeFileSync(path.join(pluginDir, "mcp_config.json"), JSON.stringify(mcpCfg, null, 2) + "\n");
  console.log(`✅ Installed Antigravity plugin at: ${pluginDir}`);
}

function mergeJsonMcpConfig(configPath, serverName) {
  fs.mkdirSync(path.dirname(configPath), { recursive: true });
  let existing = {};
  if (fs.existsSync(configPath)) {
    try {
      existing = JSON.parse(fs.readFileSync(configPath, "utf8"));
    } catch {
      console.error(`⚠️ Could not parse existing JSON at ${configPath}, skipping.`);
      return;
    }
  }
  existing.mcpServers = existing.mcpServers || {};
  existing.mcpServers[serverName] = {
    command: "python3",
    args: [SERVER_PY],
  };
  fs.writeFileSync(configPath, JSON.stringify(existing, null, 2) + "\n");
  console.log(`✅ Updated MCP config at: ${configPath}`);
}

function installCursor() {
  mergeJsonMcpConfig(path.join(HOME, ".cursor", "mcp.json"), "mac-desktop-control");
}

function installClaudeDesktop() {
  const claudeCfg = path.join(
    HOME,
    "Library",
    "Application Support",
    "Claude",
    "claude_desktop_config.json"
  );
  mergeJsonMcpConfig(claudeCfg, "mac-desktop-control");
}

function openPermissionPanes() {
  for (const pane of ["accessibility", "screen_recording"]) {
    spawnSync(HELPER_BIN, ["open_permission_settings"], {
      input: JSON.stringify({ pane }),
      encoding: "utf8",
    });
  }
  console.log("🔓 Opened macOS System Settings -> Privacy & Security panes.");
}

const args = process.argv.slice(2);
const clientIdx = args.indexOf("--client");
const client = (clientIdx !== -1 && args[clientIdx + 1] ? args[clientIdx + 1] : "antigravity").toLowerCase();
const openPerms = args.includes("--open-permissions");

ensureBuilt();

if (client === "all") {
  installAntigravity();
  installCursor();
  installClaudeDesktop();
} else if (client === "cursor") {
  installCursor();
} else if (client === "claude") {
  installClaudeDesktop();
} else {
  installAntigravity();
}

if (openPerms) {
  openPermissionPanes();
}

console.log("\nDone! Restart your AI client if needed, then enable Accessibility & Screen Recording permissions.");
