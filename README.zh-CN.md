# Shiba Peek · 柴犬桌宠

[English](README.md) · **简体中文**

柴柴趴在屏幕边缘。鼠标移过去，它会探出头。点一下，它就来到桌面上陪你。

**[访问柴柴官网](https://anran1015.github.io/shiba-peek/?lang=zh) · [在浏览器试玩接球](https://anran1015.github.io/shiba-peek/games/fetch.html)**

[下载 Mac 版](https://github.com/Anran1015/shiba-peek/releases/latest/download/Shiba-Peek-Mac.zip) · [下载 Windows 版](https://github.com/Anran1015/shiba-peek/releases/latest/download/Shiba-Peek-Windows.zip)

**v0.7.15** 包含 **Mac 0.7.15** 和 **Windows 0.1.11**。[更新说明与校验值](https://github.com/Anran1015/shiba-peek/releases/tag/v0.7.15) <!-- published-release -->

## 选一只柴柴

四种毛色从左到右依次是**黑柴、赤柴、胡麻柴、白柴**。胡麻柴是暖灰色的，脸颊是奶油白。右键点柴柴，选圆形色块就能换毛色，也能用滑杆在 100% 到 200% 之间调整大小。趴着时，在柴柴身上来回晃动鼠标，它会向右歪头看你，停两秒后自己回正。

在 Mac 和 Windows 上，趁柴柴醒着趴在桌面时，双击脑袋或贝雷帽就能拍拍它。它会闭眼压低耳朵，甩甩头，再摇尾巴。开启系统的减少动态效果后，它会短暂闭眼。

![黑柴、赤柴、胡麻柴和白柴从左到右并排趴着](assets/readme/resting-coats.png)

Mac 和 Windows 版的菜单默认跟随系统语言。右键柴柴，打开「Language / 语言」，可以选 English、简体中文或「跟随系统」。柴柴会记住选择。本地调试时，先退出桌宠，再用 `--lang en` 或 `--lang zh` 启动可执行文件，就能只为这一次启动指定语言。

## 和柴柴玩球

**接球 · Mac、Windows 和网页版。** 按住前爪旁的球，拖到想扔的位置再松手。柴柴会转头盯住球，快步跟过去，低头叼起，转身送回爪边。在桌宠上右键选「接球」，就能直接在桌面上扔球。

[![黑柴、赤柴、胡麻柴和白柴叼着球转身，点图可看动图](assets/readme/carrying-coats.png)](assets/readme/carrying-turn.gif)

**自己玩球 · Mac、Windows 和网页版。** 在桌宠的右键菜单或网页版试玩中选「自己玩球」，柴柴会抬起前爪拨球，绕到另一侧再拨回来。玩一两个来回，它就趴下休息。想加入时，直接按住滚动中的球，顺势拖出去再松手，就切换成了接球。

![自己玩球的三个实际画面：前爪碰球、追上滚动的球、从另一侧拨回](assets/readme/solo-paw-taps.png)

柴柴在桌面上安静趴两三分钟，也可能自己开始玩。两端桌宠都可以在玩球时右键换毛色、调大小，当场生效。

## 柴柴的日常

这六段动图在示例桌面上展示 Mac 版的玩法和任务提醒。

<table>
  <tr>
    <td width="33%" valign="top"><a href="assets/readme/peek.gif"><img src="assets/readme/peek.gif" width="240" alt="贴边探头动图"></a><br><strong>贴边探头</strong><br>鼠标移过去，探头并眨眼。</td>
    <td width="33%" valign="top"><a href="assets/readme/desktop.gif"><img src="assets/readme/desktop.gif" width="240" alt="趴着的柴柴轻轻摇了几下卷尾"></a><br><strong>桌面停驻</strong><br>趴着时偶尔眨眨眼、摇摇尾巴，走路时也会自然眨眼。</td>
    <td width="33%" valign="top"><a href="assets/readme/sleep.gif"><img src="assets/readme/sleep.gif" width="240" alt="打盹动图"></a><br><strong>打盹</strong><br>闭眼后，小 Z 依次浮起、淡出。点柴柴即可叫醒。</td>
  </tr>
  <tr>
    <td width="33%" valign="top"><a href="assets/readme/fetch.gif"><img src="assets/readme/fetch.gif" width="240" alt="柴柴趴着看球，起身捡球，再把球放回前爪旁"></a><br><strong>接球</strong><br>把球拖出去再松手，柴柴会叼回来。</td>
    <td width="33%" valign="top"><a href="assets/readme/wandering.gif"><img src="assets/readme/wandering.gif" width="240" alt="找自由动图"></a><br><strong>找自由（Wandering）</strong><br>翻过窗口，沿屏幕边缘探索。</td>
    <td width="33%" valign="top"><a href="assets/readme/tasks.gif"><img src="assets/readme/tasks.gif" width="240" alt="Codex 任务状态动图"></a><br><strong>Codex 任务状态</strong><br>查看待回复、待批准和已完成的任务。</td>
  </tr>
</table>

点击动图可查看大图。Wandering 为加速回放，任务列表使用示例数据。

Mac 和 Windows 都可以选「一边儿去」，让柴柴贴到离自己较近的左边缘或右边缘。开启任务状态后，鼠标在贴边的柴柴上稍停就会展开任务卡。点卡片外面即可收起，柴柴仍待在原来那一侧。

## 订阅更新

在 GitHub 仓库顶部选 **Watch → Custom → Releases**，或用阅读器订阅 [main 分支的提交](https://github.com/Anran1015/shiba-peek/commits/main.atom)。支持应用内更新的桌宠每天检查一次。也可以随时右键柴柴，点「检查更新」。有新版时，菜单会显示带红点的「更新到 v…」。点一下即可下载、校验和安装，柴柴重启后会保留你的设置。

## 可选的任务状态提醒

Mac 和 Windows 版默认都是纯桌宠。想看工作进度时，右键柴柴，或点 Mac 菜单栏、Windows 托盘里的爪印，在「任务来源」一行选择 Codex 或 GHCP（GitHub Copilot）。选 Copilot 时，柴柴会跟踪独立桌面 App 中 **This computer** 的本机会话。两个来源分别保存未读的完成提醒。

- 数字气泡显示有几个聊天需要你回复、批准或查看。
- 有聊天完成就会显示绿勾，即使其他聊天还在进行。点开任务卡，绿勾会自动消失，完成结果会留在本次列表里。如果还有任务在跑，头顶会恢复三个点。
- 点气泡打开任务卡。选一项就能回到对应 App 里的聊天，点卡片外面即可收起。

柴柴在本机读取任务状态。Codex 命令审批提醒的配置见 [Mac 使用说明](mac/README.md) 或 [Windows 使用说明](windows/README.md)。

## 安装或从源码运行

**Mac** 适用于 Apple Silicon 和 macOS 14 及以上。解压后，把 **Shiba Peek.app** 移到「应用程序」并打开。当前安装包使用本机签名，尚未经过 Apple 公证。[Apple 的打开说明](https://support.apple.com/en-us/102445) 如果出现「Apple 无法验证」，先核对 ZIP 与发布页的 **SHA256SUMS.txt**。确认来源可信后，在「系统设置 → 隐私与安全性」中选择「仍要打开」。

**Windows** 适用于 Windows 11 和 .NET Framework 4.8。完整解压 ZIP，保留随包文件夹，双击 **ShibaPeek.exe**。玩球使用 Windows 11 随附的 [Microsoft Edge WebView2 Runtime](https://developer.microsoft.com/microsoft-edge/webview2/)。当前 Windows 包未签名。

### 从源码运行

第一次先克隆仓库。已有本地仓库时，运行 `git pull --ff-only`，再重新构建。

```sh
git clone https://github.com/Anran1015/shiba-peek.git
cd shiba-peek
```

Apple 芯片 Mac 装好 Swift 6、Xcode Command Line Tools 和 Python 3 后，可在仓库根目录运行以下命令。

```sh
python3 mac/tools/build.py --output mac/.build/app
open "mac/.build/app/Shiba Peek.app"
```

Windows 在 Visual Studio 中安装「.NET 桌面开发」工作负载和 .NET Framework 4.8 目标包，打开 [Windows 工程](windows/Source/ShibaPeek.csproj)，构建并运行。可选的任务提醒配置见 [Mac 指南](mac/README.md) 和 [Windows 指南](windows/README.md)。第三方许可见 [Mac Notices](mac/Notices) 和 [Windows Notices](windows/Notices)。

### 同步网页版

安装 Pillow 11.3.0 后，在仓库根目录运行 `python tools/sync_site.py`。脚本导出柴柴素材，将原生接球游戏及其桌面适配脚本复制到 `docs/games/`，并从英文 README 读取已发布版本。发版后，可在本地取得对应标签，运行 `python tools/sync_site.py --release-tag TAG` 更新官网展示的版本与发行说明。
