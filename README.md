<p align="center">
  <img src="docs/images/icon.png" width="128" height="128" alt="Pictor 图标">
</p>

<h1 align="center">Pictor</h1>

<p align="center">常驻菜单栏的 macOS 截图工具：截图、原地标注、贴图，一个快捷键搞定。</p>

<p align="center">
  <a href="https://github.com/Alterwise/pictor/releases/latest"><b>下载最新版 ›</b></a>
  &nbsp;&nbsp;&nbsp;&nbsp;
  <a href="#安装">安装说明 ›</a>
  &nbsp;&nbsp;&nbsp;&nbsp;
  <a href="README.en.md">English ›</a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/hero-dark.png">
    <img src="docs/images/hero-light.png" width="100%" alt="框选了窗口里的一块，原地画了方框、箭头、序号和高亮，下面是截图工具条">
  </picture>
</p>

<p align="center">
  <sub>免费开源 · 约 3 MB · 只在检查更新时联网，不收集数据 · Apple 芯片和 Intel 芯片 · macOS 15 或更新</sub>
</p>

<br>

## 功能

只用 Apple 自带的框架（ScreenCaptureKit、Vision、AppKit、SwiftUI 等），没有第三方依赖。界面中英双语，跟随系统语言，也能在设置里切换。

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

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/capture-dark.png">
    <img src="docs/images/capture-light.png" width="100%" alt="正在框选窗口里的一块：选区四周有调整点，左上角显示像素尺寸，鼠标旁边的放大镜显示像素格子和颜色值">
  </picture>
</p>

### 标注

选好区域后，工具条出现在选区旁边，直接在原地标注：

方框（R）、椭圆（O）、箭头（A）、直线（L）、画笔（P）、高亮笔（H）、文字（T）、序号（N）、马赛克（M）、模糊（B）、放大镜（Z）、聚光灯（S）、裁剪（X）、测量（D）

- 括号里是切换工具的字母键（正在输文字时不生效）。
- 每种工具能选颜色、粗细或字号，下次还记得；方框、椭圆能填充；马赛克、模糊能拖框也能用画笔涂。
- 箭头尾细头粗，粗细五档，调的是整根箭头的比例（头的大小、最粗和最细处一起变）；拖得很短时整根按比例缩小。
- 序号每点一下自动加一，删掉中间一个后面的自动重排。
- 画好的标注能单击选中、拖动、拖控制点改大小、按 Delete 删除，双击文字重新编辑。
- 按住 ⇧ 画方框、椭圆变成正方形、正圆，画线和箭头吸附到 45°。
- ⌘Z 撤销、⇧⌘Z 重做，裁剪也能撤销。

<p align="center">
  <img src="docs/images/annotate.jpg" width="100%" alt="14 种标注工具画在同一张图上：方框、椭圆、箭头、直线、画笔、高亮笔、文字、序号、马赛克、模糊、放大镜、聚光灯、测量">
</p>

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

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/pin-dark.png">
    <img src="docs/images/pin-light.png" width="100%" alt="一张标注过的截图钉在其他窗口上面">
  </picture>
</p>

### 录屏和录音

- ⌃W 像截图一样选范围：拖框选区域、单击选窗口、⌘A 选整块屏。选好后出控制条：
  - 格式 MP4 或 GIF；
  - 系统声音、麦克风（默认都关）；
  - 点击高亮（每次点击出一个淡出的圆圈）、显示按键（录制范围底部显示刚按的键）。
- 点「开始录制」后倒数（默认 3 秒，设置里能改 0～10 秒）。录的时候菜单栏图标变成红点加计时，范围外一圈虚线框（不会录进去）。
- ⌃P 暂停和继续（只在录屏时占用这个键），⌃W 或点菜单栏停止。暂停的那段不在视频里。
- 录完存到「图片/Pictor/录屏」，角落出缩略图。点缩略图打开预览，能剪掉开头和结尾另存一份，原文件保留，GIF 也能剪。
- MP4 默认每秒 30 帧（设置里可改 60），按屏幕原生清晰度录；GIF 每秒 15 帧，最长边不超过 1280 像素。
- 选了窗口时只录那个窗口，被挡住、挪走也照录它本身（这时点击圆圈和按键浮层录不进去）。
- ⌃E 录音：系统声音、麦克风（默认只开麦克风），存成 m4a 放到「图片/Pictor/录音」，再按 ⌃E 停止。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/record-dark-zh.png">
    <img src="docs/images/record-light-zh.png" width="100%" alt="录制范围外一圈虚线框，范围里有点击高亮的圆圈和刚按的键，下面是录屏控制条">
  </picture>
</p>

