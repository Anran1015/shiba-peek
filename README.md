# Shiba Peek

**English** · [简体中文](README.zh-CN.md)

A little Shiba Inu in a painter’s beret lives at the edge of your screen. Hover to see it peek out, or click to bring it onto your desktop.

[Try fetch in your browser](https://anran1015.github.io/shiba-peek/) · [Download for Mac](https://github.com/Anran1015/shiba-peek/releases/latest/download/Shiba-Peek-Mac.zip) · [Download the Windows preview](https://github.com/Anran1015/shiba-peek/releases/latest/download/Shiba-Peek-Windows-0.1.0-preview.zip)

## Pick your Shiba

Choose **black and tan, golden, or white**. Right-click your Shiba to switch coats or adjust its size.

![Three Shibas in brown berets, from left to right: black and tan, golden, and white](assets/readme/coats.png)

## Five things your Shiba can do

These demos show the **macOS 0.7.3 preview** on an illustrated desktop. The public Mac download is **0.6.1**, with edge peeking, desktop resting, and Codex status. Napping, desktop fetch, and Wandering are shown here from the newer preview.

**Peek.** Your Shiba rests at the screen edge. Hover over its face to see it blink and peek a little farther out.

![The Shiba peeks out from the edge and blinks](assets/readme/peek.gif)

**Rest on the desktop.** Click the dog and it settles beside your work. Its tail wags and its eyes follow your cursor.

![The Shiba lies down and gently wags its curled tail](assets/readme/desktop.gif)

**Take a nap.** After three quiet minutes on the desktop, your Shiba tilts its head and closes its eyes. You can also start a nap from its menu. Click the dog to wake it.

![The Shiba tilts its head, closes its eyes, and falls asleep](assets/readme/sleep.gif)

**Play fetch.** Drag the ball from the dog’s paws and release it where you want it to land. Your Shiba chases it, picks it up, and brings it back. You can keep using your other apps while it plays.

![The Shiba chases a ball across the desktop and carries it back](assets/readme/fetch.gif)

**Wandering.** Your Shiba walks straight ahead. When it meets an exposed app window, it can climb up one side, cross the top, and climb down the other. It also walks around the edges of your screen. Drag it to a new spot and it keeps going. The replay is sped up.

![The Shiba climbs across an app window and continues around the screen edges](assets/readme/wandering.gif)

## Optional Codex status

The Mac preview starts as a standalone pet. To see work updates, right-click your Shiba or open the paw menu and turn on Codex task status.

- A number bubble shows how many chats need a reply, approval, or review.
- A green check appears when a task finishes and is waiting for you to view it.
- Click the bubble to see the task list, then select a chat to open it in Codex.

Task status is read locally on your Mac. For command approval alerts, see the [optional hook instructions](mac/README.md).

## Install or build

**Mac 0.6.1** runs on Apple Silicon with macOS 14 or later. Unzip the download, move **Shiba Peek.app** to Applications, and open it. This build uses a local signature and has not been notarized by Apple. [Apple’s opening instructions](https://support.apple.com/en-us/102445)

**Windows 0.1.0 preview** targets Windows 11 and the primary display. Extract the entire ZIP and open **ShibaPeek.exe**, keeping the **Heads** folder beside it. The preview is unsigned. Interaction on a physical Windows machine is still unverified.

To build from source, follow the [Mac guide](mac/README.md) or open the [Windows Visual Studio project](windows/Source/ShibaPeek.csproj). Third-party licenses are in the [Mac notices](mac/Notices) and [Windows notices](windows/Notices).
