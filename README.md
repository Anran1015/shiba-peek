# Shiba Peek · 柴犬桌宠

黑柴、黄柴和白柴会戴着贝雷帽从屏幕边缘探头。点击柴犬让它趴到桌面，右键换毛色或调整大小。有 Codex 任务等你回复时，柴犬会冒出数字气泡；成功完成且尚未查看的任务会显示绿色勾。

**[在浏览器里玩捡球](https://anran1015.github.io/shiba-peek/)** · **[下载 Mac 版](https://github.com/Anran1015/shiba-peek/releases/latest/download/Shiba-Peek-Mac.zip)** · **[下载 Windows 测试版](https://github.com/Anran1015/shiba-peek/releases/latest/download/Shiba-Peek-Windows-0.1.0-preview.zip)**

## 先试捡球

按住柴犬爪边的橙色小球，拖到想扔的位置再松手。柴犬会跑过去叼球，送回你的起投点。也可以点「示范一次」。网页使用正式桌宠的摇尾素材来演示投球和接球。这是独立的网页交互原型，可在浏览器运行，也可下载 [shiba-fetch.html](https://github.com/Anran1015/shiba-peek/releases/latest/download/shiba-fetch.html) 离线打开。桌面版目前提供贴边和桌面停驻两种模式。

## 安装桌宠

- **Mac 0.6.1** 适用于 Apple Silicon、macOS 14 及以上。解压 ZIP，把 `Shiba Peek.app` 移到「应用程序」后打开。当前内测包使用本机签名，尚未经过 Apple 公证。首次下载可能收到开发者验证提示。请确认来源并按设备的安全设置决定是否运行。[Apple 的说明](https://support.apple.com/en-us/102445)
- **Windows 0.1.0 预览版** 目标系统为 Windows 11。完整解压 ZIP，双击 `ShibaPeek.exe`，保留旁边的 `Heads` 文件夹。已交叉编译并用模拟 Codex 数据验证读取逻辑，Windows 真机交互待验证。此包未签名，预览范围为主显示器，命令审批钩子尚未接入。
- **本机任务数据** 来自当前用户的 Codex。没有兼容的 Codex 数据时仍可体验桌宠。Mac 的命令审批提醒还可以选装钩子，由使用者在自己的 Codex 中审阅。[Mac 使用说明](mac/README.md)

## 用自己的 AI 助手从源码运行

将下面这段话和仓库链接一起交给你的本地编码助手即可：

> 请检查我的操作系统，阅读本仓库 README。先帮我打开 docs/index.html 试玩捡球。如果我想运行桌宠，再按下方对应平台的步骤从源码构建，并告诉我怎样打开。安装审批提醒前请让我审阅配置。

**Mac** 需要 Swift 6 工具链、Xcode Command Line Tools 和 Python 3，从仓库根目录执行以下命令。构建使用仓库中现成的图片资源。

```bash
cd mac
python3 -B tools/build.py --output .build/app
open ".build/app/Shiba Peek.app"
```

**Windows** 可用带 .NET 桌面开发工作负载及 .NET Framework 4.8 目标包的 Visual Studio 打开 [ShibaPeek.csproj](windows/Source/ShibaPeek.csproj)，选择 Release 构建并运行。随程序输出的图片位于 `Heads`。

上游代码及原始许可见 [Mac Notices](mac/Notices) 和 [Windows Notices](windows/Notices)。
