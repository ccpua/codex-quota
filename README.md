# Codex Quota

中文 · [English](README.en.md)

在 macOS 菜单栏和桌面小窗查看 Codex 剩余额度。

![Codex Quota 界面](docs/images/codex-quota-preview.png)

## 环境要求

- Apple Silicon（M 系列）Mac，macOS 26 或更新版本。
- 已安装并登录 Codex，放在系统“应用程序”文件夹中。

## 下载与启动（无需编译）

直接下载最新版：[Codex-Quota-latest-arm64.dmg](https://github.com/ccpua/codex-quota/releases/download/latest/Codex-Quota-latest-arm64.dmg)：

1. 双击 DMG。
2. 将 **Codex Quota.app** 拖到“应用程序”文件夹。
3. 双击 **Codex Quota** 启动，无需安装 Python 或开发工具。

没有 DMG 时，也可以在仓库页面点击 **Code → Download ZIP**，解压后将其中的 app 拖到“应用程序”文件夹。

当前版本尚未经过苹果公证。如果首次打开被提示无法验证开发者，请确认来自本仓库，再到 **系统设置 → 隐私与安全性 → 仍要打开**。[苹果操作说明](https://support.apple.com/zh-cn/102445)

鼠标悬停胶囊查看详情，拖动可调整位置；右键菜单可检查更新，或设置语言、外观和刷新间隔，也可退出程序。


## 辅助工具

辅助工具提供屏幕测量和颜色拾取器，图标悬停可查看用途。

点击“辅助工具”中的屏幕测量图标，直接在屏幕上拖动开始测量。工具采用石墨色面板、珊瑚色十字锚点和贴近测量线的读数。

- **测距（L）**：两点之间的距离与角度；拖动 A / B 锚点微调，拖动测量线或读数整体移动。Shift 拖动时吸附到 45°。
- **宽高（R）**：拖出矩形查看宽 × 高；拖动矩形内部可整体移动选框，拖动四角调整尺寸，Shift 新建时约束为正方形。
- **重测（N）**：重新拖出范围；Esc 取消重测并恢复上次读数，再按 Esc 关闭工具。
- **复制（C）**：复制当前读数。Tab 切换锚点，方向键按当前单位移动 1 像素（Shift：10）；拖动工具面板标题可改变面板位置。

面板上的 `px` / `pt` 可切换实际显示像素与逻辑屏幕点。跨屏测距按各屏缩放倍率分段换算；宽高分别沿起点的水平和垂直方向换算。工具无需屏幕录制权限。

**颜色拾取器**：点击紫色吸管图标启动 macOS 原生屏幕取色放大镜，点击需要的颜色。结果面板显示色块、HEX 和 RGB，点击对应数值可复制；“重新取色”可继续选择，Esc 取消取色后会恢复上一次结果。颜色统一转换为 8 位 sRGB。

**随机密码**：在“辅助工具”点击钥匙。支持 8–128 位、每次 1–20 个，可选字符类型、自定义符号或排除字符。结果完整显示，可逐个或批量复制；不保存历史。

### 万年历

点击“辅助工具”中的日历图标，打开 344×448pt 的紧凑万年历。支持 1900–2100 年的公历、农历、干支年、生肖与常见节日；点击顶部年月打开选择面板，可输入年份快速跳转。统一的圆角按钮支持翻月、返回今天与关闭，选中日期后在底部查看详情。方向键逐日/逐周移动，Page Up / Page Down 翻月，Home 返回今天。日期按应用所选时区显示。

已按国务院办公厅年度通知内置 **2024–2027 年中国大陆全国放假与调休安排**：日期右上角用“休 / 班”区分放假和补班，选中后显示假期区间与天数。其他年份仍可查询公历、农历与节日，不会按农历节日推断放假安排。数据及每年官方来源见 `ChinaHolidaySchedule.swift`。

二十四节气覆盖 1900–2100 年，采用东八区公布的公历日期并离线内置：1901–2100 年来自[香港天文台公历与农历对照表](https://www.hko.gov.hk/tc/gts/time/conversion1_text.htm)，1900 年补自台北市立天文科学教育馆历表（完整来源见 `SolarTermsData.swift`）。日期格子优先显示当天节气，下方详情另以节气标签标明，不会被放假安排覆盖；普通日期还可查看下个节气。节气名称、农历、节日与调休信息均保留在日期悬停提示中。维护脚本为 `python3 scripts/update-solar-terms.py`，应用运行时不联网取数。

开发验证：`"Codex Quota.app/Contents/MacOS/CodexQuota" --calendar-test`，预览写入 `/private/tmp/codex-calendar-previews`。

## 网络异常时重启 AmneziaVPN

后台检测到网络异常时，应用会退出并重新启动正在运行的 AmneziaVPN，由 AmneziaVPN 自行恢复 VPN 连接。网络正常、其他系统 VPN 已连接或无法读取其状态时不会触发。两次尝试至少间隔 180 秒。应用未运行或无法正常退出时会跳过重启；执行结果记录在 `~/Library/Logs/CodexQuota/vpn-recovery.log`。

## 代码变更统计

悬浮卡片展示关联项目的**新增、修改、删除**源代码行数，每 10 秒在后台刷新。

- 自动读取本机 Codex 保存的项目，合并重复仓库，并检查各个 Git worktree。
- 汇总口径为**当天首次扫描前的今日提交 + 首次扫描后相对工作区基线的净变化**。首次扫描会把已有未提交内容作为零点，因此以前遗留的修改不会每天重新计入；如果当天编辑后才首次启动 App，启动前尚未提交的编辑无法回溯。
- 同一 diff 变更块内，将新增和删除行配对记为“修改”；其余分别计为“新增”和“删除”，三个数量不重复。连续提交对同一行的修改可分别计数。
- 今日按 App 所选时区和 Git 提交者时间计算，统计首次扫描前本机已有分支的非合并提交，不联网拉取远端记录。此后暂存、未暂存和新提交的内容都相对每日基线计算，并包含未被 Git 忽略的新源代码文件。
- 统计源代码及测试，包含空行、注释；不统计文档、配置、二进制及常见构建、第三方依赖目录。数字包含所有作者和工具的改动，不仅是 Codex 的产出。
- 非 Git 目录或扫描失败时，指标卡片的悬停提示会标记结果不完整；项目列表读取依赖 Codex 的本地存储格式，后续版本变化可能需要适配。

开发验证：构建后运行 `"Codex Quota.app/Contents/MacOS/CodexQuota" --code-activity-test`。使用 `--code-activity-scan` 可只读取一次真实项目统计并退出。

尺子验证：`"Codex Quota.app/Contents/MacOS/CodexQuota" --ruler-test`，包含拖动测量、锚点调节、框选宽高、复制、取消、跨屏换算和窗口生命周期检查，并在 `/private/tmp/codex-measure-previews` 输出预览。

取色器验证：`"Codex Quota.app/Contents/MacOS/CodexQuota" --color-picker-test`，包含颜色空间转换、HEX / RGB 格式、复制、取消与重复取色检查，并在 `/private/tmp/codex-color-picker-previews` 输出预览。

<details>
<summary>可选：从源码安装</summary>

本地打包可运行 `zsh package_dmg.sh`，分别生成 `arm64`（Apple Silicon）和 `x86_64`（Intel）安装包。构建目标为 macOS 13；Intel 实机及旧版 macOS 的兼容性仍需验证。已有同名安装包不会被覆盖，可通过 `CODEX_QUOTA_DIST_DIR` 指定输出目录。

需要 Python 3.8+ 和 Xcode Command Line Tools（运行 `xcode-select --install` 安装）。在项目文件夹中执行：

```sh
zsh build.sh
python3 install.py
open "$HOME/Applications/Codex Quota.app"
```

</details>

[MIT License](LICENSE)
