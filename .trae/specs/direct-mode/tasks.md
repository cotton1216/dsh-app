# 直连模式（Direct Mode）- 实施计划

工作树：`/Users/binny/workspace-sdd/dsh/wt-direct-mode` · 分支：`feat/direct-mode`（基于 `dev`）

> 架构修订（实施期确认）：原计划 Phase 0「把 chat_state.dart 迁移到 ChatBackend 窄接口」风险过高——chat_state 约 2500 行深度耦合 DshClient.mux / prompt / history 等 ~15 个 API。改为**新建自包含 `app/lib/direct/` 模块**，复用底层纯展示组件（Composer / MarkdownBody / UserBubble / BotTranscript / CallConversation 接口），不改动引擎聊天路径。此修订更满足 AC-10（零回归，构造性保证）与 AC-12（隔离干净），验收标准不变。

## 阶段 0：基础设施 — 模式入口 + 直连模块骨架（零回归）

## Task 1: 新增 AppMode.direct 与模式选单入口
- **Status**: `completed`
- **Priority**: high
- **Depends On**: None
- **Description**:
  - `app/lib/state/app_mode_state.dart` 的 `AppMode` 枚举新增 `direct`。
  - `app/lib/ui/modes/mode_switch.dart` 所有 switch（`appModePage` / `feelAppMode` / `appModeLabel` / `appModeIcon` / `subtitle` / `appModeShortLabel`）补齐 `direct` 分支。
  - 新增双语 l10n 文案（`app/lib/l10n/parts/modes_{zh,en}.arb` 中英文同步，再跑 `python3 app/tool/l10n_merge.py`）。
  - 新建占位 `DirectHomePage`（`app/lib/ui/direct/direct_home_page.dart`），使 `appModePage(direct)` 可返回且不崩溃。
  - 引擎模式现有 switch 行为不变。
- **Acceptance Criteria Addressed**: AC-1, AC-10, AC-12
- **Test Requirements**:
  - `rule` TR-1.1: `flutter analyze` 无新增错误；`AppMode.values` 含 `direct` 且所有 switch 穷尽。证据：`flutter analyze` 输出。
  - `rule` TR-1.2: 模式选单出现「直连模式」入口，点击进入 DirectHomePage 不崩溃；引擎模式入口仍在且可用。证据：操作记录 / 截图。
- **Completion Evidence**:
  - TR-1.1 ✅: `cd app && flutter analyze` → `No issues found! (ran in 28.7s)`，与基线一致零新增。`AppMode` 枚举含 `direct`；`mode_switch.dart` 6 处 switch 均补齐 direct 分支（appModePage/feelAppMode/appModeLabel/appModeIcon/subtitle/appModeShortLabel）。l10n 合并成功（`81 parts, 9259 keys` → `gen-l10n`）。
  - TR-1.2: 入口接线代码就位（`appModePage` 返回 `DirectHomePage`，`ModeSheet` 遍历 `AppMode.values` 自动列出）。运行时验证（选单出现「直连」、点击不崩溃）并入阶段 1 模拟器自测（Task 8）一并取证，避免重复启动模拟器。
- **Notes**: 本任务只搭骨架与入口，DirectHomePage 为占位页。

## Task 2: 阶段 0 回归守护
- **Status**: `pending`
- **Priority**: high
- **Depends On**: Task 1
- **Description**:
  - 确认 `flutter analyze` 与基线一致无新增问题；引擎模式（本机/远程）聊天、生图、语音入口行为不变。
- **Acceptance Criteria Addressed**: AC-10
- **Test Requirements**:
  - `rule` TR-2.1: `flutter analyze` 输出 `No issues found`（或与基线相同）。证据：日志。
  - `rule` TR-2.2: 引擎模式切换/聊天入口不回归。证据：操作记录。

## 阶段 1：直连聊天 + 模型配置 + 本地历史

