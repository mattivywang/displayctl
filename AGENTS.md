# AGENTS.md

适用于本仓库（displayctl）。这是给 AI agent / 协作者的工程约定，优先于一般默认习惯。

## 项目定性

macOS 显示控制 CLI：显示模式（分辨率/HiDPI）、刷新率、ICC 色彩配置文件、连接色彩模式（RGB/YCbCr、bit 深度）。

它是**无常驻进程、无菜单栏图标**的一次性命令行工具，用来替代 BetterDisplay 的日常操作。产物只有**单个可执行文件**，没有 `.app`、没有安装包、没有签名/打包流程——不要引入。

## 构建与测试

```bash
./build.sh                 # clang 编译 ObjC 桥 + swiftc 链接为 ./displayctl
./tests/smoke.sh           # 只读 smoke test（help/list/color-mode 读取），不改显示设置
```

- 工具链：Xcode / CLT（`swiftc`、`clang`），Swift 5 语言模式，链接 `AppKit CoreGraphics ColorSync IOKit QuartzCore`。
- `displayctl` 二进制与 `CADisplayBridge.o` 是构建产物，已在 `.gitignore`，不要提交。
- 没有单元测试框架；验证靠 `tests/smoke.sh` + 手工命令。改动涉及写路径时必须用 `--dry-run` 先验证选项解析和目标模式选择。

## 代码结构

| 文件 | 职责 |
|---|---|
| `main.swift` | 数据模型（`ModeInfo`/`DisplayInfo`）、显示器枚举、显示选择、模式选择、CLI 解析、`list`/`modes`/`set`/`profile` 命令，以及供 UI 复用的 `applyDisplayMode`/`setDisplayProfile` |
| `ColorMode.swift` | `color-mode` 子命令；私有 IOAV **只读**诊断（`@_silgen_name`）；`applyConnectionMode` 及连接模式的 dry-run/写入口 |
| `CADisplay.swift` | QuartzCore `CADisplay` 的 Swift 封装（模式列表、当前模式） |
| `CADisplayBridge.h/.m` | ObjC 桥：用 runtime + KVC 访问私有 `CADisplay`/`CADisplayMode`，提供 `BDCADisplay*` C 函数 |
| `TUI.swift` | `ui` 子命令：raw mode + ANSI 全屏终端界面，复用三条 apply 路径，无常驻 |
| `GUI.swift` | `gui` 子命令：AppKit 原生窗口（`.accessory`，无 Dock/菜单栏），关窗退出 |
| `tests/smoke.sh` | 只读冒烟测试，无外接屏时降级为 list-only |

入口在 `main.swift` 末尾：先 `loadDisplays()`，再按 `switch command` 分发；错误统一 `throw ToolError`，顶层 `catch` 走 `fail()`（写 stderr，前缀 `displayctl: `，exit 1）。

## 关键约束（改动前必读）

1. **不引入常驻形态**。不加 daemon、LaunchAgent 自动安装、菜单栏 `NSStatusItem`、监听端口——这会导致 macOS 26/27 菜单栏重绘触发 WindowServer 退化，是该工具存在的理由。README 里的开机自动应用只是让用户自己写 LaunchAgent 调一次命令。`ui`/`gui` 都是前台进程，退出或关窗即结束，不属于常驻形态；`gui` 必须保持 `.accessory`（无 Dock、无菜单栏）。
2. **写入路径是固定的**：
   - 显示模式：`CGDisplaySetDisplayMode`（公共 API）。
   - 连接色彩模式：`-[CADisplay setCurrentMode:]`，见 `CADisplayBridge.m` 的 `BDCADisplaySetMode`。
   - 私有 IOAV 接口**只允许读**（ColorElements/TimingElements/Properties/link data）。不要启用未验证的私有写接口（如 `IOAVVideoInterfaceStartLinkWithModes`），`--color-id/--timing-id` 必须保持只读并在非 dry-run 时明确报错。
3. **先预览后写入**：所有写命令都要支持 `--dry-run` 且 dry-run 分支必须在任何写调用之前 return。写入后用读回校验（`set` 检查 `ioModeID`；`color-mode set` sleep ~1s 后读 `currentMode` 比对），不一致要报错而不是静默成功。
4. **无常驻假设来自"单次执行"**：命令执行完即退出；不要加事件监听、轮询或状态缓存。
5. **无需 root**，也不要要求 root；不要在代码里提权。
6. `color-mode` 的 IOAV 路径假设**最多一台外接屏**（`IOAVVideoInterfaceCreateWithLocation(0)`，并用 ProductName 比对防止选错屏）。多外接屏场景目前会明确报错，扩展时需要先按屏定位 IOAV 接口。
7. 模式去重键是 `ioDisplayModeID`（`CGDisplayMode.ioDisplayModeID` / `CADisplayMode.internalRepresentation`）；`--connection-mode` 支持十进制和 `0x` 十六进制。
8. 改 `--hz` 时只接受精确匹配（±0.01），否则报错并列出最近的 5 个模式；不给 `--hz` 时尽量保持当前刷新率。这个行为不要放宽成"就近选一个"。
9. 三条写入路径集中在 `applyDisplayMode`、`applyConnectionMode`、`setDisplayProfile` 三个函数里；CLI/TUI/GUI 都只调它们。改写入语义或校验时三处入口自动一致，不要在 UI 层另写一套。

## 已知风险 / 实测常量

- 外接屏（U2879G6 3840x2160@50）的实测连接模式 ID 记录在 README「色彩模式」一节；这些是**该硬件实测值**，换硬件需要重新用 `color-mode modes` 枚举。
- 切换模式/连接模式时外接屏会短暂黑屏；内屏仍可用是恢复手段的前提（README 注意事项）。
- 重启/重插后 macOS 可能回落到 8-bit YCbCr 4:4:4 Limited，这是平台行为，不要试图在代码里"修复"。

## 编码约定

- 输出是面向人和脚本的纯文本表格：用现有的 `pad()` 和固定列宽对齐；错误信息小写开头、可操作（提示下一步命令）。
- 选择器统一走 `selectDisplay`：支持 `id=`、`uuid=`、序号、名称精确/大小写不敏感、子串唯一匹配；省略 `--display` 时仅当恰有一台外接屏才自动选中。
- 保持 Swift 5 语法、无第三方依赖、无 Package.swift；新增文件必须加进 `build.sh` 的 `swiftc` 命令列表。
- 注释只写"为什么"（例如为什么用私有只读接口、为什么 sleep 后校验），不写"做什么"。
- README 是用户文档，命令/行为变化时同步更新；本文件是工程约定，构建方式或约束变化时同步更新。
