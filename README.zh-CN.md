# displayctl

[English](README.md) · **简体中文**

一个**无常驻、无菜单栏图标**的 macOS 显示控制 CLI，用来替代 BetterDisplay 的日常操作：

- 外接显示器的显示模式（分辨率 / HiDPI）
- 刷新率
- ICC 色彩配置文件（ColorSync）
- 直接指定 `ioModeID`（模式列表里的 MODE 列）
- 连接色彩模式：列出/切换 RGB/YCbCr、8/10/12-bit、chroma/range（QuartzCore `CADisplay`）
- 连接链路只读诊断（IOAV ColorElements / TimingElements / 当前链路）

不装 daemon、不监听端口、不创建 `NSStatusItem`，因此不会触发 macOS 26/27 的菜单栏重绘 → WindowServer 退化问题。

## 构建

需要 Xcode / CLT（`swiftc` + `clang`，QuartzCore）：

```bash
./build.sh
# 产物: ./displayctl
```

## 用法

```bash
./displayctl list
# [1] Built-in Retina Display  id=1 ...
#     current: 1800x1169 HiDPI 120.00Hz 8-bit mode=66
# [2] U2879G6  id=3 ...
#     current: 2560x1440 HiDPI 50.00Hz 8-bit mode=125

# 看模式（默认只显示当前逻辑分辨率 + 当前 HiDPI 类型）
./displayctl modes --display U2879G6
./displayctl modes --res 2560x1440

# 预览/应用：2560x1440 逻辑分辨率，HiDPI（5120x2880 像素），50Hz
./displayctl set --display U2879G6 --res 2560x1440 --hz 50 --hidpi on --dry-run
./displayctl set --display U2879G6 --res 2560x1440 --hz 50 --hidpi on

# 直接指定模式 ID（modes 输出的 MODE 列）
./displayctl set --display U2879G6 --mode-id 125

# ICC 色彩配置文件
./displayctl profile list --display U2879G6
./displayctl profile set --display U2879G6 --name '已校准的“U2879G6”'
./displayctl profile set --display U2879G6 --url ~/Library/ColorSync/Profiles/foo.icc
./displayctl profile reset --display U2879G6

# 连接色彩模式（QuartzCore CADisplay）
./displayctl color-mode modes --display U2879G6
./displayctl color-mode modes --display U2879G6 --all
./displayctl color-mode set --display U2879G6 --connection-mode 5800643192036265728 --dry-run
./displayctl color-mode set --display U2879G6 --connection-mode 5800643192036265728
```

- `--display` 省略时，如果只有一台外接屏就自动选它。
- `--res` 是**逻辑分辨率**（UI 点），HiDPI 会把像素翻倍；`--hidpi off` 可强制 LoDPI。
- 不给 `--hz` 时尽量保持当前刷新率；给 `--hz` 时只接受完全匹配的模式。
- 目标模式已经是当前模式时直接返回，不会重复设置。
- 所有设置立即生效；改模式时外接屏可能黑一下再回来，内屏仍可操作。

## 图形界面

原生窗口（AppKit，无 Dock 图标、无菜单栏，关窗即退出，不常驻）：

```bash
displayctl gui
```

- 顶部选择显示器；三个页签分别管理 **模式 / 连接色彩 / ICC**。
- 双击列表行或点「应用」执行；写路径与 CLI 完全相同（含写后读回校验）。
- 「连接色彩」页可勾选「显示全部连接模式」；ICC 页最后一行为「重置为出厂 profile」。

终端全屏界面（纯键盘）：

```bash
displayctl ui
```

`↑↓` 选择、`←→` 切换显示器、`Tab` 切换面板、`Enter` 应用、`a` 切换全部连接模式、`r` 刷新、`q` 退出。要求 stdin 是交互式终端。

## 色彩模式 / Color Mode

### ICC 色彩配置文件

公开 ColorSync API，已支持 `profile list/set/reset`。

### 连接色彩模式（可写）

