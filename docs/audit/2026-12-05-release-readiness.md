# 发布基线审查报告

日期：2026-12-05。起点：`2516e83bf5f80ab5ce6c26a2fe990fbe5a68ed6d`。本文保留发布收尾的历史审查记录；本轮 Agent v1.9 / App v1.0.1 的当前验证状态见下节。

## Agent v1.9 双栈修复补充（v1.0.1 本地发布验证）

- 本轮以本地最新 `6497d23` 为基线，不回退 DMG 布局；维护者已授权将修复以单个后续提交 fast-forward 合并 main 并推送 `v1.0.1` 注释标签，不改写已发布的 v1.0.0 历史。
- 真机诊断发现：Java 的 IPv4 回环 socket 在 Linux 内核可能记于 `tcp6` 的 IPv4-mapped IPv6 行，旧版按 Java 地址族二选一查表会返回 `uid=-1`，使合法 Agent 的声音/JNI 请求被拒。
- 修复：`MtkDaemon` 先拒绝非回环连接，`ProcNetTcp` 联合两表，保持当前 socket 的地址、反向端口对、`ESTABLISHED` 与预期 UID 的精确校验。不同 UID 歧义、非法 UID 或查表异常均拒绝；同 UID 的重复记录不构成身份歧义。预期 UID 保留原有 long 类型，不做截断转换。
- TDD：核心映射用例在修复前为 `15 passed, 1 failed`；修复后 ProcNetTcp 57 项通过，设备端 Java 合计 481 项断言通过。Debug APK 构建/校验为 `com.silencelee.agent.debug`、11 / 1.9；脚本夹具 26 项通过；工程生成与 Swift 293 项全量测试通过。日志有 Java/Android 工具弃用/native-access 提示和 macOS linkd 系统诊断，不宣称所有输出零警告。
- 源码、正式兜底 APK 及版本文件均已对齐 **versionCode 11 / versionName 1.9**。维护者离线交付的正式 APK SHA-256 为 `887ebc73a6cff19f863f5ef4a73157c7bebdf871768eaea346545e1452040636`，通过正式包名、版本、签名及既有公开证书指纹校验。
- 完整 `./Scripts/ci_build.sh` 复验通过：Clean Debug / Release 双配置构建成功、Swift 293 项、Java 481 项断言、脚本 26 项全部通过；本机明确禁用正式签名环境，使用预签名兜底 APK。独立合并前审查未发现需要处理的 UID 修复问题。
- 未访问正式签名材料，未安装新版 Agent、未改显示器设置；构建与单元测试不能代替升级后的真机声音/JNI 回读验收。
- App 默认版本、README 打包示例及 Release 说明已同步为 1.0.1，发布流程沿用受保护的 release Environment 与现有签名配置。

> 下文为此前发布收尾的历史记录，其中 10 / 1.8 是当时的版本与产物证据；本轮当前版本与停止边界以上节为准，不把旧 APK 交付事实改写成新版已交付。

## 范围与边界

- 扫描全部 199 个起始跟踪文件，并检查本轮新增文件；源码独立审查覆盖情况另列于下方。
- 不访问、复制、移动或搜索签名私钥，不修改 Android 正式签名身份与公开指纹。
- 不访问设备、不安装 APK、不执行硬件写入；此前暂停的画质扩展仍暂停。
- 不 push、不创建标签、不重建孤儿历史；正式产物缺失时不合并 main。

## 敏感信息与资产隔离

- 首轮模式扫描未检出跟踪文件中的本机用户绝对路径、个人邮箱、私钥头或常见访问令牌格式；没有跟踪私钥文件。这不是“绝无秘密”的数学保证。
- 示例与测试夹具中的私人 IPv4 地址改为 RFC 5737 文档地址；网络分类测试保留 loopback、link-local 与 RFC 2544 地址的必要语义。
- `文档/` 现在同时由共享 `.gitignore` 与本地 exclude 隔离。签名文件、凭据、构建缓存、生成工程和本地运行时均忽略；正式分发目录只放行 APK、版本与说明文件。
- Git 历史仍保留原有作者元数据；本次没有重写历史。最终孤儿发布须由维护者选择公开提交身份并另行批准。

## 代码与布局