## Task 3: 自定义模型配置存储（安全）
- **Status**: `completed`
- **Completion Evidence**:
  - TR-3.1 ✅: `DSH_TEST_FONT_DIR=/tmp/dsh_test_fonts flutter test test/direct/direct_models_test.dart` → 5/5 All tests passed（upsert 持久化恢复、跨容器重启、update/remove/setActive、损坏降级）。
  - TR-3.2 ✅: 单测「apiKey 不落入 SharedPreferences 明文」通过——`toJson()` 不含 apiKey，仅写入 `AppSecureStorage`（key=`direct.apikey.<id>`）；代码中无 debugPrint apiKey。
  - 修复了初始 `_load()` 与 mutation 的竞态（`_ready` Completer，写操作先 await 初始加载）。
  - `flutter analyze` → No issues found.
  - 环境解阻：镜像了其他工作树缓存的 sqlite3 dylib 到本工作树 `.dart_tool/hooks_runner/shared/sqlite3/build/`（沙箱无网络无法下载）；测试字体用本地 Hiragino Sans GB.ttc 替代并通过 `DSH_TEST_FONT_DIR` 指定（CI 用真 Noto CJK）。均不修改仓库文件。
- **Priority**: high
- **Depends On**: Task 1
- **Description**:
  - 新建 `app/lib/direct/direct_models.dart`：`DirectProvider` 数据类（`id / displayName / baseUrl / apiKey / protocol / models`）与 `directProvidersProvider`（Notifier + 持久化）。
  - apiKey 存 `flutter_secure_storage`，其余存 `shared_preferences`；apiKey 不落明文日志。
  - `directActiveProviderIdProvider` 当前激活供应商。
- **Acceptance Criteria Addressed**: AC-2
- **Test Requirements**:
  - `rule` TR-3.1: 存取单测通过（增删改查、持久化）。证据：`flutter test`。
  - `rule` TR-3.2: 日志中无 apiKey 明文（代码审查 + 日志 grep）。证据：审查记录。

## Task 4: 模型配置页 UI
- **Status**: `pending`
- **Priority**: high
- **Depends On**: Task 3
- **Description**:
  - 新建 `app/lib/ui/direct/direct_model_settings_page.dart`：供应商增删改、协议族选择（首版 OpenAI 兼容）、模型列表（内置热门模型表 + 可选拉取 `/models`）、激活切换。
  - 从 DirectHomePage 进入。
- **Acceptance Criteria Addressed**: AC-2
- **Test Requirements**:
  - `rule` TR-4.1: 保存后重启 App 配置仍可读回。证据：重启验证。
  - `rule` TR-4.2: 删除 / 切换激活供应商生效。证据：操作验证。

## Task 5: 直连聊天状态与流式实现（OpenAI 兼容）
- **Status**: `pending`
- **Priority**: high
- **Depends On**: Task 3
- **Description**:
  - 新建 `app/lib/direct/direct_chat.dart`：`DirectChat` 控制器（消息列表、`send` 返回回复流、`cancel`、模型切换）。
  - 直连供应商 `/chat/completions`（SSE 流式），逐 token 产出；多轮上下文本地拼接。
  - 网络错误 / 401 抛出可识别错误。
- **Acceptance Criteria Addressed**: AC-3, AC-4
- **Test Requirements**:
  - `rule` TR-5.1: 用 mock HTTP 验证流式回复逐 token 到达。证据：单测。
  - `rule` TR-5.2: 切换模型后请求体携带新模型。证据：单测断言。
  - `rule` TR-5.3: 无网络 / 401 返回明确错误不崩溃。证据：单测。

## Task 6: 直连聊天页（复用展示组件）
- **Status**: `pending`
- **Priority**: high
- **Depends On**: Task 5
- **Description**:
  - 新建 `app/lib/ui/direct/direct_chat_page.dart`：复用 `Composer`、`MarkdownBody`、`UserBubble`、`BotTranscript`（或自建行渲染），展示消息列表与流式回复、发送/停止、模型切换入口。
  - 从 DirectHomePage 进入。
- **Acceptance Criteria Addressed**: AC-3, AC-4, AC-9
- **Test Requirements**:
  - `rule` TR-6.1: 发送消息后流式渲染回复；多轮上下文生效。证据：录屏 / 集成测。
  - `rule` TR-6.2: 页面不出现审批 / 工具卡 / 终端等引擎元素。证据：截图。

## Task 7: 本地会话历史持久化
- **Status**: `pending`
- **Priority**: high
- **Depends On**: Task 5
- **Description**:
  - 新建 `app/lib/direct/direct_storage.dart`：用 `sqlite3`（已有依赖）建独立库存会话与消息；与引擎历史隔离。
  - 会话列表接入 DirectHomePage，历史读取接入聊天页。
