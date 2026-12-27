# Mac Desktop MCP (`mac-desktop-mcp`)

开源、零第三方依赖的 **macOS 通用桌面控制 MCP 服务**，支持 **Antigravity、Cursor、Claude Desktop** 等所有 MCP 客户端。

让 AI 在你的 Mac 上安全地看屏幕（支持多显示器）、读取任意软件的辅助功能 UI 树、操作鼠标键盘与 AppleScript，并内置**物理急停开关**和**本地零费用语音控制**。

## 核心特性

- **全 Mac 通用二进制**：`arm64`（Apple Silicon）+ `x86_64`（Intel）双架构 Universal Binary，兼容 `macOS 13.0+`，零 `pip`/`npm` 外部依赖。
- **多显示器完整适配**：统一采用 CoreGraphics 全局左上角逻辑坐标系，支持 `display_index` 指定截取主屏或副屏，支持 100pt 全局坐标网格叠加。
- **物理急停保护（Emergency Stop）**：
  - 后台监听全局 **双击 `Esc`**（0.6 秒内连按两次）立即急停并发出提示音；
  - AI 操作期间一旦检测到你移动物理鼠标抢占控制权（>90pt），自动触发急停并拦截后续操作；
  - 支持 `mac-desktop-mcp estop` / `resume` 命令行一键急停或恢复。
- **一键权限引导**：支持自动检测并一键跳转到 macOS「辅助功能 / 屏幕录制 / 麦克风 / 语音识别」设置页。
- **本地语音控制（零 API 费用）**：基于 macOS 原生 `Speech` 框架（优先离线识别），支持中英文语音指令。

---

## 快速安装（任意 Mac）

### 方式 1：从源码 / GitHub 一键安装

```bash
git clone https://github.com/jack28105/mac-desktop-mcp.git
cd mac-desktop-mcp

# 1. 编译 Apple Silicon + Intel 通用二进制（预编译包可跳过）
npm run build:native

# 2. 一键安装到 Antigravity / Cursor / Claude Desktop（任选其一或 all）
node ./bin/setup.js --client antigravity --open-permissions
# 或者安装到全部客户端：
# node ./bin/setup.js --client all --open-permissions
```

### 方式 2：发布到 npm 后，所有 Mac 用户 `npx` 直接用

发布到 npm 后，任何支持 MCP 的客户端只需配置：

```json
{
  "mcpServers": {
    "mac-desktop-control": {
      "command": "npx",
      "args": ["-y", "mac-desktop-mcp"]
    }
  }
}
```

### 本地语音快捷指令用法

```bash
# 说一句话，自动转文字粘贴到当前 AI 聊天框
node ./bin/mac-desktop-mcp.js voice

# 说完自动按回车发送
node ./bin/mac-desktop-mcp.js voice --enter
```

> 你可以用 macOS 自带的「快捷指令（Shortcuts）」或 Raycast 把上面这行命令绑定成一个全局快捷键，随时按一下就能语音操控电脑！

---

## 首次使用权限说明

打开 Mac **系统设置 → 隐私与安全性**，为你的 AI 客户端（如 Antigravity / Cursor / Claude / 终端）开启：
1. **辅助功能**（必需：读 UI 元素、键鼠控制、双击 `Esc` 急停）
2. **录屏与系统录音**（必需：截取屏幕与窗口）
3. **麦克风 & 语音识别**（使用本地语音控制时开启）

---

## 面向大众分发时的苹果签名与公证（可选）

如果你有 Apple Developer 账号，想让其他 Mac 用户下载后完全无 Gatekeeper 弹窗警告，发布前可执行：

```bash
codesign --force --options runtime --timestamp \
  --sign "Developer ID Application: Your Name (TEAMID)" \
  ./server/mac-desktop-helper
```

再将压缩包提交 `xcrun notarytool submit` 即可完成苹果公证。