- 删除黑色矫正 / HDMI RGB 范围的无调用 AppState setter、Binding、UI 键路由和选项目录；保留 MonitorSnapshot / HardwareSpec / Codec / Pipeline 与历史 Profile 能力。
- 未发现生产 Swift/Java 中需要删除的临时 stdout 调试打印。Java 测试结果和失败输出、正常运行日志、硬件/协议约束注释保留。
- 新增测试辅助代码仅位于测试目录。使用真实 NSHostingView 渲染像素与 Vision 文本矩形检查三个宽度，检查关键长选择器标签、五条 EQ 标题与实际数值在同一行且位于内容边界内。
- 负向检查将真实选择器与 EQ 控件压缩并裁剪；同一检测器必须拒绝完整文本断言。未通过放宽生产布局或添加测试专用生产 API 获得通过。
- 像素 OCR 布局检查已移除；当前布局验证保留 UI 托管、窗口宽度与管线测试。

## 构建与分发设计

- Debug APK 从源码构建，输出 `.build/agent-runtime/debug/`；Release 只读版本化 `Resources/release_runtime/`，校验签名、正式包名、源码/版本文件一致性、正式证书指纹与证书名。
- Xcode 直接 post-build 嵌入已校验运行时，不依赖工程生成时目录存在，也不把整个源目录复制进 App。Release 不使用开发路径回退查找 APK。
- adb 从已安装的 platform-tools 复制，并携带原始 NOTICE；不再在构建脚本中直接下载 latest ZIP。
- CI / Release 均使用 Xcode 27 arm64 runner（`xcode-27`）、JDK17 和 Android34 工具。Apple Secrets 全空为 Ad-hoc、全有才正式签名；部分配置失败。公证必须返回 Accepted，嵌套 adb、App 与最终 DMG 各自正确签名/校验，最终装订后重算 SHA256。
- workflow_dispatch 要求明确版本且同名标签已指向该提交，防止把手动分支构建误发布到其他版本。

## 审查发现与修复

独立审查在报告完成前指出两项源码确认问题，已按 TDD 修复并保留 RED 证据：

1. **daemon 对端 UID 归属过宽（安全）**：原 `ProcNetTcp.findUid` 只比较反向端口对，忽略地址、地址族与 socket 状态，也不处理歧义。现要求 `ESTABLISHED`、客户端 local/remote 地址精确匹配、端口对精确匹配；同一匹配出现不同 UID 时返回 -1。`MtkDaemon.peerUid` 按 socket 地址族选择 `/proc/net/tcp` 或 `tcp6`，传入内核格式地址。新增 6 项测试（状态、非回环地址、不同 UID 歧义、同 UID 重复、IPv4/IPv6 地址转换）；修复前 3 项严格性断言失败，修复后 15/15。
2. **合并写入丢失取消静音意图**：静音状态下拖动音量时，首次写入把快照乐观置为未静音；防抖合并后的最终提交重新读取快照而得到 `unmute=false`。现从合并基线读取初始静音状态。新增静音起点→最终 `unmute=true`、非静音起点→`unmute=false` 两项回归；修复前前者失败。
3. **背光失败被吞掉**：`commitBacklight` 记录/回滚后不抛错，亮度跟随协调器误判成功、不重试。现无防抖路径向调用方抛出，防抖路径仍内部记录/回滚；新增失败传播与回滚测试，修复前测试在 `XCTFail` 处失败。
4. **RGB 增益合并丢失自定义色温切换**：与音量同类，第二次防抖调用看到乐观的 `colorTemp=3`，最终提交跳过 `g_video__clr_temp`。现从合并基线判断；新增从非自定义色温连续调用后仍发送切换的测试，修复前失败。
5. **移除生产布局探针**：删除 `DisplayCardFramesKey`/`reportDisplayCardFrame` 生产 API；3+3 卡片几何曾由真实渲染 OCR 标题位置验证，相关 OCR 测试已按精简测试套件要求移除，保留 UI 托管与管线测试。
6. **发行物缺少项目许可证**：DMG 原先只含 App 与 Applications 链接，App 内也只有 adb NOTICE。现在 `embed_runtime.sh` 将 `LICENSE`、`THIRD_PARTY_NOTICES.md` 复制到 App `Contents/Resources/`，`package_dmg.sh` 同时复制到 DMG 根目录；缺失时打包明确失败。新增脚本行为断言（先 RED 后 GREEN）。
7. **Release 仍启用测试性**：`ENABLE_TESTABILITY` 从项目 base 移到仅 Debug 配置；`xcodebuild -showBuildSettings` 验证 Debug=YES、Release=NO。

