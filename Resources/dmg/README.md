# DMG 视觉资源

- `background.tiff`：Finder 窗口背景，包含 640×400（72 DPI）与 1280×800（144 DPI）两个表示。
- `dmgbuild-settings.py`：`dmgbuild` 的窗口尺寸、图标坐标、背景与图标大小配置。
- `generate-background.swift`：背景生成脚本。

重新生成：

```bash
swift Resources/dmg/generate-background.swift 1 /tmp/background.png
swift Resources/dmg/generate-background.swift 2 /tmp/background@2x.png
tiffutil -cathidpicheck /tmp/background.png /tmp/background@2x.png -out Resources/dmg/background.tiff
```
