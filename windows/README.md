# Shiba Peek for Windows · 0.1.13

Extract the whole ZIP and open **ShibaPeek.exe**. Keep the included folders beside it. This unsigned build targets Windows 11 with .NET Framework 4.8. The desktop ball games use the [Microsoft Edge WebView2 Runtime](https://developer.microsoft.com/microsoft-edge/webview2/).

Right-click the Shiba or open its paw icon in the system tray. The six modes are arranged in three rows. The highlighted button shows the current mode. The coat swatches are **Black**, **Red**, **Sesame**, and **White** from left to right. A honey-colored ring marks your selection. Use the slider to adjust the size from 100% to 200%.

Double-click the head or beret while your Shiba is lying awake to pat it. It closes its eyes, folds its ears, shakes its head, then wags its tail. With Windows animations turned off, it briefly closes its eyes.

| Menu | What the Shiba does |
| --- | --- |
| 一边儿去 | Docks at the nearer screen edge and peeks out when you hover. |
| 趴下休息 | Lies down. After a quiet spell, it may play with the ball or take a nap. |
| 找自由 | Walks along the desktop, climbs windows and explores the edges of its screen. |
| 接球 | Follows the ball with its head. Drag the ball from beside its paws and release to throw. |
| 自己玩球 | Taps the ball back and forth for one or two rounds, then lies down. Grab the rolling ball to start a throw in the same gesture. |
| 打个盹 | Settles down to sleep. Click the dog or choose 趴下休息 to wake it. |

In the **Source** row, choose **Codex** or **GHCP** (GitHub Copilot) to see local task activity. Select **关闭** for a standalone pet. The Copilot source reads local sessions indexed by the GitHub Copilot desktop app, including running work, paired approvals and questions, and confirmed completions. Clicking a chat opens it in the selected app. Click the bubble to open the task list. A reply, approval or failure takes priority. The green check stays above running work until the pet’s task list shows the completed chat. The row stays clickable for that visit. Reopening the list or restarting the pet does not repeat it, and each new completion can alert again. With Codex selected, Shiba listens for local task changes when the desktop app offers a compatible connection. It also refreshes when Codex writes its task databases or approval hook files. For command approvals when the live connection is unavailable, follow the [optional hook instructions](APPROVAL-HOOKS.md). The pet checks daily. Choose **检查更新** to check now, or **更新到 v…** to install an available release and restart.

With a task source on, open **Preview states** from the tray to try the badges with sample tasks. Choose **Live status** to return to your chats. The task card footer shows the connection and the number of running chats.

To see approvals from an SSH Dev Box even when the desktop stream is unavailable, quit Shiba Peek and run `reg add "HKCU\Software\ShibaPeek\WindowsPreview" /v codexApprovalSshAlias /t REG_SZ /d "my-devbox" /f` with your Codex SSH alias. Reopen the app and choose **Codex**. Shiba reads pending approvals while Codex is connected using Windows OpenSSH and the remote Codex app-server. Click a row to open the remote chat. To turn this off, run `reg delete "HKCU\Software\ShibaPeek\WindowsPreview" /v codexApprovalSshAlias /f` and restart Shiba Peek.

## 中文

完整解压 ZIP，保留随包文件夹，双击 **ShibaPeek.exe**。适用于 Windows 11 和 .NET Framework 4.8。玩球使用 Microsoft Edge WebView2 Runtime。此包未签名。

右键柴犬或点系统托盘的爪印，可选黑柴、赤柴、胡麻柴或白柴，蜜黄色外圈标出当前毛色。大小可调至 100%–200%，玩球时也能当场调。选「找自由」会沿桌面、窗口和屏幕边缘漫游；选「趴下休息」即可停下。「一边儿去」会贴到较近的屏幕边缘。

柴柴醒着趴在桌面时，双击脑袋或贝雷帽就能拍拍它。它会闭眼压低耳朵，甩甩头，再摇尾巴。关掉 Windows 动画效果后，它会短暂闭眼。

选「接球」，按住前爪旁的球拖动，松手即可扔出。选「自己玩球」，狗会用前爪把球拨出去，绕回来再拨，玩一两个来回后趴下。抓住滚动中的球就可以接手投掷。安静趴着时也可能自己玩球或打盹。点睡着的狗可以叫醒它。

开启任务来源后，可在托盘爪印菜单里打开「预览动作」查看示例提醒。选「实时状态」就回到自己的聊天。任务卡底部会显示连接状态和运行中的聊天数。

「任务来源」默认关闭。桌宠每天自动检查新版，也可以点「检查更新」立即查询。有新版时，点带红点的「更新到 v…」即可安装并重启。在「任务来源」一行选择 Codex 或 GHCP（GitHub Copilot） 后，点气泡可以查看任务，点聊天可在对应的桌面应用中打开。GitHub Copilot 显示桌面应用索引的本机会话。选择 Codex 后，柴柴会在桌面应用支持时实时接收本机任务变化，也会在任务记录或审批钩子文件写入时刷新。实时连接不可用时，命令审批提醒请见[可选钩子说明](APPROVAL-HOOKS.md)。

绿色完成提醒按聊天合并。等待回复、批准或查看异常时优先显示数字；有完成提醒时优先显示绿勾。打开任务卡看到「已完成」时，桌宠会自动收起对应的绿勾。该聊天在这次打开的列表中仍可点击；关卡或重启后不会重复提示，下一轮成功还会提醒。

需要远端审批时，退出桌宠，运行 `reg add "HKCU\Software\ShibaPeek\WindowsPreview" /v codexApprovalSshAlias /t REG_SZ /d "my-devbox" /f`，把 my-devbox 换成 Codex 使用的 SSH 别名，再启动桌宠并选择 Codex。Codex 连接这台主机期间，即使桌面实时通道不可用，柴柴也会通过 Windows OpenSSH 和远端 Codex app-server 读取审批。点任务行可回到对应的远端聊天。运行 `reg delete "HKCU\Software\ShibaPeek\WindowsPreview" /v codexApprovalSshAlias /f` 并重启桌宠即可关闭。
