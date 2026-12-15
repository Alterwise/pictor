# 01: 工程骨架、菜单栏、欢迎页和录屏授权

**What to build:** SwiftPM 工程（PictorCore + Pictor App + 测试目标）、构建和安装脚本（通用二进制、临时签名只认 Bundle ID、产物放 build/app.noindex）、个人信息检查和 pre-push 钩子、MIT LICENSE、git 仓库和 GitHub 私有仓库。启动后菜单栏出现图标，不进 Dock；没有录屏权限时弹居中欢迎页，一键打开「隐私与安全性 › 录屏与系统录音」，授权后变成「已就绪」。中英文案框架和语言切换（跟随系统 / 中文 / English）就位。

**Phase:** 第 1 期

**Blocked by:** 无（可以直接开始）

**Status:** todo

- [ ] `DEVELOPER_DIR=… swift test` 能跑（先有一个占位测试）
- [ ] scripts/install.sh 一条命令编通用二进制、签名、装进 /Applications 并启动；`codesign -d -r-` 显示指定要求只认 Bundle ID
- [ ] 菜单栏出现模板图标，浅色深色都清楚；菜单分组用 sectionHeader、菜单项带 SF Symbols
- [ ] 没权限时启动弹欢迎页；授权后欢迎页变「已就绪」，需要重开时有「重新打开 Pictor」按钮
- [ ] pre-push 钩子拦得住本机路径、邮箱、手机号、二维码图片；本机 git 配置放行的联系方式和二维码文件能通过
- [ ] 私有仓库建好并推送（当时建在 maxiaoyancn/pictor，2026-12-15 转到 YourAnotherChoice/pictor）