由于 daemon 行为变化，Agent 版本升至 **versionCode 10 / versionName 1.8**，否则已安装的 9 不会被版本比较识别为可升级。正式 APK 仍由维护者从当前源码离线签名构建。

另删除引用已不存在的 `secure` 包、且带阶段流水账注释的 `Scripts/run_java_tests.sh`。

## 已执行验证（APK 交接前）

| 检查 | 结果 |
| --- | --- |
| Clean Debug build（独立 DerivedData） | 成功，0 编译错误、0 编译警告 |
| Swift 全量 | 293 项，0 失败 |
| Java 全量 | 439 项断言，0 失败 |
| Runtime 脚本行为测试 | 12 项通过：身份/签名/版本/目录隔离/无网络 adb 准备等 |
| Release 脚本行为测试 | 6 项通过：全空/部分/完整凭据、危险版本拒绝、DMG 内容/SHA256、公证状态拒绝 |
| Bash 语法 / YAML 解析 / git diff --check | 通过；未运行远端 GitHub Actions |
| 许可见证文件 | `LICENSE`、`THIRD_PARTY_NOTICES.md` 进入 App `Contents/Resources/` 与 DMG 根目录；脚本行为断言覆盖缺失失败 |
| 配置隔离 | `xcodebuild -showBuildSettings`：Debug `ENABLE_TESTABILITY=YES`，Release `NO` |
| 实际 DMG smoke test | 使用 Debug App 验证 hdiutil UDZO 创建与 SHA256，通过；不是正式 Release 产物 |
| Clean Release build | **失败（预期阻断）**：缺少 `Resources/release_runtime/GProCopilotAgent.apk`，exit 65；未绕过校验 |
| 干净源码导出（仅跟踪/待提交源码） | 无 `Resources/runtime`、无 DerivedData、无签名材料；`xcodegen generate`、Java 439、脚本 18、Clean Debug、Swift 293 全部通过；Release 同样在缺失正式 APK 处阻断 |

测试运行时出现本机 macOS 的 linkd / AppIntents 连接诊断。Darwin 27 的 hdiutil 发出 create 参数弃用警告；按任务书保留 hdiutil UDZO 路径，不将该诊断隐藏或算作编译通过证据。CI 的 macos-26 与 Apple 实签/公证尚未真实运行。最后一次完整冷导出在许可文件/Testability 的最后调整之前完成；这两项随后在工作树单独验证（脚本 18/18、Debug YES / Release NO），正式 APK 到位后的冷 Release 会再次覆盖全部内容。

## 独立审查

一个全新上下文的 Opus 审查代理完成全仓静态审查：107 个生产 Swift 文件、31 个 Java Agent/daemon 源文件、28 个 Swift 测试、16 个 Java 测试，以及 `project.yml`、`.gitignore`、Info.plist、AndroidManifest、版本文件、两个 workflow、README/LICENSE/NOTICE、发布说明、发布运行时说明、规格/计划/审计文档。未读取二进制 adb、完整 NOTICE、缺失的正式 APK、任何签名/凭据材料、本地 `文档/`、`.git/config` 或缓存；未执行构建、测试、签名、安装、设备或网络命令，因此审查结果独立于本报告的测试执行。

它复核了上述已修问题（音量基线、背光抛错、RGB 增益基线、daemon UID 严格匹配、移除生产布局探针），并给出以下未决项。没有 Critical/Important 级未修问题；本报告不把 Medium/Low 项写成已解决，也不宣称 Release 就绪——正式 APK 与真实 Release/设备验证仍缺失。

## 未决与已知限制（本阶段不修）

