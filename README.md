<p align="center"><img src="docs/images/icon.png" width="128" alt="Pictor 图标"></p>

<h1 align="center">Pictor</h1>

<p align="center">常驻菜单栏的 macOS 截图工具：截图、原地标注、贴图，一个快捷键搞定。</p>

<p align="center">中文 · <a href="README.en.md">English</a></p>

---

Pictor 是自己做的原创工具，功能参照常见的 macOS 截图工具。名字、图标、界面全部自己做，只用 Apple 自带的框架（ScreenCaptureKit、Vision、AppKit、SwiftUI 等），没有第三方依赖。界面中英双语，跟随系统语言，也能在设置里切换。

## 功能

功能分四期做完。当前版本做到 **第 2 期**，没做好的功能在菜单里灰显并标「第 N 期」，也不占快捷键。

| 期 | 功能 | 状态 |
|---|---|---|
| 1 | 区域、窗口、整屏截图；上次区域、预设尺寸、快速截图；原地标注（14 种工具）；贴图；角落缩略图 | 已完成 |
| 2 | 识别文字、中英互译、二维码、一键自动打码；取色、延时截图；截图历史和文字搜索 | 已完成 |
| 3 | 录屏（MP4 / GIF、系统声音和麦克风）、点击高亮、显示按键、剪头尾；录音；屏幕标注 | 开发中 |
| 4 | 滚动长截图；美化；带壳截图；截图对比和测量 | 未开始 |

### 截图

- 按 ⌃A：所有屏幕立刻定格（菜单、悬停提示这种一动就没的也能截到）。
  - 拖动框选区域；鼠标移到窗口上会高亮它，单击就选中这个窗口；按 ⌘A 选中整块屏。
  - 框选时鼠标旁边有放大镜，显示像素格子和颜色值，按 C 复制 HEX，按 ⇧C 复制 RGB。
  - 选好后能拖边、拖角调整，整个拖着挪，方向键微调（⇧ 加方向键一次挪 10 点）。
- ⌃Z 直接选中鼠标下面的窗口：只截窗口本身，被挡住的部分也完整，默认带系统阴影、阴影外透明。
- ⌃X 按上次的位置和大小再截一次。
- ⌃G 出一个固定尺寸的框跟着鼠标走，单击放下；按 Tab 换下一个尺寸，按 1～9 直接选。尺寸按最终图片的像素算，在设置里改。
- ⌃Q 直接截鼠标所在的整块屏，不出工具条，复制并保存。
- 右键或 Esc 随时取消。

### 标注

选好区域后，工具条出现在选区旁边，直接在原地标注：

方框（R）、椭圆（O）、箭头（A）、直线（L）、画笔（P）、高亮笔（H）、文字（T）、序号（N）、马赛克（M）、模糊（B）、放大镜（Z）、聚光灯（S）、裁剪（X）、测量（D）

- 括号里是切换工具的字母键（正在输文字时不生效）。
- 每种工具能选颜色、粗细或字号，下次还记得；方框、椭圆能填充；马赛克、模糊能拖框也能用画笔涂。
- 序号每点一下自动加一，删掉中间一个后面的自动重排。
- 画好的标注能单击选中、拖动、拖控制点改大小、按 Delete 删除，双击文字重新编辑。
- 按住 ⇧ 画方框、椭圆变成正方形、正圆，画线和箭头吸附到 45°。
- ⌘Z 撤销、⇧⌘Z 重做，裁剪也能撤销。

### 完成之后

| 操作 | 作用 |
|---|---|
| 回车，或双击选区 | 复制到剪贴板，同时存一份到「图片/Pictor」 |
| ⌘C | 只复制，不保存 |
| ⌘S | 另存为（选位置和格式） |
| ⌘P | 钉到屏幕 |

完成后屏幕右下角浮出缩略图：可以直接拖进 Slack、微信、Finder、邮件；点一下重新打开编辑；鼠标放上去有复制、钉图、在 Finder 中显示、关闭。默认 5 秒后自动消失，鼠标放在上面时不消失。

文件名形如「Pictor 2026-12-13 19.30.12.png」，默认 PNG，可以在设置里改成 JPG 或 HEIC。

### 贴图

把截图钉在所有窗口的最上面，做对照用：

