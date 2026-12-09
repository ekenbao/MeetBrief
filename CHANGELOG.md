# 更新日志 (Changelog)

本项目遵循[语义化版本规范](https://semver.org/lang/zh-CN/)。

## [1.1.0] - 2026-12-09

### 新增
- **实时语音识别单会话架构与自动重采样**：新增 `SpeechAudioFeeder`，使用 `AVAudioConverter` 将系统音频（48kHz 双声道）与麦克风输入统一实时重采样为 `16kHz / 单声道 / Int16` 原生识别格式。
- **60fps 流体声波示波器**：在录音主界面与音频监测视图中，改用 `TimelineView` + `Canvas` 绘制三层叠加流体正弦声波（支持 Hann 窗边缘平滑衰减），替代原有的多柱状条。

### 优化
- **消除录音期间界面卡顿**：引入非 `@Published`、线程锁保护的 `AudioMeterModel`，由音频回调线程直接更新电平数据，移除 50Hz 主线程高频状态广播与不必要的整窗重绘；VU 表同步优化为 10Hz 局部刷新。
- **App 图标视觉居中**：调整 `generate_icon.swift` 中卡片图形的垂直偏移量并重新生成 `AppIcon.icns`，修正图标在 Dock 与弹框中视觉偏上的问题。
- **版本信息升级**：同步更新应用版本号至 `1.1.0`（Build `11`）及打包产物名称 `MeetBrief-1.1.0-macOS-arm64.zip`。

### 修复
- **修复 Teams / 播客等系统音频无法触发转写的问题**：为 `SCStream` 补充 `.screen` 流输出与错误代理，并解决同时开启双路 `SFSpeechRecognizer` 任务触发 macOS `kAFAssistantErrorDomain` 错误 `#209` 的并发冲突——改为单活跃识别任务配合 `180ms` 重启缓冲，同时保留基于 RMS 音量的 `[对方]` / `[我]` 说话人切换标记、120 字符自动断句与实时错误提示。
- **修复未实际录音时退出误弹窗的问题**：准确区分模拟测试与真实录音会话，清理空录音文件，仅在存在有效录音时长与音频数据时触发「未保存会议」退出确认，并在清空转写记录时同步重置录音状态。

## [1.0.0] - 2026-12-08

### 新增
- 首个开源版本发布，支持原生 macOS SwiftUI 界面（macOS 14+ / Apple Silicon `arm64`）。
- 支持系统音频（ScreenCaptureKit）与麦克风双路采集、本地实时语音转写与模拟会议测试。
- 支持会议纪要生成、待办拆解、项目记忆沉淀，以及小米 MiMo / Google Gemini / OpenAI 兼容接口接入与内置演示模式。
- 提供无 Xcode 依赖的 `build.sh` 与 `package.sh` 一键构建打包脚本。
