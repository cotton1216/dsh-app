# 直连模式（Direct Mode）- 产品需求文档

## Overview
- **Summary**: 在 dsh-go App 中新增一个不依赖任何 dsh 引擎（本机 / 远程）的「直连模式」：App 直接连接用户自定义的大模型 API，提供**聊天（含对话内生图）、实时语音**两项核心能力。本机 / 远程 dsh 模式作为可选项完整保留。
- **Purpose**: 降低使用门槛——用户无需安装 dsh 运行时、无需配置主机即可使用 AI 能力；同时让 iOS / Android 在智能体与语音体验上行为一致（直连模式为 100% Dart 层，消除引擎宿主差异）。
- **Target Users**: 不想安装 / 配置 dsh 本地环境，只想用自有的大模型聊天（含对话内出图）、实时语音的用户；团队已具备大模型与豆包实时语音接口资源。

## Goals
- 用户不安装 dsh 运行时即可与自定义大模型聊天（流式回复、多轮、可切换模型）。
- 用户不安装 dsh 即可在**对话过程中**生成图片：无需独立生图面板，图片直接出现在 assistant 回复里并可保存。
- 提供实时语音能力的框架与配置预留（豆包 Realtime，接口由其他工作树对接，待合并后联调）。
- 直连模式下 iOS / Android 行为完全一致。
- 本机 / 远程 dsh 模式保留，现有行为零回归。

## Non-Goals
- 不在直连模式提供 dsh 引擎专属能力：schedule、plugins、terminal、companion、agents、workspace、files、approvals 等。
- 不整体继承 / 移植任何外部开源 App（已论证为倒退）。
- 不修改 dsh 引擎运行时或 dsh-remote 中继（中继与模型信息由其他工作树负责）。
- 不实现豆包 Realtime 接口的最终对接（其他任务在做）；本任务只搭框架、留配置与抽象，待合并后联调。
- 不为直连模式重做引擎模式已有的消息气泡 / Markdown / 附件等展示组件（复用）。

## Background & Context
- 现有架构：`HostKind` 只有 `local / ssh / relay`，全部连接某个 dsh 主机；`chat_state.dart` 直接调用 `DshClient.prompt()` / `watchSessionControl()`；`media_catalog.dart` 从引擎 `settings/describe` 的插件 `meta` 读取目录。直连模式下没有引擎，这些路径全部不适用。
- 可复用资产：
  - 语音通话已抽象在 `CallConversation` 接口后，`voice_call_page.dart` 不关心消息来源（`app/lib/speech/call/voice_call.dart`、`app/lib/ui/speech/voice_call_page.dart`）。
  - 生图展示复用 `MarkdownBody` 的图片渲染与 `image_actions.dart` 的保存能力；对话内图片直接在气泡中展示。
  - `flutter_webrtc`、`sqlite3`、`flutter_secure_storage` 已在依赖中。
  - 模型目录数据 `runtime/media/dsh-media/data/models.json` 已维护得较全（OpenAI / Gemini / Seedream / 万相 / 硅基），其 `profiles` 已抽象 origin/path/hosts，可作为 App 内置目录源。
- 一致性：引擎模式下 iOS（NodeHost.framework）与 Android（PRoot）宿主本就不同；直连模式全在 Dart 层，天然双端一致。

## Functional Requirements

- **FR-1 直连模式入口与切换**：App 启动 / 根选单提供「直连模式」入口，与「本机」「远程主机」并列。用户可在直连模式与 dsh 模式间切换，切换不丢失各自的会话与配置。
- **FR-2 自定义模型配置**：直连模式下用户可配置一个或多个「供应商」，字段含 `displayName / baseUrl / apiKey / 协议族 / 模型列表`。协议族至少覆盖 OpenAI 兼容（含 DeepSeek / 豆包 / 硅基 / OneAPI 等），后续可扩 Anthropic / Gemini。凭据安全存储。
- **FR-3 直连聊天**：选择供应商与模型后可发送消息，接收流式回复并实时渲染；支持多轮对话；会话历史本地持久化。
- **FR-4 模型切换**：在会话内可切换当前供应商的模型，切换后新消息使用新模型。
- **FR-5 对话内生图（模型原生）**：聊天模型直接在回复中返回图片（OpenAI 兼容 content parts / `images` 字段 / markdown 图片）时，App 原样解析并在 assistant 气泡内渲染，支持点击保存，不依赖引擎插件。
- **FR-6 对话内生图（图像模型）**：供应商可配置可选的「图像模型」（如 gpt-image-1）。配置后两种入口都可用：① 聊天模型输出 `<image prompt="…" />` 指令时，App 用图像模型出图并插入对话；② 直接把图像模型选为当前对话模型，用户消息即绘图提示词。图片随消息本地持久化，保存到相册复用 App 原生能力。
- **FR-7 实时语音框架与配置预留**：提供 Realtime 通话的传输抽象（`RealtimeTransport`）与配置项（豆包 Realtime 的 endpoint / 凭据 / 模型）；UI 上暴露「实时语音」开关与配置入口。具体接口对接待其他工作树合并后联调。
- **FR-8 实时语音回落**：Realtime 不可用（无配置 / 网络 / 接口未就绪）时，自动回落到现有「流式话轮」模式（ASR / TTS 用 key 直连），不崩溃。
- **FR-9 隐藏引擎专属 UI**：直连模式下不渲染审批、工具调用卡片、文件引用、终端、工作区、插件、schedule、companion 等引擎概念的入口与元素。
- **FR-10 引擎模式保留与零回归**：本机 / 远程 dsh 模式的所有现有功能与行为保持不变；现有测试全部通过。

