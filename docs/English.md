# JuGuang · 句光

[Download for Apple silicon](https://github.com/yuling-wu/JuGuang/releases/latest) · [中文说明](../README.md)

JuGuang is a macOS menu bar app for reading Codex replies and navigating long conversations. The interface is in Chinese. It requires macOS 14 or later on Apple silicon.

![Knowledge canvas with an example conversation](canvas.png)

Press **Control + Option + B** in Codex to open the floating canvas. Select a node to read the original exchange. Use Command + F to search, drag to pan, and pinch to zoom. Preview the excerpt before inserting your follow-up. Insertion is experimental. Use Copy if the composer is unavailable or already contains a draft.

Keep the canvas open while switching chats. JuGuang 2.0.5 reads the last saved local thread ID. With Accessibility enabled, it checks the focused page title and resolves duplicate titles by matching text in the main conversation against recent questions and final answers. Look for the final six characters of the matched ID. If evidence is missing or conflicting, or more than 12 unarchived conversations have the same name, sync pauses and retries. Without Accessibility the saved ID can lag behind. Incoming questions delivered through Codex’s conversation interface appear as separate turns labeled 转入问题.

| Shortcut | Mode |
| --- | --- |
| Control + Option + B | Open the knowledge canvas. Select a node, enter a question, then preview or insert a draft in the main Codex conversation. |
| Control + Option + L | A clear strip follows the pointer. Content above and below it is dimmed. |
| Control + Option + Shift + L | Add a yellow highlight to reply text inside the strip. |
| Control + Option + K | Focus on a sentence in place, with optional word emphasis. |
| Control + Option + J | Read copied text in a floating window. Use Space to advance and the left arrow to go back. |

![Reading ruler with gentle text highlighting](ruler.png)

Unzip the release and move 句光.app to Applications. The app uses an ad hoc signature and has no Apple notarization. Check the download and its SHA-256 file before proceeding. If macOS blocks the app, consult [Apple’s guidance](https://support.apple.com/en-us/102445) or build from source. With Xcode or Command Line Tools installed, run `./build.sh test` and `./build.sh` in the project root, then open `dist/句光.app`.

Launch the app, return to Codex and press Control + Option + L. Grant Accessibility access in System Settings if prompted. The default mode limits shortcuts and overlays to Codex. Uncheck **仅在 Codex 中使用** in the menu bar to use the plain ruler in other apps. Press a mode’s shortcut again to switch it off.

The app does not make network calls or take screenshots. While open, the canvas reads the last local desktop route, thread title, user messages and final replies from Codex’s SQLite databases. For duplicate titles, the app can also check the last 1.5 MiB of each candidate file under `~/.codex/sessions/` when the local index is incomplete. Only user questions and final answers are used for matching. No excerpts are saved or uploaded. Local keyword grouping can misclassify topics. Side conversations, cloud histories and unsaved replies are unsupported. Check the displayed title when using multiple windows. Explicit copy writes the excerpt and question to the clipboard. Insertion checks the active thread and empty composer using Accessibility. Review and send the draft yourself in Codex. Closing the canvas discards its drafts. In-place sentence mode may change line wrapping. Upgrading the ad hoc build may require a fresh Accessibility grant.

JuGuang is an independent project and is not affiliated with OpenAI.
