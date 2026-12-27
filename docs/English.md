# JuGuang · 句光

[Download for Apple silicon](https://github.com/yuling-wu/JuGuang/releases/latest) · [中文说明](../README.md)

JuGuang is a macOS menu bar app for reading long replies in the Codex desktop app. The interface is in Chinese. It requires macOS 14 or later on Apple silicon.

![Reading ruler with gentle text highlighting](ruler.png)

| Shortcut | Mode |
| --- | --- |
| Control + Option + L | A clear strip follows the pointer. Content above and below it is dimmed. |
| Control + Option + Shift + L | Add a yellow highlight to reply text inside the strip. |
| Control + Option + K | Focus on a sentence in place, with optional word emphasis. |
| Control + Option + J | Read copied text in a floating window. Use Space to advance and the left arrow to go back. |

Unzip the release and move 句光.app to Applications. The app uses an ad hoc signature and has no Apple notarization. Check the download and its SHA-256 file before proceeding. If macOS blocks the app, consult [Apple’s guidance](https://support.apple.com/en-us/102445) or build from source. With Xcode or Command Line Tools installed, run `./build.sh test` and `./build.sh` in the project root, then open `dist/句光.app`.

Launch the app, return to Codex and press Control + Option + L. Grant Accessibility access in System Settings if prompted. The default mode limits shortcuts and overlays to Codex. Uncheck **仅在 Codex 中使用** in the menu bar to use the plain ruler in other apps. Press a mode’s shortcut again to switch it off.

Text stays on your Mac. The app does not make network calls, take screenshots or read chat files. It uses Accessibility to locate the active Codex window and visible text. The floating reader only accesses the clipboard when you request a paste. In-place sentence mode may change line wrapping. Highlighting can lag during fast scrolling, and some complex blocks may be skipped. Upgrading the ad hoc build may require a fresh Accessibility grant.

JuGuang is an independent project and is not affiliated with OpenAI.