## Non-Functional Requirements
- **NFR-1 双端一致性**：直连模式的聊天、对话内生图、模型配置、会话历史在 iOS 与 Android 上行为一致（同一份 Dart 代码）。
- **NFR-2 零回归**：阶段 0 的接口抽离必须以透传方式实现，引擎模式行为 byte-for-byte 不变；全量现有测试通过。
- **NFR-3 凭据安全**：API key 等敏感凭据存入 `flutter_secure_storage`，不落明文日志。
- **NFR-4 优雅降级**：网络错误 / 凭据失效 / 目录缺失时给出明确提示并降级，不崩溃、不卡死。
- **NFR-5 可自测**：可在 Android 模拟器与 iOS 模拟器上分别跑通直连聊天与对话内生图（实时语音待接口合并）。

## Constraints
- **Technical**: 现有聊天 / 媒体状态层耦合具体类 `DshClient`，需先抽离窄接口 `ChatBackend` 才能让直连实现接入，且不能破坏引擎模式。
- **Dependencies**: `flutter_webrtc`（已在依赖，用于 Realtime 音频）；`sqlite3`（已在依赖，本地会话历史）；`flutter_secure_storage`（已在依赖，凭据存储）。
- **Business**: 实时语音的豆包接口由其他工作树对接，本任务只预留框架与配置，最终联调在合并后进行。
- **Process**: 不在 `dev` 上直接修改；本任务在功能分支 `feat/direct-mode` 的独立 worktree（`/Users/binny/workspace-sdd/dsh/wt-direct-mode`）中开发，自测通过后合回 `dev`。

## Assumptions
- 豆包 Realtime 接口为火山方舟实时语音形态（WebSocket 或 WebRTC），本任务先定义 `RealtimeTransport` 抽象 + mock 实现，具体协议适配待对接时填入。
- 直连模式的会话历史与引擎模式相互独立，不共享。
- 模型目录可复用 `runtime/media/dsh-media/data/models.json` 的数据结构，在 App 侧内置一份（或按其结构生成）。

## Acceptance Criteria

### AC-1: 直连模式入口存在且可切换
- **Type**: `rule`
- **Given**: App 安装后未配置 dsh 运行时
- **When**: 用户在根选单选择「直连模式」
- **Then**: 进入直连模式主界面，不启动、不要求安装 dsh 运行时；且可切回 dsh 模式
- **Pass Condition**: 不安装 dsh 即可进入直连模式并停留；切换双向可用
- **Evidence**: 模拟器操作录屏 / 路由日志

### AC-2: 自定义模型配置可保存且安全
- **Type**: `rule`
- **Given**: 直连模式下进入模型配置
- **When**: 用户填入 baseUrl / apiKey / 协议族 / 模型列表并保存
- **Then**: 配置持久化，重启后仍在；apiKey 不出现于明文日志
- **Pass Condition**: 重启 App 后配置仍可读回；日志中无 apiKey 明文
- **Evidence**: 配置页操作 + 重启验证 + 日志检查

### AC-3: 直连聊天流式回复可用
- **Type**: `rule`
- **Given**: 已配置一个可用的 OpenAI 兼容供应商
- **When**: 用户发送一条消息
- **Then**: 收到流式回复并逐字渲染，支持多轮上下文
- **Pass Condition**: 消息发送成功、回复流式到达并渲染、第二轮对话携带第一轮上下文
- **Evidence**: 模拟器聊天界面录屏 + 网络请求日志

