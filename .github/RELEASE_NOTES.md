## GPro Copilot 1.0.1

原生 macOS 显示器控制工具，仅面向 **Redmi G Pro 27U 2026**。

### 本次修复

- 修复双栈回环连接的 UID 校验，解决合法 Agent 连接被拒导致的音效模式、音效增强与均衡器读取失败，并恢复同链路的 JNI 控制。
- 内置 Android Agent 升级至 **1.9（versionCode 11）**，保留严格的回环地址、连接状态、端口与 UID 校验。

### 安装

下载 `GProCopilot-1.0.1-arm64.dmg` 与同名 `.sha256`，校验后打开 DMG，将 **GPro Copilot.app** 拖入 Applications。

### 首次打开

如被 macOS 拦截，可执行：

```bash
xattr -cr "/Applications/GPro Copilot.app"
```

或前往 **系统设置 → 隐私与安全性** 点击「仍要打开」。

> 仅支持 Redmi G Pro 27U 2026，Mac 与显示器需处于同一可信局域网。其他型号、尺寸或固件版本未经测试，不保证兼容或可用。