### 屏幕标注

⌃B 直接在屏幕上画，不截图：画笔、高亮笔、箭头、方框、文字，小工具条选工具和颜色，⌘Z 撤销。按 Esc 或再按 ⌃B 退出，画的全部清掉。标注时下面的 App 点不到；边标注边录屏，画的会录进视频。

<p align="center">
  <img src="docs/images/screen-annotate.png" width="60%" alt="屏幕标注的工具条">
</p>

### 长截图

- ⌃⇧L 框选一块会滚动的区域，然后自己慢慢往下滚，Pictor 自动把滚出来的新内容接到下面。
- 已经用 ⌃A 框好了也不用重来：点工具条上的「长截图」（一个上下拉长的框），直接用这块选区开始；点选的窗口按它在屏上的范围来。画了标注或裁剪过时这个按钮是灰的（长截图要重新采集屏幕，标注会丢），撤销后又能用。
- 旁边的预览显示整张长图：越长缩得越小，缩到看不清时宽度不变、跟着最新接上的内容往下滚，新接上的那段会亮一下。往上翻看时暂停跟随，再接上新内容或翻回底部就继续跟。
- 顶上、底下固定不动的栏（吸顶导航、底部输入框）只出现一次。
- 滚太快对不上时提示「滚慢一点」，不会悄悄拼错。最长 30000 像素。
- 「自动滚动」：Pictor 自己一屏一屏往下滚，到底了自动停，随时能停。第一次用要给「设备控制和数据访问」权限（旧版系统叫「辅助功能」）。
- 点「完成」后长图进入标注工具条，和普通截图一样标注、复制、保存、钉图。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/scroll-dark-zh.png">
    <img src="docs/images/scroll-light-zh.png" width="100%" alt="框住一个会滚动的列表，旁边的长截图面板里是正在变长的整张长图预览">
  </picture>
</p>

### 美化和带壳

- 工具条上点「美化」：背景（四种渐变、两种纯色，也能自选颜色）、留白 0～200 像素、圆角、阴影、比例（自动 / 16:9 / 4:3 / 1:1），右边实时预览。参数下次还记得。
- ⌃R 框选完（或在工具条点「带壳」）套一个外壳：Mac 窗口、浏览器、笔记本、手机。外壳是线条和色块画的通用样子，背景和留白跟美化共用。
- 点「完成」回到工具条，接着复制、保存。

<p align="center">
  <img src="docs/images/beautify.jpg" width="49%" alt="加了渐变背景、圆角和阴影的截图">
  <img src="docs/images/frame-laptop.jpg" width="49%" alt="套上笔记本电脑外壳的截图">
</p>

### 对比和测量

在历史窗口里按住 ⌘ 选两张图，点「对比」：左右并排、叠在一起拖滑杆调透明度、差异高亮（不同的像素标红，显示差异比例）。尺寸不同按左上角对齐。打开「测量」后在图上拖一个框，显示像素宽、高和对角线长度。

<p align="center">
  <img src="docs/images/compare-zh.png" width="100%" alt="对比窗口：两张截图并排显示">
</p>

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

<p align="center">
  <img src="docs/images/shortcuts-zh.png" width="60%" alt="设置里的快捷键页">
</p>

## 安装

需要 macOS 15 或更新版本，Apple 芯片和 Intel 芯片都能用（Intel 上没有真机测过）。