### AC-4: 模型可切换
- **Type**: `rule`
- **Given**: 供应商配置了多个模型
- **When**: 用户在会话内切换模型并发送新消息
- **Then**: 新消息使用所选模型，回复正常
- **Pass Condition**: 切换后新对话使用新模型且无报错
- **Evidence**: 模型切换操作 + 回复验证

### AC-5: 对话内可展示模型返回的图片（不依赖引擎）
- **Type**: `rule`
- **Given**: 直连模式、未安装任何 dsh 引擎，且所用聊天模型支持在回复中返回图片
- **When**: 用户正常发消息
- **Then**: 回复中的图片在 assistant 气泡内直接渲染，且全程无对 dsh 引擎的请求
- **Pass Condition**: 图片在对话中可见，点击可保存；抓包无引擎请求
- **Evidence**: 对话截图 + 网络抓包

### AC-6: 对话内用图像模型出图
- **Type**: `rule`
- **Given**: 已为供应商配置可用的图像模型（如 gpt-image-1）
- **When**: 用户要求画图 / 直接把图像模型选为对话模型后发消息
- **Then**: App 直调图像 API，图片插入当前 assistant 回复并持久化，可保存到相册
- **Pass Condition**: 出图成功并出现在对话中；重启后历史仍带图片
- **Evidence**: 对话录屏 + 重启验证 + 相册验证

### AC-7: 实时语音框架与配置预留就位
- **Type**: `rule`
- **Given**: 直连模式
- **When**: 进入语音通话设置
- **Then**: 存在「实时语音」开关与豆包 Realtime 配置项（endpoint / 凭据 / 模型），且代码层有 `RealtimeTransport` 抽象可被对接填入
- **Pass Condition**: 配置项可见可存；抽象接口存在且有 mock / stub 实现使通话页不崩溃
- **Evidence**: 设置页截图 + 代码接口定义

### AC-8: 实时语音不可用时回落流式话轮
- **Type**: `rule`
- **Given**: 未配置 Realtime 或接口未就绪
- **When**: 用户发起语音通话
- **Then**: 自动使用现有流式话轮模式（ASR/TTS key 直连），通话不崩溃
- **Pass Condition**: 通话正常进行，无崩溃；日志显示回落路径
- **Evidence**: 通话录屏 + 日志

### AC-9: 直连模式隐藏引擎专属 UI
- **Type**: `rule`
- **Given**: 处于直连模式
- **When**: 浏览 App 各页面
- **Then**: 不出现审批、工具卡片、文件引用、终端、工作区、插件、schedule、companion 等入口
- **Pass Condition**: 上述元素在直连模式下不可见
- **Evidence**: 各页面截图巡检

### AC-10: 引擎模式零回归
- **Type**: `rule`
- **Given**: 切回本机 / 远程 dsh 模式
- **When**: 执行现有聊天、生图、语音等操作
- **Then**: 行为与变更前完全一致；全量现有测试通过
- **Pass Condition**: `flutter test` 全绿；关键功能手动回归无差异
- **Evidence**: 测试输出 + 回归操作记录

### AC-11: 双端一致性
- **Type**: `rubric`
- **Dimension**: iOS 与 Android 在直连模式下的行为一致程度
- **Scale**: 1-5
- **Anchors**: 1 = 双端行为明显不一致或一端不可用；3 = 核心功能两端可用但细节有差异；5 = 聊天、生图、配置、语音回落双端完全一致
- **Pass Threshold**: >= 4
- **Evidence**: Android 模拟器与 iOS 模拟器分别操作的对比记录

### AC-12: 架构解耦干净度
- **Type**: `rubric`
- **Dimension**: 直连模式与引擎模式的隔离程度、对现有代码的侵入
- **Scale**: 1-5
- **Anchors**: 1 = 大量改动现有引擎路径、高回归风险；3 = 有改动但有测试守护；5 = 通过窄接口透传接入，引擎路径零改动、直连为纯新增
- **Pass Threshold**: >= 4
- **Evidence**: 代码 diff 审查 + 测试通过情况

## Open Questions
- [ ] 豆包 Realtime 接口的具体协议形态（WebSocket 还是 WebRTC）、鉴权方式？→ 本任务先按抽象 + stub 预留，待其他工作树提供后填入。
- [ ] 直连模式是否需要支持多供应商并存与切换，还是单供应商？→ 默认支持配置多个、当前激活一个。
- [ ] 直连会话历史是否需要导出 / 同步？→ 本期不做，仅本地持久化。
