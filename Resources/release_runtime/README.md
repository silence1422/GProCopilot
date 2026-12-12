# 预签名 Release Agent 目录

本目录用于存放已通过正式证书签名的 `GProCopilotAgent.apk` 及其对应的 `agent_version.txt`，供以下场景使用：

- 外部开发者或贡献者在没有维护者私钥的情况下，直接运行本地 Release 构建或提交 PR；
- 日常 CI 流水线（`ci.yml`）在不暴露签名 Secrets 的前提下完成完整的 Release 构建校验。

> **注意**：本目录仅存放已签名的公开产物，**严禁将 `.p12` / `.keystore` 私钥或口令文件放入此目录**。

## 当前产物：Agent 2.0（versionCode 12）

- APK、`agent_version.txt` 与源码 `version.properties` 已对齐 **versionCode 12 / versionName 2.0**，包含游戏子场景、HDMI/DP 组合 VRR 状态写入、只读 `video.info` 真实 HDR/SDR 信号域查询，以及 `frontsight.refresh` 准星刷新（仅向 `com.xiaomi.mitv.tvplayer` 发送固定定向广播，不触碰 `picture_mode`，切换准星不再黑屏）。
- 正式 APK SHA-256：`80d44c4eb51a4ce203db21d0a651c40adb6f7c768fca2890b2bf47240317a76d`。
- 已交付产物通过 `verify_agent.sh release Resources/release_runtime` 的签名、正式包名、版本与既有公开证书指纹校验；无正式私钥的本地构建与日常 CI 可直接使用本目录产物。

## 何时需要更新此目录

修改设备端源码并提升 `tools/device_agent/version.properties` 的版本后，必须从同一份源码重新生成 APK，并同步对应的版本文件；不得只更新版本文件或绕过校验。

以下命令**仅由维护者在本机离线终端执行**。先在自己的终端配置已有的 `GPRO_RELEASE_KEYSTORE`、`GPRO_RELEASE_KEYSTORE_PASS_FILE`、`GPRO_RELEASE_KEY_ALIAS` 环境变量；口令文件权限须为 600 或 400，口令不能直接写入命令、源码或 Git：

```bash
(
  set -euo pipefail
  : "${GPRO_RELEASE_KEYSTORE:?请先在本机配置正式签名环境}"
  : "${GPRO_RELEASE_KEYSTORE_PASS_FILE:?请先在本机配置口令文件环境变量}"
  : "${GPRO_RELEASE_KEY_ALIAS:?请先在本机配置正式签名别名}"
  ./tools/device_agent/build.sh --variant release --output .build/presigned-agent
  cp .build/presigned-agent/GProCopilotAgent.apk Resources/release_runtime/GProCopilotAgent.apk
  sed -n 's/^VERSION_CODE=//p' tools/device_agent/version.properties > Resources/release_runtime/agent_version.txt
  ./Scripts/verify_agent.sh release Resources/release_runtime
  shasum -a 256 Resources/release_runtime/GProCopilotAgent.apk
)
```

以上离线更新命令不安装 APK、不提交、不推送、不发布。更新产物后，须完成全量 CI 复验，再按维护者授权执行提交与版本发布。

构建脚本会校验既有正式证书的公开指纹；`verify_agent.sh` 校验 APK 的包名（`com.silencelee.agent`）、签名、版本文件/源码版本及 `Scripts/release-cert-sha256.txt` 中的公钥指纹。本轮不更换签名身份或修改指纹文件。
