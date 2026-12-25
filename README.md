# Kiri

轻量的 macOS 原生截图工具。按 **⌃⌘A** 截图，打开 Kiri 可更改快捷键。无 Dock 和菜单栏图标。

## 安装

Apple Silicon、macOS 26 和 Xcode 26。

```sh
./install.sh
```

安装到 `~/Applications/Kiri.app`。当前用户登录时由 LaunchAgent 启动，异常退出后自动重启。首次打开系统设置，把浮窗中的 Kiri 拖入「屏幕与系统音频录制」并打开开关。也可以点列表下方的 ＋ 添加应用。

快捷键冲突时，点按当前组合录入新键，或在原应用中解除绑定后点「重试」。Shottr 的入口在 Settings → Hotkeys → Area。

## 使用

| 操作 | 方式 |
| --- | --- |
| 框选、跨屏框选 | 拖动鼠标 |
| 窗口 | 单击或按空格 |
| 当前屏幕、全部屏幕 | ⌘A、⇧⌘A |
| 移动选区、裁切 | V 拖动，或拖动四角和边缘的控制点 |
| 矩形、箭头、手绘、文字 | R、A、P、T |
| 撤销、重做、清空标注 | ⌘Z、⇧⌘Z、Delete |
| 复制、保存 PNG | 回车或 ⌘C、⌘S |
| 取消、设置、退出应用 | Esc、⌘,、⌘Q |

文字按回车确认。工具条可选颜色、粗细和字号。跨屏导出采用所选屏幕中最高的缩放倍率。窗口独立抓取失败时退回到已冻结的可见区域。

Kiri 只在触发截图时调用 ScreenCaptureKit。无录屏流、网络请求或截图历史。普通应用窗口按系统返回的画面截图，受保护视频可能留黑。

## 开发

```sh
./build.sh  # .build/Kiri.app
./test.sh   # 使用合成图像检查裁切、缩放、坐标、标注和历史记录
```

默认使用本机临时签名。重新构建后 macOS 可能要求重新授权。可通过环境变量 `KIRI_SIGN_IDENTITY` 指定本机签名身份。

## 停用

```sh
launchctl bootout "gui/$(id -u)/io.github.magicismight.Kiri"
```

移除 `~/Library/LaunchAgents/io.github.magicismight.Kiri.plist` 和 `~/Applications/Kiri.app` 即可卸载。
