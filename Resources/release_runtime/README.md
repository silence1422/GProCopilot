# 预签名 Release Agent 目录

本目录用于存放已通过正式证书签名的 `GProCopilotAgent.apk` 及其对应的 `agent_version.txt`，供以下场景使用：

- 外部开发者或贡献者在没有维护者私钥的情况下，直接运行本地 Release 构建或提交 PR；
- 日常 CI 流水线（`ci.yml`）在不暴露签名 Secrets 的前提下完成完整的 Release 构建校验。

> **注意**：本目录仅存放已签名的公开产物，**严禁将 `.p12` / `.keystore` 私钥或口令文件放入此目录**。

## 何时需要更新此目录

只有当修改了 `tools/device_agent/` 下的设备端源码并提升了 `version.properties` 中的版本号（当前为 **versionCode 10 / 1.8**）时，才需要同步更新这里的文件。

在本地配置好 `GPRO_RELEASE_KEYSTORE` 与 `GPRO_RELEASE_KEYSTORE_PASS_FILE` 环境变量后，运行以下命令重新生成并校验：

```bash
./tools/device_agent/build.sh --variant release --output .build/presigned-agent
cp .build/presigned-agent/GProCopilotAgent.apk Resources/release_runtime/GProCopilotAgent.apk
sed -n 's/^VERSION_CODE=//p' tools/device_agent/version.properties > Resources/release_runtime/agent_version.txt
./Scripts/verify_agent.sh release Resources/release_runtime

```

构建脚本会强制校验 APK 的包名（`com.silencelee.agent`）、版本号以及 `Scripts/release-cert-sha256.txt` 中的公钥指纹。如果更换了新的签名证书，请同步更新该指纹文件。
