# Release Readiness Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 可冷构建、可审查的开源发布基线，正式 APK 由维护者离线交付。

**Architecture:** SwiftUI App + 已鉴权 Android Agent。Debug 从源码构建 APK，Release 从版本化目录读取预签名 APK；Apple 签名是独立可选路径。

**Tech Stack:** SwiftUI/XCTest, Java 11 bytecode/JDK 17+, XcodeGen, bash, GitHub Actions macos-26.

**Spec:** `docs/superpowers/specs/2026-12-04-release-readiness-design.md`

## Global Constraints

- 起点 2516e83，当前 feature 分支原位执行；用户已批准设计并要求继续执行。
- 不读取、复制、移动或搜索任何私钥文件，不修改现有 Android 正式签名流程或指纹。
- 不 push，不打标签，不创建孤儿历史；仅在最终验证后 --no-ff 合并 main 并删除已合并分支。
- 无正式 APK 时停止交接，不绕过 Release 校验；完成不依赖该文件的工作。
- 900/1100/1450 三档布局、真实文本分配和负向验证；不添加仅供测试的生产 API。
- 三个约定提交：audit / ci / docs。最终交付 APK 可单独提交以保留来源与哈希。

## Review Focus

- 干净克隆没有 runtime 目录：资源必须在工程生成前准备，Debug 与 Release 不串包。
- 不完整 Apple Secrets：失败且不将密钥暴露到日志；Ad-hoc 不依赖 Apple 账号。
- 内嵌 adb 是独立 Mach-O：Developer ID 必须签名所有可执行嵌套产物并启用 hardened runtime。
- 文本在实际父容器中压缩：布局断言应失败，不能只比较 fittingSize。
- 兼容旧 Profile：UI 死代码清理不能移除历史字段解码或破坏应用旧方案。

### Task 1: 安全审计、UI 清理与真实布局回归

**Files:** `.gitignore`; Swift/Java tests with address fixtures; `AppState+Bindings.swift`; `AppState.swift`; `ControlOptionCatalog.swift`; `AudioLayoutTests.swift`; test-only layout helpers; audit report under docs.

**Interfaces:** Consumes existing MonitorSnapshot/Profile. Produces clean UI API, reusable test-only geometry checks and audit record.

- [ ] 扫描全部跟踪文件；阅读全文与审查所有生产 Swift/Java（分批记录），签名脚本只静态读代码不访问私钥。
- [ ] 先补实际布局测试：选择器最长与各可选文案、EQ 五条的标题/值、三个窗口宽度、显示页条件项；用真实窄布局做负向验证。
- [ ] 运行定向测试，确认能捕获截断/溢出；最小修复必要布局，再全量 Swift 测试。
- [ ] 删除无调用 UI API/选项，保留底层和 Profile；替换示例/测试地址、清理临时日志与日记注释，添加共享 文档/ 忽略。
- [ ] 执行 Java 全量测试、全量 Swift 测试，记录编译和运行日志诊断。
- [ ] 暂存 Task 1，待最终审查后提交 `chore(audit): clean up dead UI references, comments and strengthen layout tests`。

### Task 2: 冷构建、CI 和双模式 Release

**Files:** `project.yml`; `Scripts/build_agent.sh`; new runtime/release preparation and test scripts; `.github/workflows/ci.yml`; `.github/workflows/release.yml`; `Resources/release_runtime/` instructions.

**Interfaces:** Consumes `Resources/release_runtime/GProCopilotAgent.apk`, `agent_version.txt` and unchanged public certificate fingerprint. Produces configuration-specific embedded runtime; DMG + SHA256.

- [ ] 先写并运行脚本行为测试：缺 APK、空版本、不匹配包名/版本/证书、Debug/Release 隔离；用受控命令边界，不断言源码文本。
- [ ] 将 Release APK 输入指向版本化目录，输出配置隔离 staging 目录；工程生成/复制资源顺序明确。Debug 继续源码构建。
- [ ] 添加 CI：checkout v4，JDK 17、Android SDK 34/build-tools 34/d8，xcodegen，准备并校验运行时，Java、Debug/Release、Swift tests。
- [ ] 添加 Release：相同验证，安全校验版本，完整 Secrets 才 Developer ID/notary，否则 Ad-hoc；部分 Secrets 报错。临时 keychain 恢复/清理，嵌套 adb 签名，公证装订后生成含 Applications symlink 的 UDZO DMG 与 SHA256；tag 才自动发布，手动执行使用明确版本。
- [ ] 运行脚本正反向测试、bash 语法与 workflow 静态检查；无 Apple 凭据不执行真实签名/公证。
- [ ] 暂存 Task 2，待审查后提交 `ci: add GitHub Actions CI and Ad-hoc Release DMG workflows`。

### Task 3: 根目录文档与交付

**Files:** `README.md`, `LICENSE`, third-party notices, local ignored `文档/代码说明.md`, `文档/交接文档.md`.

**Interfaces:** Consumes Task 2 exact paths/commands. Produces offline APK handoff instructions and public build/install documentation.

- [ ] 写中文 README：硬件固件范围、功能、双端机制、可信 LAN 安全边界、ADB 授权、实际 App 名的 xattr/GUI 放行、本地 Debug/Release、版本化 APK/校验、Apple Secrets、开源致谢。
- [ ] MIT 使用维护者公开 Git 标识，不包含私人邮箱/姓名；明确第三方 adb/SDK 不由 MIT 重授权。
- [ ] 同步本地私有文档（只添加当前事实，不重写旧历史）。
- [ ] 全量独立代码/安全审查一次；验证 Critical/Important 并以回归测试修复；记录未决项。
- [ ] 完成能进行的 Debug/Java/Swift 与干净源码导出验证；停止并提供维护者 APK 生成命令与目标路径，不读取私钥。
- [ ] 审查后提交 `docs: add root README.md and MIT LICENSE for open-source release`。

### Task 4: APK 到位后的最终验证与本地合并（交接后继续）

**Files:** tracked pre-signed APK/version, audit report, local docs.

**Interfaces:** Consumes maintainer-provided signed APK; produces verified main without any remote changes.

- [ ] 校验真实 APK 包名/版本/签名/指纹，记录 SHA256；不访问签名材料。
- [ ] 干净 git archive 导出，不复用本机 runtime/DerivedData；xcodegen generate、clean Debug、clean Ad-hoc Release、Swift tests、Java tests，0 编译错误/警告，报告运行时诊断。
- [ ] 提交 APK 与验证记录；确认 main 仍是批准的合并基点。
- [ ] `git switch main && git merge --no-ff feat/audio-and-osd-expansion`，在 main 重做完整验证；通过后 `git branch -d feat/audio-and-osd-expansion`。
- [ ] `git status --short` 为空，汇报最终审计与统计、孤儿发布命令模板（不执行，远端 URL 未配置则留占位）。