- 工具条上点「钉到屏幕」或按 ⌘P；⌃S 把剪贴板里的图钉到鼠标位置（剪贴板是文字时排成图再钉）。
- 拖着挪；滚轮缩放；⌥ 加滚轮调透明度；双击关闭；右键菜单里有复制、另存为、重新编辑、透明度、原始大小、关闭、关闭全部。
- ⌃H 一次隐藏所有贴图，再按一次全部显示回来。切换桌面空间时贴图跟着你。

## 快捷键

默认键沿用常见截图工具的 ⌃ + 字母，每个键都能在「设置 › 快捷键」里改、清空、恢复默认。

| 功能 | 默认键 | 期 |
|---|---|---|
| 区域截图 | ⌃A | 1 |
| 窗口截图 | ⌃Z | 1 |
| 上次区域截图 | ⌃X | 1 |
| 预设尺寸截图 | ⌃G | 1 |
| 快速截图 | ⌃Q | 1 |
| 把剪贴板钉到屏幕 | ⌃S | 1 |
| 隐藏 / 显示所有贴图 | ⌃H | 1 |
| 识别文字 | ⌃O | 2 |
| 翻译 | ⌃T | 2 |
| 取色 | ⌃⇧C | 2 |
| 延时截图 | ⌃D | 2 |
| 截图历史 | ⌃F | 2 |
| 录屏 开始 / 停止 | ⌃W | 3 |
| 暂停 / 继续录屏 | ⌃P | 3 |
| 录音 | ⌃E | 3 |
| 屏幕标注 | ⌃B | 3 |
| 滚动长截图 | ⌃⇧L | 4 |
| 带壳截图 | ⌃R | 4 |

注意：这些 ⌃ 键会被 Pictor 全局占用，终端和输入框里同名的编辑键（⌃A 跳到行首、⌃E 跳到行尾、⌃R 搜历史、⌃W 删词等）会失效。不想这样的话，在设置里换成别的键。

## 安装

需要 macOS 15 或更新版本，Apple 芯片和 Intel 芯片都能用（Intel 上没有真机测过）。

本机编译安装（需要装好 Xcode）：

```bash
./scripts/install.sh
```

会编译通用二进制、签名、装进「应用程序」。装好后不自动启动，加 `--launch` 装完马上打开。

签名是临时签名，签名的指定要求只认 Bundle ID（`io.github.maxiaoyancn.pictor`），所以更新版本后不用重新授权。

## 授权

第一次打开时会出现欢迎页：

1. 点「打开系统设置」。
2. 在「隐私与安全性 › 录屏与系统录音」里找到 Pictor，打开开关。
3. 回到欢迎页，看到「已就绪」就能用了。如果开关已经打开但欢迎页还在等，点「重新打开 Pictor」。

没有录屏权限时，Pictor 不注册快捷键，免得白占别的 App 的键。权限卡住时可以在终端里清掉重来：

```bash
tccutil reset ScreenCapture io.github.maxiaoyancn.pictor
```

## 常见问题

**和别的截图工具一起用会怎样？**
两个工具用同一组快捷键时，按一次两边都会截。可以退出另一个，或者在 Pictor 菜单里勾上「暂停快捷键」。

**截图存在哪？**
默认在「图片/Pictor」，可以在「设置 › 保存」里换。那里也能把旧文件移到废纸篓，或者打开自动清理。

**Pictor 会把截图传到网上吗？**
不会。Pictor 不联网，图只存在你自己的电脑上。

## 技术实现

### 架构

