# Shiba Peek

**English** · [简体中文](README.zh-CN.md)

A Shiba Inu lives at the edge of your screen. Hover and it peeks out. Click and it settles on your desktop.

[Meet the Shiba in your browser](https://anran1015.github.io/shiba-peek/) · [Play fetch directly](https://anran1015.github.io/shiba-peek/games/fetch.html) · [Download for Mac](https://github.com/Anran1015/shiba-peek/releases/latest/download/Shiba-Peek-Mac.zip) · [Download for Windows](https://github.com/Anran1015/shiba-peek/releases/latest/download/Shiba-Peek-Windows.zip)

Release **v0.7.13** includes **Mac 0.7.13** and **Windows 0.1.9**. [Release notes and checksums](https://github.com/Anran1015/shiba-peek/releases/tag/v0.7.13) <!-- published-release -->

## Optional usage statistics

Mac and Windows users can opt in from the pet menu. The local dashboard shows daily running and interacting installations, feature use, and coat and size preferences by platform. [Open the dashboard and configure the collector](telemetry/README.md)

## Pick your Shiba

Choose **black and tan, red, or white**. Right-click your Shiba to switch coats or adjust its size. Move the pointer back and forth over a resting Shiba and it tilts its head to the right, holds for two seconds, then straightens up.

In local Mac and Windows builds, double-click the head or beret while your Shiba is lying awake. It closes its eyes, folds its ears, shakes its head, then wags its tail. With reduced motion enabled, it briefly closes its eyes.

![Black and tan, red, and white Shibas lying down](assets/readme/resting-coats.png)

In local Mac and Windows builds, menus follow your system language. Right-click the Shiba and open **Language / 语言** to choose **English**, **简体中文**, or the system language. Your choice is saved. To override it for one launch, quit the pet and start the executable with `--lang en` or `--lang zh`.

## Play with the ball

**Fetch · Mac, Windows and browser.** Drag the ball from beside the Shiba’s front paws and release to throw. Its head follows your aim. It follows at a brisk walk, picks it up, turns and carries it back to its paws. On either desktop, choose **接球** to play right on your desktop.

**Solo play · Mac, Windows and browser.** Choose **自己玩球** in the desktop pet’s right-click menu or in the browser playground. The Shiba taps the ball with a front paw, circles around it and taps it back. After one or two rounds it lies down again. To join in, grab the rolling ball, drag and release in the same gesture to switch to fetch.

![Three frames from solo play: the Shiba taps the ball, follows it and taps it back from the other side](assets/readme/solo-paw-taps.png)

A Shiba resting on the desktop may start the same game on its own after two to three quiet minutes. On either desktop, right-click during either game to change its coat or size immediately.

## Your Shiba at a glance

These six animations show the Mac pet on an illustrated desktop.

<table>
  <tr>
    <td width="33%" valign="top"><a href="assets/readme/peek.gif"><img src="assets/readme/peek.gif" width="240" alt="Peek animated preview"></a><br><strong>Peek</strong><br>Hover to peek out and blink.</td>
    <td width="33%" valign="top"><a href="assets/readme/desktop.gif"><img src="assets/readme/desktop.gif" width="240" alt="A resting Shiba gives its curled tail a quick wag"></a><br><strong>Rest on the desktop</strong><br>An occasional blink and tail wag while awake. The Shiba also blinks as it walks.</td>
    <td width="33%" valign="top"><a href="assets/readme/sleep.gif"><img src="assets/readme/sleep.gif" width="240" alt="Take a nap animated preview"></a><br><strong>Take a nap</strong><br>Small Zs rise and fade. Click the Shiba to wake it up.</td>
  </tr>
  <tr>
    <td width="33%" valign="top"><a href="assets/readme/fetch.gif"><img src="assets/readme/fetch.gif" width="240" alt="Shiba tracks the throw, picks up the ball and returns it beside its paws"></a><br><strong>Play fetch</strong><br>Drag and release the ball for the Shiba to bring back.</td>
    <td width="33%" valign="top"><a href="assets/readme/wandering.gif"><img src="assets/readme/wandering.gif" width="240" alt="Wandering animated preview"></a><br><strong>Wandering</strong><br>Explore windows and screen edges.</td>
    <td width="33%" valign="top"><a href="assets/readme/tasks.gif"><img src="assets/readme/tasks.gif" width="240" alt="Codex task status animated preview"></a><br><strong>Codex task status</strong><br>See replies, approvals, and finished tasks.</td>
  </tr>
</table>

Click any animation to view it full size. The Wandering clip is sped up. The task list uses sample data.

On Mac or Windows, choose **一边儿去** to dock at the nearer edge of the screen, left or right. With task status on, hover over the docked Shiba to peek at your task card. Click outside to close it.

## Get release updates

Choose **Watch → Custom → Releases** on GitHub, or subscribe to [commits on main](https://github.com/Anran1015/shiba-peek/commits/main.atom) in a feed reader. In builds with in-app updates, the pet checks daily. Choose **检查更新** (Check for updates) at any time. When a release is available, a red dot appears beside **更新到 v…** (Update to v…). Click it to download, verify and install the update. The pet restarts with your settings.

## Optional task status

Both apps start as standalone pets. To see work updates, right-click your Shiba or open the paw menu and choose **Codex** or **GHCP** (GitHub Copilot) in the **Source** row. Copilot tracks **This computer** sessions in the standalone GitHub Copilot desktop app. Each source keeps its own unread completions.

- A number bubble shows how many chats need a reply, approval, or review.
- A green check means a chat finished, even while others are running. Opening the task card clears the check and keeps the result visible for that visit. Three dots return if other work is still in progress.
- Click the bubble to see the task list. Select a chat to open it in the chosen app, or click outside the card to close it.

Task status is read on your computer. Optional Codex command approval alerts are described in the [Mac guide](mac/README.md) and [Windows guide](windows/README.md).

## Install or build

**Mac** runs on Apple Silicon with macOS 14 or later. Unzip the download, move **Shiba Peek.app** to Applications, and open it. This build uses a local signature and has not been notarized by Apple. [Apple’s opening instructions](https://support.apple.com/en-us/102445) If macOS displays “Apple could not verify,” check the ZIP against the release's **SHA256SUMS.txt**. If you trust the download, open **System Settings → Privacy & Security → Open Anyway**.

**Windows** runs on Windows 11 with .NET Framework 4.8. Extract the whole ZIP and open **ShibaPeek.exe**. Keep the included folders beside the executable. Ball games use the [Microsoft Edge WebView2 Runtime](https://developer.microsoft.com/microsoft-edge/webview2/), included on Windows 11. The Windows package is unsigned.

### Run from source

Clone the repository once. For an existing checkout, run `git pull --ff-only` and rebuild.

```sh
git clone https://github.com/Anran1015/shiba-peek.git
cd shiba-peek
```

On an Apple Silicon Mac with Swift 6, Xcode Command Line Tools and Python 3, run these commands from the repository root.

```sh
python3 mac/tools/build.py --output mac/.build/app
open "mac/.build/app/Shiba Peek.app"
```

On Windows, open the [Visual Studio project](windows/Source/ShibaPeek.csproj) with the .NET desktop development workload and .NET Framework 4.8 targeting pack installed, then build and run it. The [Mac guide](mac/README.md) and [Windows guide](windows/README.md) cover optional task integration. Third-party licenses are in the [Mac notices](mac/Notices) and [Windows notices](windows/Notices).

### Sync the browser showcase

Run `python tools/sync_site.py` from the repository root with Pillow 11.3.0 installed. The script exports the pet artwork and copies the native fetch game and its desktop adapter into `docs/games/`. It reads the published versions from this README. After a release, use `python tools/sync_site.py --release-tag TAG` with the release tag available locally.