macOS 把外接屏的 link mode 暴露为 QuartzCore 的 `CADisplayMode`，由 WindowServer/DCP 应用到链路。`displayctl` 用 `CADisplay.availableModes` 枚举、`setCurrentMode:` 切换；模式 ID 就是 `CADisplayMode.internalRepresentation`，与 BetterDisplay CLI 的 `connectionMode` 数字一致。

```bash
# 默认只列与当前分辨率/刷新率匹配的连接模式；--all 列全部
./displayctl color-mode modes --display U2879G6
./displayctl color-mode modes --display U2879G6 --all

# --connection-mode 是 modes 输出的 MODE 列
./displayctl color-mode set --display U2879G6 \
  --connection-mode 5800643192036265728 --dry-run
./displayctl color-mode set --display U2879G6 \
  --connection-mode 5800643192036265728
```

当前外接屏（U2879G6，3840x2160@50）实测：

- 8-bit RGB Full → `5800643192036265728`（color-id 87）
- 8-bit YCbCr 4:4:4 Limited → `7277823869813788416`（color-id 90）
- 8-bit RGB Limited → `6953564696643112704`
- 8-bit YCbCr 4:2:0 Limited → `2449965069272616704`
- 10-bit YCbCr 4:2:0 Limited → `7097679884718968576`（color-id 106）

注意：重启/重插后 macOS 可能回到 8-bit YCbCr 4:4:4 Limited；链接模式变化时外接屏可能黑一下再回来，内屏仍可操作。换之前先用 `--dry-run` 或 `color-mode modes` 确认 ID。

### IOAV 只读诊断

以下子命令仍用私有 IOAV 接口读取 DCP 的 ColorElements / TimingElements / 原始 link data，不会写入：

```bash
./displayctl color-mode current --display U2879G6
./displayctl color-mode list    --display U2879G6
./displayctl color-mode timings --display U2879G6
./displayctl color-mode raw     --display U2879G6
./displayctl color-mode props   --display U2879G6
./displayctl color-mode set --display U2879G6 --color-id 106 --dry-run
```

`--color-id/--timing-id` 仅做只读校验和 dry-run；实际切换用上面的 `--connection-mode`。实现的写入路径是 `-[CADisplay setCurrentMode:]`，没有调用未验证的私有 `IOAVVideoInterfaceStartLinkWithModes`。

## 开机自动应用（可选）

显示模式通常会被 macOS 记住，一般不需要常驻。若要每次登录强制一次，可自己加一个 LaunchAgent，登录时执行：

```bash
/path/to/displayctl/displayctl set \
  --display U2879G6 --res 2560x1440 --hz 50 --hidpi on
```

它执行完就退出，不会留下菜单栏。

## 它不做什么

明确划出来，省得你装完才发现：

- **不做 EDID 注入，不做虚拟显示器。** 不会凭空造出面板不支持的分辨率。`modes` 列出来的就是硬件和 macOS 已经协商出来的，工具只负责选，不负责编。
- **不做 HDR 元数据控制。** macOS 的 HDR 开关在系统设置里，这里没有第二条路径。
- **不常驻、不监控热插拔。** 插拔后由 macOS 自己恢复上次的模式；恢复得不对，手动再执行一次。
- **不保证所有显示器都能切连接色彩模式。** 取决于 DCP 是否把 link mode 暴露成 `CADisplayMode`，有的显示器只有一条，那就是只有一条。
- **不签名、不公证。** 从源码编译不会有 Gatekeeper 提示；如果下载别人编译好的二进制，需要右键打开或自行 `xattr -d com.apple.quarantine`。

## 注意事项

- 不需要 root。写入走 QuartzCore `CADisplay`，读取另外使用少量只读 IOAV 接口。
- ICC 文件需要是已安装/可读的 profile；`profile set --name` 从 ColorSync 注册信息里匹配，`--url` 可直接指定路径。
- macOS 大版本更新后，显示模式可能被重置；重新执行一次即可。
- 换模式前建议先 `--dry-run`，确认选中的 `mode=...` 是想要的那条。
- 改连接模式时外接屏可能短暂黑屏；如果不回来，用内屏执行 `./displayctl color-mode set --connection-mode <之前 ID>`、`./displayctl set --mode-id <之前的模式>`，或重新插拔显示器。