```mermaid
%%{init: {"flowchart": {"nodeSpacing": 24, "rankSpacing": 36}}}%%
flowchart TB
    subgraph ENTRY["入口"]
        direction LR
        HK["全局快捷键<br/>Carbon 热键接口"] ~~~ MENU["菜单栏图标<br/>NSStatusItem"] ~~~ DBG["pictor:// 调试入口<br/>只在自测时打开"]
    end

    subgraph APP["Pictor：菜单栏 App（界面和系统调用）"]
        direction LR
        CAP["截图采集<br/>ScreenCapturer"] --> OVL["遮罩和原地标注<br/>OverlayWindow<br/>CanvasController"] --> OUT["导出和输出<br/>AnnotationRenderer<br/>ImageOutput"] --> AFTER["截完之后<br/>缩略图、贴图<br/>历史窗口"]
        REC["识别面板<br/>文字、二维码<br/>翻译"]
        UI["设置、欢迎页<br/>SwiftUI"]
    end

    subgraph CORE["PictorCore：纯逻辑（不依赖 AppKit，有单元测试）"]
        direction LR
        C1["ScreenLayout<br/>三套坐标换算"] ~~~ C2["SelectionGeometry<br/>选区、控制点<br/>窗口命中"] ~~~ C3["AnnotationDocument<br/>标注数据<br/>撤销重做"] ~~~ C4["ShortcutMap<br/>默认键、撞键<br/>保留键"]
        C5["SensitiveDetector<br/>敏感信息识别"] ~~~ C6["HistoryIndex<br/>Retention、FileNamer<br/>历史、保留期、文件名"] ~~~ C7["TextLayout<br/>TranslationDirection<br/>ColorFormat"]
    end

    subgraph SYS["Apple 框架和系统服务"]
        direction LR
        F1["ScreenCaptureKit<br/>CoreGraphics"] ~~~ F2["Vision<br/>Translation"] ~~~ F3["Core Image<br/>ImageIO"] ~~~ F4["AppKit、SwiftUI<br/>NSPasteboard<br/>SMAppService"]
    end

    ENTRY --> APP
    APP -- 调用 --> CORE
    CORE ~~~ SYS
    APP -- 调用 --> SYS
```

录屏、滚动长截图等第 3、4 期的模块做完后再补进这张图。

### 一次区域截图怎么走完

```mermaid
%%{init: {"sequence": {"actorMargin": 20, "messageMargin": 28, "width": 120}}}%%
sequenceDiagram
    autonumber
    actor U as 用户
    participant H as 快捷键
    participant C as 调度
    participant S as 截图采集
    participant O as 遮罩
    participant E as 输出
    participant A as 缩略图、历史

    U->>H: 按 ⌃A
    H->>C: 区域截图
    C->>S: 定格
    S->>S: 先取窗口列表
    S->>S: 各屏并行截图
    S-->>C: 定格图、屏幕排布、窗口
    C->>O: 每屏盖一个遮罩
    U->>O: 拖框，或单击窗口
    opt 选中窗口
        O->>S: 单窗口截图
        S-->>O: 完整的窗口图
    end
    U->>O: 标注，按回车
    O-->>C: 选区和标注
    C->>E: 按像素裁图，叠标注
    E->>E: 写剪贴板，存文件
    E->>A: 浮出缩略图
    A->>A: 后台识别文字，建索引
```

### 关键原理

