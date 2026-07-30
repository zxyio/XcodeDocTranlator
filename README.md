# Xcode 文档翻译器

一个不修改 Xcode 本体的 macOS 菜单栏工具。它读取当前 Xcode Developer Documentation 页面，调用 macOS 系统端侧翻译生成所选语言的译文，并保留原文的标题层级、段落、列表、表格、链接、图片和代码样式。
## 预览
<img width="2560" height="1440" alt="截屏2026-07-30 13 33 43" src="https://github.com/user-attachments/assets/fa908a0d-926b-4bcb-b028-a00a0ceaa7b6" />

## 使用

要求 macOS 15 或更高版本；推荐 macOS 26.4 或更高版本以获得 API 名称保护。

1. 在此目录执行 `./scripts/build-app.sh`。
2. 双击 `dist/Xcode 文档翻译器.app`。
3. 首次使用时，在“系统设置 → 隐私与安全性 → 辅助功能”中允许该应用。
4. 在 Xcode 中选择“Help → Developer Documentation”，打开文档页面并点击正文。
5. 按 `⌥⌘T`，等待悬浮窗口显示中文。

首次翻译时，macOS 可能提示下载英语和简体中文翻译语言包。翻译在设备端完成，不依赖第三方翻译服务。

## 工作方式

- 优先读取 Xcode 提供的富文本 HTML，仅替换其中可翻译的正文文本节点。
- 如果当前 Xcode 版本不提供 HTML，则从辅助功能结构树重建标题、段落、提示框和链接。
- 某些页面会短暂使用“全选并复制”的兼容模式；原剪贴板内容会自动完整恢复。
- 文档批量翻译时会跳过 HTML 标签、代码块、行内代码、URL 和常见开发者标识符。
- macOS 26.4 及以上优先使用高保真翻译，并按 Apple 平台开发语境统一 API、框架、视图、绑定、闭包、代理、辅助功能和实时活动等术语。
- 中文结果使用富文档视图展示，链接仍可点击，图片按原资源地址自适应显示。
- 显示主题匹配 Xcode DocC 深色文档：保留标题字号层级、蓝色渐变头部、正文灰阶、链接色、代码块与卡片样式。
- 最近 60 个页面的译文会缓存到本机，重复打开时立即显示。
- 目标语言列表来自系统 Translation 框架，并会检查英语到目标语言的配对是否可用；不同语言的译文独立缓存。

## 开发

```shell
swift test
./scripts/build-app.sh
```

源码采用 Swift、SwiftUI、AppKit、Accessibility 和系统 Translation 框架，不修改或重新签名 Xcode。