1. 到 [Releases](https://github.com/Alterwise/pictor/releases/latest) 下载 `Pictor-<版本>.zip`，解压后把 `Pictor.app` 拖进「应用程序」。旁边的 `.sha256` 文件可以用来核对：`shasum -a 256 -c Pictor-<版本>.zip.sha256`。
2. 第一次打开会被系统拦住，因为这个包没有经过 Apple 公证（作者没有付费开发者账号）。到「系统设置 › 隐私与安全」页面下方点「仍要打开」；或者在终端运行：
   ```bash
   xattr -dr com.apple.quarantine /Applications/Pictor.app
   ```
3. 第一次截图时按欢迎页的提示，到「隐私与安全 › 录屏与系统录音」打开 Pictor（其他权限见下面「授权」）。

**更新**：有新版时 Pictor 会提示，点「更新」就行，它自己下载、校验、替换并重新打开，不用重新授权。也可以随时点菜单里的「检查更新…」。0.1.7 及以前的版本没有这个功能，要手动更新一次：退出 Pictor，用新版替换「应用程序」里的旧版再打开。

也可以本机编译安装（需要装好 Xcode）：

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

别的权限只在用到时才要，都在「系统设置 › 隐私与安全性」里，也能在「设置 › 权限」里看开没开：

| 权限 | 什么时候要 | 不给会怎样 |
|---|---|---|
| 麦克风 | 录屏或录音时第一次打开麦克风（系统弹窗点「允许」） | 只能录系统声音 |
| 输入监控 | 录屏时第一次打开「显示按键」，打开后重新打开 Pictor | 录屏里不显示按键 |
| 设备控制和数据访问（旧版叫「辅助功能」） | 长截图第一次点「自动滚动」 | 长截图只能自己滚 |

## 常见问题

**和别的截图工具一起用会怎样？**
两个工具用同一组快捷键时，按一次两边都会截。可以退出另一个，或者在 Pictor 菜单里勾上「暂停快捷键」。

**截图存在哪？**
默认在「图片/Pictor」，可以在「设置 › 保存」里换。那里也能把旧文件移到废纸篓，或者打开自动清理。

**Pictor 会把截图传到网上吗？**
不会。图只存在你自己的电脑上。

**Pictor 会联网吗？**
会联网，只为一件事：检查更新。Pictor 每天最多一次去 GitHub 看有没有新版，点「更新」时从那里下载安装包。不发送任何设备或个人信息，没有统计；截图和录屏不会离开你的电脑。不想让它联网，在「设置 › 通用」里关掉「自动检查更新」，之后只有自己点「检查更新…」才会联网。具体发了什么见 [docs/updates.md](docs/updates.md#会发出什么)。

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
        REC["识别面板<br/>文字、二维码<br/>翻译"] ~~~ RECORD["录屏、录音<br/>RecordingController<br/>ScreenRecorder"] ~~~ SCROLL["长截图<br/>ScrollCapture<br/>Controller"] ~~~ BEAU["美化、带壳<br/>BeautifyRenderer"]
        ANNO["屏幕标注<br/>ScreenAnnotator"] ~~~ COMP["对比和测量<br/>CompareWindow"] ~~~ UI["设置、欢迎页<br/>SwiftUI"]
    end

    subgraph CORE["PictorCore：纯逻辑（不依赖 AppKit，有单元测试）"]
        direction LR
        C1["ScreenLayout<br/>三套坐标换算"] ~~~ C2["SelectionGeometry<br/>选区、控制点<br/>窗口命中"] ~~~ C3["AnnotationDocument<br/>标注数据<br/>撤销重做"] ~~~ C4["ShortcutMap<br/>默认键、撞键<br/>保留键"]
        C5["SensitiveDetector<br/>敏感信息识别"] ~~~ C6["HistoryIndex<br/>Retention、FileNamer<br/>历史、保留期、文件名"] ~~~ C7["TextLayout<br/>TranslationDirection<br/>ColorFormat"] ~~~ C8["ScrollStitcher<br/>长图拼接"]
        C9["RecordingGeometry<br/>PauseTimeline<br/>GifPlan、GifTrim"] ~~~ C10["BeautifyLayout<br/>DeviceFrameLayout<br/>PixelDiff"]
    end

    subgraph SYS["Apple 框架和系统服务"]
        direction LR
        F1["ScreenCaptureKit<br/>CoreGraphics"] ~~~ F2["Vision<br/>Translation"] ~~~ F3["AVFoundation、AVKit<br/>Core Image、ImageIO"] ~~~ F4["AppKit、SwiftUI<br/>NSPasteboard<br/>SMAppService"]
    end

    ENTRY --> APP
    APP -- 调用 --> CORE
    CORE ~~~ SYS
    APP -- 调用 --> SYS
```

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
- **录屏边录边写文件。** ScreenCaptureKit 的流送来画面、系统声音、麦克风，AVAssetWriter 直接写成 MP4（画面太大时自动换 HEVC）。暂停时丢掉这段的帧，之后的时间戳整体往前挪（Core 的 PauseTimeline），视频里看不出停过；画面不动时没有新帧，停止时把最后一帧补到停止的时刻。系统声音和麦克风先各写一条音轨，录完再混成一条，很多播放器只放第一条。
- **GIF 和剪头尾。** GIF 先按 MP4 录，再按 Core 的 GifPlan 每秒取 15 帧、缩到最长边 1280 像素，用 ImageIO 写出；每帧停留时间按累计时间取整（7、6、7 百分之一秒轮着来），总长和视频一致。剪 MP4 用 AVAssetExportSession 原样拷贝那一段，不重新编码；剪 GIF 只挑选帧，也不重新编码。
- **点击圆圈和按键要录进去，虚线框不要。** 录区域时过滤器排除 Pictor 自己的窗口，但把点击圆圈、按键浮层、屏幕标注这几个窗口列为例外；录制中开关屏幕标注时实时换过滤器。显示按键用只读的键盘监听（要「输入监控」权限），点击用全局鼠标监听（不要权限）。
- **长截图按行对齐。** 每秒约 10 帧采集选区，每一行算一个指纹（右边一条会动的滚动条不算，纯色行记 0、不参与比对）。Core 的 ScrollStitcher 先找出两帧顶上、底下一模一样的行当固定栏，再在中间找滚动的位移，只把新滚出来的几行接到下面；找不到能对上的位移就报「对不上」，不硬拼。自动滚动用 CGEvent 发像素级的滚动事件，连续两次没有新内容就停。
- **美化、带壳和对比的排版在 Core。** 画布多大、图放哪、四种外壳的屏幕区域都由 BeautifyLayout、DeviceFrameLayout 算（有手算好的单元测试），App 只负责按排版画；预览和导出用同一份绘制代码，预览用缩小图画得快。对比时把两张图转成 RGBA 像素，PixelDiff 按左上角对齐逐像素比，任一通道差超过容差就标红。
- **更新不用重新授权。** 临时签名（ad-hoc），签名的指定要求只认 Bundle ID。macOS 按指定要求认 App 的隐私权限，所以重新编译安装后录屏权限还在。
- **更新包要过签名。** 每个版本附一份用 Ed25519 签过的更新说明，写着版本号、安装包大小和 SHA-256；公钥写在 App 里，用 CryptoKit 验。只装比现在高的版本，下载地址和每次跳转都只认 GitHub。解压后再查 Bundle ID 和代码签名，都对才和旧版互换位置（APFS 上一步完成），新版打不开就换回旧版。细节、发版和密钥管理见 [docs/updates.md](docs/updates.md)。
- **只用 Apple 框架。** 没有第三方依赖，也没有 Xcode 工程文件：整个工程是一个 Swift Package，脚本把编出来的可执行文件拼成 .app，编成通用二进制并签名。

### 代码结构

| 位置 | 内容 |
|---|---|
| `Sources/PictorCore` | 纯逻辑（Swift 6 语言模式）：快捷键表、屏幕坐标和选区几何、标注文档、工具条摆放、文件名、保留期、敏感信息识别、识别结果拼行、翻译方向和语言包进度、颜色格式、历史索引、录制范围和暂停时间轴、GIF 抽帧和剪辑、按键显示、长图拼接、美化和外壳排版、像素对比 |
| `Sources/Pictor` | 菜单栏 App（AppKit + SwiftUI）：截图采集、遮罩和工具条、标注绘制、输出、贴图、缩略图、识别面板、历史窗口、录屏和录音、预览和剪辑、屏幕标注、长截图、美化和带壳、对比窗口、设置、欢迎页 |
| `Sources/AppUpdater` | 检查更新和安装更新（和 Tessera 共用同一份）；开关和公钥在 `Sources/Pictor/Updates.swift` |
| `Sources/UpdateSigner` | 发版工具，不进 App：生成签名密钥、签更新说明 |
| `Tests/PictorCoreTests` | Core 的单元测试（Swift Testing） |
| `Tests/PictorTests` | 标注画出来的像素对不对（打码、放大镜） |
| `Tests/AppUpdaterTests` | 更新：签名、版本比较、解压、下载、替换和回退 |
| `Resources` | Info.plist、图标、中英文案 |
| `scripts` | 编译拼包、安装、更新的签名密钥和端到端测试、隐私扫描、发版前的安装包检查、生成图标 |
| `docs` | 需求文档、任务单、自测记录、更新和密钥管理 |

## 开发

```bash
# 单元测试（纯逻辑：选区和坐标、标注文档、快捷键、文件名、保留期等）
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --scratch-path .build-xcode

# 端到端测试更新（在临时目录里真的更新一次，不碰装好的那份）
./scripts/test-update.sh

# 只编本机芯片，快速试跑
PICTOR_NATIVE=1 ./scripts/build-app.sh

# 把界面渲染成 PNG 检查（不需要录屏权限）
build/app.noindex/Pictor.app/Contents/MacOS/Pictor --snapshot /tmp/pictor-shots
```

README 里的配图也是这样离屏渲染的：文件名以 `readme-` 开头，背景是画出来的示意窗口，叠上 Pictor 真实的界面；英文界面的加 `-AppleLanguages '(en)'`，中文的加 `-AppleLanguages '(zh-Hans)'`。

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

## 更多 App

- [Tessera](https://github.com/Alterwise/tessera)：窗口分屏，按快捷键或拖拽，把窗口贴到半屏、三分之一、六分之一。

全部作品见 [Alterwise](https://github.com/Alterwise)。