- **先定格，再框选。** 按下快捷键的一瞬间，用 ScreenCaptureKit 把每块屏并行各截一张原始分辨率的图，遮罩把这张图当背景铺满屏幕。之后框选、标注都在这张静止的图上做，所以菜单、悬停提示这种一动就没的也能截到。导出时直接按像素从这张图里裁，不会再截一次屏。
- **遮罩不抢焦点。** 遮罩是 `.nonactivatingPanel` 样式的 NSPanel，层级是 `.screenSaver`，每块屏一个。它能收键盘和鼠标，但不会把 Pictor 变成前台 App，原来前台 App 的菜单和焦点都不变。
- **三套坐标。** AppKit 的全局坐标原点在主屏左下角，CoreGraphics 和 ScreenCaptureKit 的原点在主屏左上角，遮罩里的视图用每块屏自己的左上角；Retina 屏上 1 点是 2 像素。换算全部集中在 Core 的 ScreenLayout 和 SelectionGeometry 里，有单元测试，多块屏、缩放比不同的屏混着用也对得上。
- **窗口截图。** 鼠标下是哪个窗口，用 CGWindowList 按从前到后的顺序查，列表在遮罩出现前取好。真正出图用 ScreenCaptureKit 的单窗口过滤器 `SCContentFilter(desktopIndependentWindow:)`，所以被别的窗口挡住的部分也完整。带阴影时四周多截一圈，再按透明像素裁掉多余的边，阴影外是透明的。
- **标注是数据，不是像素。** 每个标注是 AnnotationDocument 里的一条记录，撤销重做保存整份快照，删掉一个序号后面的自动重排。屏幕显示和最终导出用同一个 AnnotationRenderer 画，屏幕上看到的就是导出的样子。马赛克和模糊先用 Core Image 对整张定格图做一次像素化、高斯模糊并缓存，标注只是按矩形或画笔路径把这一层盖上去，拖动时不卡。
- **全局快捷键不要辅助功能权限。** 用 Carbon 的 RegisterEventHotKey 注册，系统只把注册过的组合键交给 Pictor，不用监听全部键盘输入。没有录屏权限、功能还没交付、勾了「暂停快捷键」时都不注册，不白占别的 App 的键。改键时 ShortcutMap 检查撞键和系统保留键（切换输入法、聚焦搜索、系统截图、常用编辑键）。
- **识别和翻译都在本机。** 文字用 Vision 的 `VNRecognizeTextRequest`（准确模式，简繁中英日韩），Core 的 TextLayout 把同一行的碎片按位置拼回一行；二维码用 `VNDetectBarcodesRequest`。翻译用系统 Translation 框架离线翻译，只做中英互译，系统只需要中文、英文两个语言包。
- **自动打码。** 识别出文字后，SensitiveDetector 用正则找邮箱、手机号、IP、密钥，身份证号再验校验位，银行卡号再过 Luhn 校验，减少误报；重叠的命中按优先级取舍。每处命中变成一个马赛克标注，一步就能撤销。
- **历史搜索。** 监视保存文件夹（DispatchSource），有新图就在后台用 Vision 识别文字，写进 `~/Library/Application Support/Pictor/history-index.json`。搜索同时匹配图里的文字和文件名里的日期。
- **输出。** ImageIO 编码 PNG、JPG、HEIC（JPG 没有透明通道，铺白底）；剪贴板同时放 PNG 和 TIFF，粘到哪都认。缩略图实现了拖拽源，拖出去的是真实文件。
- **更新不用重新授权。** 临时签名（ad-hoc），签名的指定要求只认 Bundle ID。macOS 按指定要求认 App 的隐私权限，所以重新编译安装后录屏权限还在。
- **只用 Apple 框架。** 没有第三方依赖，也没有 Xcode 工程文件：整个工程是一个 Swift Package，脚本把编出来的可执行文件拼成 .app，编成通用二进制并签名。

### 代码结构

| 位置 | 内容 |
|---|---|
| `Sources/PictorCore` | 纯逻辑（Swift 6 语言模式）：快捷键表、屏幕坐标和选区几何、标注文档、工具条摆放、文件名、保留期、敏感信息识别、识别结果拼行、翻译方向、颜色格式、历史索引 |
| `Sources/Pictor` | 菜单栏 App（AppKit + SwiftUI）：截图采集、遮罩和工具条、标注绘制、输出、贴图、缩略图、识别面板、历史窗口、设置、欢迎页 |
| `Tests/PictorCoreTests` | Core 的单元测试（Swift Testing） |
| `Resources` | Info.plist、图标、中英文案 |
| `scripts` | 编译拼包、安装、隐私扫描、生成图标 |
| `docs` | 需求文档、任务单、自测记录 |

## 开发

```bash
# 单元测试（纯逻辑：选区和坐标、标注文档、快捷键、文件名、保留期等）
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --scratch-path .build-xcode

# 只编本机芯片，快速试跑
PICTOR_NATIVE=1 ./scripts/build-app.sh

# 把界面渲染成 PNG 检查（不需要录屏权限）
build/app.noindex/Pictor.app/Contents/MacOS/Pictor --snapshot /tmp/pictor-shots
```

代码分两块：`Sources/PictorCore` 是不依赖 AppKit 的纯逻辑，先写测试再写实现；`Sources/Pictor` 是菜单栏 App，放界面和系统调用。需求和任务拆分在 `docs/spec.md`、`docs/tickets/`，自测记录在 `docs/self-test.md`。

## 许可证

[MIT](LICENSE)

## 联系作者

有问题、建议，或者只是想聊聊，欢迎加我微信：

<p>
  <img src="Resources/wechat-qr.png" width="180" alt="作者的微信二维码"><br>
  <sub>微信扫码加好友</sub>
</p>

App 里也能找到：菜单栏图标 › 关于 Pictor。
