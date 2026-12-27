<p align="center"><img src="docs/icon.png" alt="句光" width="92"></p>

<h1 align="center">句光 · JuGuang</h1>

<p align="center">在 Codex 的长回复里，读到哪儿，亮到哪儿。</p>

<p align="center">
  <a href="https://github.com/yuling-wu/JuGuang/releases/latest/download/JuGuang-1.9-macOS-arm64.zip"><b>下载 Mac 版</b></a> ·
  <a href="https://github.com/yuling-wu/JuGuang/releases/latest">版本与校验文件</a> ·
  <a href="docs/English.md">English</a>
</p>

<p align="center">Apple 芯片 · macOS 14 或更高版本 · 中文界面 · 本地运行</p>

<p align="center"><img src="docs/ruler.png" alt="阅读尺遮暗上下区域，亮带中的文字带有淡黄色高亮" width="500"></p>

读一长段回复时，试试把鼠标停在舒服的位置，用触控板滚动页面。文字进入亮带时渐渐亮起，移出去就恢复原样。喜欢安静一点的画面，也可以只保留亮带。

## 先试这两个快捷键

| 快捷键 | 效果 |
| --- | --- |
| **⌃⌥L** | **纯亮带**。只遮暗上下区域，原文字形、颜色和换行保持不变。 |
| **⌃⌥⇧L** | **高亮阅读尺**。亮带连续跟随鼠标，带内的回复文字加上淡黄色高亮。 |

⌃ 是 Control，⌥ 是 Option，⇧ 是 Shift。按另一个组合直接切换，重复按当前组合关闭。菜单栏可选窄、中、宽三档。

## 安装

1. 从 [Releases](https://github.com/yuling-wu/JuGuang/releases/latest) 下载以 `macOS-arm64.zip` 结尾的文件，解压后把 **句光.app** 拖到「应用程序」，再打开。它常驻屏幕顶部的菜单栏，启动时不会弹出窗口。
2. 切回 **Codex 桌面版**，将鼠标放在回复上，按 **⌃⌥L**。如果系统请求辅助功能权限，请在「系统设置 → 隐私与安全性 → 辅助功能」里允许句光。菜单栏第一行可以查看授权状态。
3. 默认勾选「仅在 Codex 中使用」。切到其他应用会隐藏遮罩并释放快捷键，切回来自动恢复。取消勾选后，其他应用也能用纯亮带。

下载包使用本地临时签名，未经过 Apple 开发者 ID 签名和公证。macOS 可能拦截首次启动。请先核对来源和校验文件，阅读 [Apple 的安全打开说明](https://support.apple.com/zh-cn/102445)，或从下方源码自行构建。如果系统报告恶意软件或文件损坏，请停止安装。

## 想一次只读一句？

### ⌃⌥K · 原页逐句

鼠标所在的整行留亮，正在读的句子额外高亮。可以在菜单里切换大小字、调节背景遮暗程度。无需复制。

<p align="center"><img src="docs/sentence.png" alt="鼠标所在行保持原亮度，当前句加上黄色底色" width="580"></p>

### ⌃⌥J · 浮窗阅读

先复制想读的内容，再按快捷键打开浮窗。用空格或 → 前进，← 回看，Esc 收起。可以只看一句，也可以让前后句以浅色显示。点「大小字」会放大、加粗部分词语的开头。

<p align="center"><img src="docs/reader.png" alt="浮窗的上下文模式和大小字效果" width="570"></p>

## 数据与权限

- 应用本身不联网，不读聊天记录文件，不截图，不保存阅读历史。偏好设置保存在本机。
- 辅助功能权限用于获取 Codex 窗口范围、定位可见回复和读取高亮所需文字。纯亮带只需要窗口范围。可随时从系统设置撤销授权。
- 只有主动使用浮窗粘贴功能或按 ⌃⌥J 才会读取剪贴板。收起浮窗会保留本次内容，点垃圾桶或退出句光即可清除应用内的文本。
- 句光是独立开发的第三方工具，与 OpenAI 无隶属关系。

## 使用边界

连续阅读尺保持原排版。多行段落尾部的高亮长度可能有少许偏差，快速滚动时可能短暂滞后。原页逐句模式会在原段落上临时重排，换行和链接位置可能偏移，点链接或选择文字前建议先关闭。图片、代码块和部分复杂段落可能不会高亮。Codex 更新界面结构后，文字定位可能需要适配。

更新后若系统显示已授权而功能仍不可用，请退出句光，在辅助功能列表中移除旧条目，重新添加当前版本。临时签名随构建变化，更新后可能需要重新授权。

## 从源码构建

在 Apple 芯片 Mac 上安装 Xcode 或带 Swift 编译器的 Command Line Tools，在项目目录中运行以下命令。

```bash
./build.sh test
./build.sh
open dist/句光.app
```

构建不依赖第三方软件包。`./build.sh release` 会运行测试，在 `dist/` 生成 ZIP 和 SHA-256 校验文件。默认使用临时签名。若本机有独立的代码签名身份，可通过环境变量 `SIGN_IDENTITY` 指定。

在下载目录中将 ZIP 与对应的 `.sha256` 文件放在一起，运行下方命令核对文件。

```bash
shasum -a 256 -c JuGuang-1.9-macOS-arm64.zip.sha256
```

[反馈问题](https://github.com/yuling-wu/JuGuang/issues) 时请附上 macOS 版本、所用模式和复现步骤。请勿附带私人对话或密钥。