- **多步事务未会话钉扎（Medium）**：`performExclusiveTransaction` 把共享 `session` 传给整个方案/还原流程；若在 `fetchState()` 或多步写入期间重连到另一台显示器，后续命令会落到新设备，且 `ProfileCoordinator` 仍按旧身份持久化。修复需要带 session epoch + device token 的事务能力，并在每次挂起/写入前复核；现有测试不覆盖中途换机。建议作为后续专项，不应在无真机验证时仓促改控制管线。
- **凭据删除顺序（Low）**：`ConnectionCoordinator` 连接失败 catch 先删除凭据、后检查 `workflowGeneration`；并发新配对可能被旧流程删除。修复应在删除前检查代际，或仅删除本次流程创建的凭据。
- **握手超时未计入限流（Low/Medium）**：`AgentSession` 只有 proof 错误调用 `recordAuthFailure`；4 个未认证连接可占用 5 秒握手窗口，形成可信局域网内的短期 DoS，不影响认证正确性。建议按来源统计超时、提前关闭空闲未认证连接并限制 pending 握手数。
- **Apple 发布凭据 argv / 清理（Low）**：`security import -P`、`notarytool --password` 需要把口令放进进程参数；本地发布时同机进程可见。CI runner 为隔离环境且受 `release` environment 保护。`restore_keychains` 在原始搜索列表为空或恢复失败时可能跳过删除临时 keychain；建议改为无条件非致命清理。
- **以下 Low 项已记录、未改**：`MtkDaemonClient.tryConnect` 失败 Socket 未关闭；IPv6 主机以 32 hex 传给 `NWEndpoint.Host` 会被当主机名（当前发现仅 IPv4）；`PairingReceiver` 新 Token 与 `AgentService` 缓存 Token 的窗口（正常流程会重启 Agent）；`AgentService.agentPort` 越界强转 `UInt16`；`restartAgentAfterPairing` 把空 `/proc/net/tcp*` 输出当成功；`MtkDaemon.runSerial` 超时不取消 native 任务；`DisplayLuminanceReader.select` 无匹配时可能选中错误显示器；发布脚本行为测试未穷举全部 2–5 项 Secret 组合。
- **布局检查边界**：像素 OCR 布局检查已移除；当前保留托管视图与窗口宽度检查，不能替代所有系统字体、辅助功能与人工交互验收。
- **未执行**：GitHub Actions 的 `macos-26` 实跑、Apple Developer ID 实签/公证、正式 APK 冷 Release 构建、main 合并与发布标签。

## 发布阻断与后续

1. 维护者离线提供预签名正式 APK；目标与命令见 `Resources/release_runtime/README.md`。
2. 校验真实 APK 与源码对应版本、公开证书指纹并记录 SHA256。
3. 在干净源码导出环境执行完整 Debug / Release / Swift / Java 验证，不依赖当前本机缓存。
4. 独立审查重要问题解决后，本地 --no-ff 合并 main，在合并结果复验，再删除已合并特性分支。
5. 输出完整最终报告与推送命令，等待明确授权；不自动推送、发布标签或改写远端历史。

## 发布模式调整（同日收尾）

- 正式 Agent APK 改为「Release 现场签名 + 仓库预签名兜底」：`AGENT_KEYSTORE_P12_BASE64`、`AGENT_KEYSTORE_PASSWORD`、`AGENT_KEY_ALIAS` 三项 Secrets 只配置在受审批保护的 `release` Environment；发版 workflow 从当前源码构建、校验版本与 `Scripts/release-cert-sha256.txt` 指纹后打包。日常 CI（`push` 与所有 `pull_request`）不接收任何 Agent 签名 Secrets，统一校验仓库内的 `Resources/release_runtime/` 预签名 APK。
- 维护者已离线生成并校验 versionCode 10 / 1.8 的兜底 APK，纳入 `Resources/release_runtime/`；脚本行为测试由 18 项增至 26 项（runtime 20 + release 6）。
- 新增 `Scripts/prepare_agent_release.sh`：三项全有/全空的二选一判定，部分配置失败；临时 p12/口令写入 700 目录的 600 文件，口令不进 argv，退出与 Release workflow `always()` 双重清理。
- 上述改动不改变画面模式编号；真实 GitHub Secrets、GitHub Actions、Apple 实签/公证仍未执行，报告不把这些写成已验证事实。像素 OCR 布局测试已移除，CI 与本地均运行剩余 293 项 Swift 测试。
