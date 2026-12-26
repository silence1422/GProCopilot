# GPro Copilot for Windows

基于 [silence1422/GProCopilot](https://github.com/silence1422/GProCopilot) 的独立 Windows 移植版。基线为 `00a66ed`，显示器端使用上游签名的 [GProCopilotAgent v2.0](https://github.com/silence1422/GProCopilotAgent/releases/tag/v2.0)。与 Redmi 官方无关。

## 开始使用

1. 在 Windows 10 / 11 x64 上解压整个 `GProCopilot-Windows-x64.zip`。双击 `GProCopilot.exe`，保留旁边的 `Tools` 目录。已包含 .NET 8 运行时和首次配对组件，无需另装 SDK 或以管理员身份启动。此本地构建未做 Windows 代码签名。
2. 确认显示器和电脑接入同一个可信局域网。打开显示器的开发者选项，开启网络调试（无线 ADB，TCP 5555），从显示器的网络设置中查看 IPv4 地址。
3. 在「设备连接」输入地址，点击「开始配对」。也可以点击「查找设备」请求局域网内的媒体设备响应。此功能使用 SSDP，不会自动配对。部分显示器不会广播，候选结果也可能包括电视，请核对地址。
4. 在显示器上确认 ADB 授权。客户端会检查型号线索和 Android 版本，安装或更新 Agent，授予设置写入和通知权限，添加电池优化例外，然后配对并校验身份。**重新配对会替换显示器端的密钥**，之前配对的电脑可能无法继续控制。
5. 连接成功后可关闭网络调试。日常控制使用 TCP 39876。IP 变化时输入新地址并点击「连接」，仍会验证原设备身份。切勿将这些端口转发到公网。

## 兼容性

上游实测机型是 Redmi G Pro 27U 2026（XMI3009，Android 14，固件 1.0.1.33）。Windows 也会识别 G Pro 27U（XMI27B3）和 G Pro 32U 2026（XMI300A）。识别到显示器仅说明视频线已连接。完整控制还需要兼容的 Android 14 及以上系统、无线 ADB 和显示器厂商的底层接口。Windows 版 1.0.1 已在 G Pro 27U（XMI27B3，MiTV_MFFU1）验证首次配对及局域网状态读取，未进行画质等参数的实机写入验证。

若旧版出现 `ERR:storage_error`，请使用 1.0.1 或更高版本配对。该版本修复了部分固件无法读取由 ADB 创建的临时文件的问题。若当前账户已经成功配对，请直接连接，避免重复生成密钥。

「视频线直连」是可选的 DDC/CI 模式，仅在唯一识别到受支持的显示器且对应功能读取成功时开放背光、音量或对比度。若无响应，请检查显示器菜单中的 DDC/CI 开关，尝试直接连接显卡，或使用局域网配对。复制显示、多台 G Pro 和部分转接器会影响直连。Windows HDR 开关只在系统能唯一识别目标屏且支持 HDR 时可用。

## 功能

- 在「概览」调整背光、音量、静音、画面模式和信号源。「显示」提供色温、RGB 增益、色域、控光、伽马、USB-C 等设置。切换输入、USB-C、FreeSync 或 320 Hz 时画面可能短暂中断。
- 「声音」提供音频输出、音效和五段均衡器。「游戏」提供准星、瞄准镜、计时、刷新率和可变刷新控制。「氛围灯」提供照明、纯色、屏幕同色、七彩梦境及关闭模式。部分选项依赖当前输入源和固件。
- 「自动化」支持内置屏亮度跟随、SDR/HDR 独立校准、精密控光联动和定时画质预设。亮度跟随需要 Windows 能通过 WMI 读取内置屏亮度。预设依赖输入信号检测，仅在匹配的 SDR 或 HDR 信号下应用。定时任务可以跨午夜，同一时刻最后添加的有效规则优先。离开时段后尝试还原之前的画质。退出程序后不会执行任务。
- F5 可刷新。关闭窗口默认保留托盘图标，左键恢复窗口，右键快控或退出。「设置」中可更改此行为、外观、开机启动和快捷键。快捷键默认关闭，可自定义，不拦截系统媒体键。没有移植 macOS 的应用自更新和远程卸载流程。

## 数据与故障排查

配对记录存储在 `%LOCALAPPDATA%\GProCopilot\pairing.dat`，由 Windows 当前用户的 DPAPI 保护。偏好和画质预设存储在同目录的 `windows.json`，按设备身份区分。忘记配对只删除本机的配对记录。日常通信使用上游 v3 挑战响应和 JSON Lines，未使用 TLS，请仅在可信局域网内使用。

若无法连接，请检查电脑和显示器是否被访客网络或客户端隔离，确认显示器没有处于深度休眠。首次配对需在显示器端确认授权。若提示型号或 Android 版本不兼容，客户端会在安装前停止。若要卸载 Windows 版，先关闭开机启动，右键托盘图标退出，再移除解压目录。显示器端 Agent 可在显示器应用管理中单独卸载。

## 从源码构建

使用 Windows、.NET 8 SDK、PowerShell 与系统 curl.exe。在仓库根目录运行以下命令。也可用 Visual Studio 打开 `Windows/GProCopilot.sln`。

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Windows\prepare-tools.ps1
dotnet run --project .\Windows\App
dotnet run --project .\Windows\Tests -c Release
dotnet run --project .\Windows\UITests -c Release
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Windows\publish.ps1
```

发布脚本会校验配对组件，执行测试并构建自包含 x64 程序，输出至 `.build/release/`。核心测试使用模拟设备和回环连接，界面测试以模拟数据渲染至 `.build/ui/`。准备脚本使用 `Resources/agent_release.lock` 以及列明的 Platform-Tools 37.0.3 SHA-256。若 Google 的下载已更新，请提供匹配的 `-PlatformToolsZip` 原始压缩包。也可用 `-AgentApk` 指定锁文件对应的本地 APK。

源码遵循 MIT 许可。第三方运行时和设备工具的声明见 `LICENSE`、`THIRD_PARTY_NOTICES.md`、`Licenses` 和 `Tools/NOTICE.txt`。
