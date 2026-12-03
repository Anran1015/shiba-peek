# Shiba Peek · 柴犬桌宠

[English](README.md) · **简体中文**

一只戴画家贝雷帽的小柴犬趴在屏幕边缘。鼠标移过去，它会探出头。点一下，它就来到桌面上陪你。

[在浏览器试玩接球](https://anran1015.github.io/shiba-peek/) · [下载 Mac 版](https://github.com/Anran1015/shiba-peek/releases/latest/download/Shiba-Peek-Mac.zip) · [下载 Windows 预览版](https://github.com/Anran1015/shiba-peek/releases/latest/download/Shiba-Peek-Windows-0.1.0-preview.zip)

## 选一只柴犬

有**黑柴、黄柴、白柴**三种毛色。右键点狗就能换毛色，也能用滑杆调整大小。

![三只戴棕色贝雷帽的柴犬，从左到右是黑柴、黄柴和白柴](assets/readme/coats.png)

## 柴犬的五种状态

下面的动图使用示例桌面演示 **macOS 0.7.3 预览版**。目前公开下载的 **Mac 0.6.1** 支持贴边探头、桌面停驻和 Codex 状态提醒。打盹、桌面接球和「找自由」展示的是新版体验。

**贴边探头。** 平时只从屏幕边缘露出一点头。鼠标移到脸上，它会眨眨眼，再往外探一点。

![柴犬从屏幕边缘探头并眨眼](assets/readme/peek.gif)

**桌面停驻。** 点一下柴犬，它就趴到桌面上，摇着卷尾巴，眼睛跟着你的光标转。

![趴在桌面上的柴犬轻轻摇动卷尾](assets/readme/desktop.gif)

**打盹。** 趴着安静待满三分钟，柴犬会歪头闭眼。也可以从菜单选「打个盹」，点一下就能叫醒它。

![柴犬慢慢歪头，闭上眼睛睡着了](assets/readme/sleep.gif)

**接球。** 按住爪边的球，拖到想扔的位置再松手。柴犬会追过去，在落点叼起球，再送回来。它玩的时候，你仍能点击桌面上的其他应用。

![柴犬在桌面追球，叼起球后送回起投点](assets/readme/fetch.gif)

**找自由（Wandering）。** 柴犬会沿当前高度朝前走。遇到露出侧边的应用窗口，它可以从近侧爬上去，穿过窗顶，从另一侧下来，再继续走。它还会沿显示器四边绕行。把狗拖到新位置，松手后它会接着走。动图为加速回放。

![柴犬翻过应用窗口，继续沿屏幕边缘行走](assets/readme/wandering.gif)

## 可选的 Codex 状态提醒

Mac 预览版默认是纯桌宠。想看工作进度时，右键柴犬，或点菜单栏的爪印，勾选「显示 Codex 任务状态」。

- 数字气泡显示有几个聊天需要你回复、批准或查看。
- 任务已完成、等你查看时，会出现绿色勾。
- 点气泡打开任务列表，再选一项就能回到对应的 Codex 聊天。

柴犬在 Mac 本地读取任务状态。命令审批提醒的配置见 [Mac 使用说明](mac/README.md)。

## 安装或从源码运行

**Mac 0.6.1** 适用于 Apple Silicon 和 macOS 14 及以上。解压后，把 **Shiba Peek.app** 移到「应用程序」并打开。当前安装包使用本机签名，尚未经过 Apple 公证。[Apple 的打开说明](https://support.apple.com/en-us/102445)

**Windows 0.1.0 预览版** 面向 Windows 11，活动范围为主显示器。完整解压 ZIP，保留 **Heads** 文件夹，双击同目录的 **ShibaPeek.exe**。当前预览包未签名，Windows 真机交互仍待验证。

从源码构建可参考 [Mac 指南](mac/README.md)，或打开 [Windows Visual Studio 工程](windows/Source/ShibaPeek.csproj)。第三方许可见 [Mac Notices](mac/Notices) 和 [Windows Notices](windows/Notices)。
