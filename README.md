# Shiba Peek

**English** · [简体中文](README.zh-CN.md)

A little Shiba Inu in a painter’s beret lives at the edge of your screen. Hover to see it peek out, or click to bring it onto your desktop. When its tail is in view, it gives an occasional wag and settles when the Shiba falls asleep.

[Try fetch in your browser](https://anran1015.github.io/shiba-peek/) · [Download for Mac](https://github.com/Anran1015/shiba-peek/releases/latest/download/Shiba-Peek-Mac.zip) · [Download for Windows](https://github.com/Anran1015/shiba-peek/releases/latest/download/Shiba-Peek-Windows.zip)

To hear about new versions, choose **Watch → Custom → Releases** at the top of this repository. If you build from source, you can also follow [every commit on main](https://github.com/Anran1015/shiba-peek/commits/main.atom) in a feed reader.

You can also turn on **提醒我有新版本** (new version alerts) in the pet’s menu. Shiba Peek checks for a new release when you turn this on, then once a day while it is running. Click the reminder to open the release on GitHub.

## Pick your Shiba

Choose **black and tan, red, or white**. Right-click your Shiba to switch coats or adjust its size.

![Three Shibas in brown berets, from left to right: black and tan, red, and white](assets/readme/coats.png)

## Your Shiba at a glance

These six animations show the Mac pet on an illustrated desktop.

<table>
  <tr>
    <td width="33%" valign="top"><a href="assets/readme/peek.gif"><img src="assets/readme/peek.gif" width="240" alt="Peek animated preview"></a><br><strong>Peek</strong><br>Hover to peek out and blink.</td>
    <td width="33%" valign="top"><a href="assets/readme/desktop.gif"><img src="assets/readme/desktop.gif" width="240" alt="Rest on the desktop animated preview"></a><br><strong>Rest on the desktop</strong><br>Click to settle down beside your work.</td>
    <td width="33%" valign="top"><a href="assets/readme/sleep.gif"><img src="assets/readme/sleep.gif" width="240" alt="Take a nap animated preview"></a><br><strong>Take a nap</strong><br>Small Zs rise and fade. Click the Shiba to wake it up.</td>
  </tr>
  <tr>
    <td width="33%" valign="top"><a href="assets/readme/fetch.gif"><img src="assets/readme/fetch.gif" width="240" alt="Shiba tracks the throw, picks up the ball and returns it beside its paws"></a><br><strong>Play fetch</strong><br>Local Mac build: aim, throw, and watch the Shiba bring the ball back to its paws.</td>
    <td width="33%" valign="top"><a href="assets/readme/wandering.gif"><img src="assets/readme/wandering.gif" width="240" alt="Wandering animated preview"></a><br><strong>Wandering</strong><br>Explore windows and screen edges.</td>
    <td width="33%" valign="top"><a href="assets/readme/tasks.gif"><img src="assets/readme/tasks.gif" width="240" alt="Codex task status animated preview"></a><br><strong>Codex task status</strong><br>See replies, approvals, and finished tasks.</td>
  </tr>
</table>

Click any animation to view it full size. The Wandering clip is sped up. The task list uses sample data.

## Optional Codex status

The Mac app starts as a standalone pet. To see work updates, right-click your Shiba or open the paw menu and turn on Codex task status.

- A number bubble shows how many chats need a reply, approval, or review.
- Three dots mean at least one chat is still running. Once all work has stopped, a green check means there is a completed result to read.
- Click the bubble to see the task list, then select a chat to open it in Codex.

Task status is read locally on your Mac. For command approval alerts, see the [optional hook instructions](mac/README.md).

## Install or build

**Mac** runs on Apple Silicon with macOS 14 or later. Unzip the download, move **Shiba Peek.app** to Applications, and open it. This build uses a local signature and has not been notarized by Apple. [Apple’s opening instructions](https://support.apple.com/en-us/102445) If macOS displays “Apple could not verify,” check the ZIP against the release's **SHA256SUMS.txt**. If you trust the download, open **System Settings → Privacy & Security → Open Anyway**.

**Windows** targets Windows 11 and the primary display. Extract the entire ZIP and open **ShibaPeek.exe**, keeping the **Heads** folder beside it. The Windows package is unsigned. Interaction on a physical Windows machine is still unverified.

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

On Windows, open the [Visual Studio project](windows/Source/ShibaPeek.csproj) with the .NET desktop development workload and .NET Framework 4.8 targeting pack installed, then build and run it. The [Mac guide](mac/README.md) covers optional task integration. Third-party licenses are in the [Mac notices](mac/Notices) and [Windows notices](windows/Notices).