- **Acceptance Criteria Addressed**: AC-3
- **Test Requirements**:
  - `rule` TR-7.1: 发消息后重启 App，会话与消息仍在。证据：重启验证。
  - `rule` TR-7.2: 直连历史与引擎历史互不可见。证据：单测 / 操作。

## Task 8: 阶段 1 模拟器自测（聊天 + 模型切换）
- **Status**: `pending`
- **Priority**: high
- **Depends On**: Task 4, Task 6, Task 7
- **Description**:
  - Android 模拟器与 iOS 模拟器各跑：配置供应商 → 聊天（多轮流式）→ 切模型 → 重启验证历史。
- **Acceptance Criteria Addressed**: AC-3, AC-4, AC-11
- **Test Requirements**:
  - `rule` TR-8.1: Android 模拟器直连聊天多轮流式正常。证据：录屏。
  - `rule` TR-8.2: iOS 模拟器直连聊天多轮流式正常。证据：录屏。
  - `rubric` TR-8.3: 双端一致性；scale 1-5；anchors 1/3/5；threshold >= 4；证据：两端对比记录。

## 阶段 2：对话内生图（无独立生图页）

> 需求变更：生图不再做成独立面板 / 结果卡片，而是发生在对话里——聊天模型可直接返回图片，或由配置的图像模型在对话中出图。原 Task 9（内置媒体目录）随之取消。

## Task 9: ~~App 内置媒体模型目录源~~（已取消）
- **Status**: `cancelled`
- **Reason**: 独立生图面板取消，图像参数（尺寸 / 质量 / 数量）不再在 App 侧选择，改由图像模型默认值决定。

## Task 10: DirectImageGenerator 直调图像 API
- **Status**: `completed`
- **Priority**: high
- **Depends On**: Task 1
- **Description**:
  - `app/lib/direct/direct_image_gen.dart`：直调 `/images/generations`，兼容 b64_json 与 url 两种返回；不发送 `response_format`（gpt-image-1 不接受该参数）。
- **Acceptance Criteria Addressed**: AC-6
- **Test Requirements**:
  - `rule` TR-10.1: b64 / url 返回都能解码为字节。证据：单测。
  - `rule` TR-10.2: API 报错返回可展示错误不崩溃。证据：单测。

## Task 11: 对话内生图接入
- **Status**: `completed`
- **Priority**: high
- **Depends On**: Task 10
- **Description**:
  - 聊天传输改为事件流（文本 / 图片），解析 content parts、`images` 字段与 markdown 图片，assistant 气泡内直接渲染。
  - 供应商新增可选「图像模型」；聊天模型输出 `<image prompt="…" />` 时由 App 调图像模型出图并插入对话；图像模型直接作为对话模型时，用户消息即提示词。
  - 图片随消息落 sqlite（含旧库 ALTER TABLE 升级），点击可保存 / 分享。
- **Acceptance Criteria Addressed**: AC-5, AC-6
- **Test Requirements**:
  - `rule` TR-11.1: 模型返回图片 → 消息带图并持久化。证据：单测 + 模拟器。
  - `rule` TR-11.2: `<image>` 指令 → 出图并剥掉标记。证据：单测 + 模拟器（mock）。
  - `rule` TR-11.3: 图像模型作为对话模型 → 直接出图、不走聊天接口。证据：单测。
  - `rule` TR-11.4: 结果可保存到相册。证据：模拟器相册验证。

## Task 12: 阶段 2 模拟器自测（对话内出图 + 保存）
- **Status**: `completed`（Android；iOS 见 Task 15）
- **Priority**: high
- **Depends On**: Task 11
- **Description**:
  - Android 模拟器跑通：聊天 → `<image>` 指令 → `/images/generations` 出图 → 气泡展示 → 重启保留 → 保存相册。
- **Acceptance Criteria Addressed**: AC-5, AC-6, AC-11
- **Test Requirements**:
  - `rule` TR-12.1: Android 模拟器对话内出图 + 保存成功。证据：截图 + mock 请求日志 + 相册记录。
  - `rule` TR-12.2: iOS 模拟器同样流程。证据：待 iOS 构建后补。

## 阶段 3：实时语音框架 + 配置预留

## Task 13: RealtimeTransport 抽象 + stub 实现
- **Status**: `pending`
- **Priority**: medium
- **Depends On**: Task 1
- **Description**:
  - 新建 `app/lib/speech/realtime/realtime_transport.dart`：`RealtimeTransport` 接口（连接 / 发音频帧 / 收音频帧与事件 / 关闭 / 状态流）。
  - stub 实现使通话页可加载不崩溃；豆包协议适配留 `TODO(doubao-realtime)` 待对接填入。
- **Acceptance Criteria Addressed**: AC-7
- **Test Requirements**:
  - `rule` TR-13.1: 抽象存在，stub 可被加载不崩溃。证据：单测 / 运行。
  - `rule` TR-13.2: 豆包适配点有 TODO 标注与接口预留。证据：grep。

## Task 14: 实时语音配置项存储与 UI
- **Status**: `pending`
- **Priority**: medium
- **Depends On**: Task 13
- **Description**:
  - 豆包 Realtime 配置（endpoint / appId / accessToken 或 key / model）存安全存储；语音设置页增加「实时语音」开关与配置入口。
- **Acceptance Criteria Addressed**: AC-7
- **Test Requirements**:
  - `rule` TR-14.1: 配置项可见、可保存、重启仍在。证据：操作验证。
  - `rule` TR-14.2: 敏感凭据不落明文日志。证据：日志检查。

## Task 15: DirectRealtimeConversation 接入 + 回落逻辑
- **Status**: `pending`
- **Priority**: medium
- **Depends On**: Task 14
- **Description**:
  - 新建 `app/lib/direct/direct_voice.dart`：`DirectRealtimeConversation implements CallConversation`，内部用 `RealtimeTransport`。
  - 未配置 / 连接失败时自动回落现有流式话轮（key 直连 ASR/TTS）；接入语音通话入口。
- **Acceptance Criteria Addressed**: AC-7, AC-8
- **Test Requirements**:
  - `rule` TR-15.1: 未配置 Realtime 时发起通话 → 流式话轮正常不崩溃。证据：录屏 + 日志。
  - `rule` TR-15.2: Realtime 连接失败回落并记录原因。证据：日志。
  - `rule` TR-15.3: 引擎模式语音通话行为不变。证据：对比操作。

## Task 16: 原生流式 PCM 回调扩展（双端）
- **Status**: `pending`
- **Priority**: medium
- **Depends On**: Task 15
- **Description**:
  - 扩展 iOS `VoiceChannel` 与 Android `CallCapture` 增加流式 PCM 帧回调变体；完成接口与单测。端到端全双工验证待豆包接口合并后联调。
- **Acceptance Criteria Addressed**: AC-7
- **Test Requirements**:
  - `rule` TR-16.1: iOS 流式回调产出连续 PCM 帧。证据：测试 / 日志。
  - `rule` TR-16.2: Android 流式回调产出连续 PCM 帧。证据：测试 / 日志。
- **Notes**: 全双工回声消除与端到端验证标记「待豆包接口合并后联调」，不在本任务验收。

## Task 17: 阶段 3 自测（回落路径 + 配置预留）
- **Status**: `pending`
- **Priority**: medium
- **Depends On**: Task 16
- **Description**:
  - Android / iOS 模拟器：配置 Realtime（stub）→ 验证回落流式话轮正常 → 配置持久化。真实联调待合并。
- **Acceptance Criteria Addressed**: AC-7, AC-8
- **Test Requirements**:
  - `rule` TR-17.1: 双端回落通话正常。证据：录屏。
  - `rule` TR-17.2: Realtime 配置持久化。证据：重启验证。

## 收尾

## Task 18: 全量回归 + 独立评审（Review gate）
- **Status**: `pending`
- **Priority**: high
- **Depends On**: Task 8, Task 12, Task 17
- **Description**:
  - 全量 `flutter analyze` + `flutter test`；引擎与直连双端回归巡检；产出 review.md 并走独立评审。
- **Acceptance Criteria Addressed**: AC-10, AC-11, AC-12
- **Test Requirements**:
  - `rule` TR-18.1: `flutter analyze` 无新增问题、`flutter test` 全绿。证据：输出。
  - `rubric` TR-18.2: 双端一致性；scale 1-5；threshold >= 4；证据：双端对比。
  - `rubric` TR-18.3: 架构解耦干净度；scale 1-5；threshold >= 4；证据：diff 审查。
  - `rule` TR-18.4: 独立评审结果 pass。证据：review.md。
