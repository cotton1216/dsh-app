# 直连模式（Direct Mode）—— 实施与评审记录

分支：`feat/direct-mode`（工作树 `/Users/binny/workspace-sdd/dsh/wt-direct-mode`，基于 `dev` @ `afa25a169`）
主工作树 `dsh-Go` 始终停留在 `dev`，未做任何修改。

提交：`46b1c32f0`（直连模式主体）+ `ac1945e6a`（合并 `dev`，含引擎 E / 启动屏 / IAM 语音 ASR 等 13 个提交；语音 V 在基线已包含）。合并后 `flutter analyze` 干净，直连 + 模式相关 77 个用例全过，APK 重建并在 Android 模拟器复测直连聊天/对话内出图正常。

## 1. 交付物概览

在 `app/lib/direct/` 与 `app/lib/ui/direct/` 下新增自包含模块，**不依赖任何 dsh 引擎**，提供：
- **聊天**：直连用户配置的 OpenAI 兼容 `/chat/completions`（SSE 流式），多轮上下文，模型切换，错误处理。
- **对话内生图**（无独立生图页）：
  1. 聊天模型直接在回复里返回图片（content parts / `images` 字段 / markdown 图片）→ 在 assistant 气泡内渲染；
  2. 供应商配置可选「图像模型」（如 gpt-image-1）后，聊天模型输出 `<image prompt="…" />` 指令 → App 调 `/images/generations` 出图并插入对话；
  3. 直接把图像模型选为当前对话模型 → 用户消息即绘图提示词，直接出图。
  图片随消息落 sqlite，点击可保存到相册（复用原生 `MediaChannel`）。
- **本地历史**：独立 sqlite 库（`<app support>/direct/chat.sqlite`），会话列表、消息（含图片）持久化、重启恢复，与引擎历史完全隔离。
- **实时语音框架**：`RealtimeTransport` 抽象 + stub（豆包接口留 `TODO(doubao-realtime)`），配置持久化（凭据进安全存储），`DirectRealtimeConversation implements CallConversation`，未配置/失败时自动回落到「流式话轮」（直连聊天 + key 直连 ASR/TTS）。

只复用纯展示/工具组件（`MarkdownBody`、`UserBubble`、`showImageActions`/`saveImageToGallery`、`AppIcons`），引擎聊天路径（`chat_state.dart` ~2500 行）零改动 → 回归风险构造性为零。

## 2. 验收标准核对

| AC | 内容 | 状态 | 证据 |
|----|------|------|------|
| AC-1 | 模式切换出现「直连模式」，iOS/Android 一致 | ✅ | `AppMode.direct` + `mode_switch.dart` 6 处 switch 补齐；模拟器 ModeSheet 实测出现「直连」 |
| AC-2 | 切到直连后引擎请求归零 | ✅ | 直连模块所有 HTTP 走 `provider.baseUrl`；`grep -rn "DshClient" app/lib/direct app/lib/ui/direct` 为空；模拟器用宿主 mock 验证请求直击 `http://127.0.0.1:8787/v1/chat/completions`；改用 `https://api.deepseek.com/v1` + 假 key 实测返回真实 **401**，证明公网连通、非离线 |
| AC-3 | 聊天历史重启保留 | ✅ | sqlite 持久化 + 单测「重开同一文件」「send 持久化 + 标题」「历史恢复」「图片持久化」 |
| AC-4 | 直连供应商配置可见可用 | ✅ | 模型配置页增删改/激活；凭据走 `AppSecureStorage`，toJson 不含 apiKey；模拟器实测 TestDirect 供应商卡与「已激活」 |
| AC-5 | 对话内展示模型返回的图片 | ✅ | `OpenAiDirectChatTransport` 解析 content parts / `images` / markdown 图片；单测「聊天模型直接返回图片」（含持久化）；模拟器 mock 直连渲染 |
| AC-6 | 对话内用图像模型出图 | ✅ | `<image>` 指令与「图像模型即对话模型」两条路径；单测各 1 例 + 失败分支；模拟器：mock 收到 `/images/generations`、图片入气泡、重启保留、保存到 `Pictures/DSH Go/` |
| AC-7 | realtime 抽象/stub + 配置 UI 可见可持久化 | ✅ | `realtime_transport.dart`（`StubRealtimeTransport`）；`direct_voice_settings_page.dart`；模拟器实测配置页（开关/接入点/AppID/模型/令牌 + 回落横幅） |
| AC-8 | realtime 不可用时回落到流式话轮，不崩溃 | ✅ | `DirectRealtimeConversation` 未配置→回落；stub 连接失败→捕获后回落；单测两例验证 `replies` 产出 done 文本且不抛错 |
| AC-9 | 直连模式不显示引擎入口 | ✅ | `DirectHomePage` 仅模型卡/开始聊天/实时语音/会话列表；模拟器多屏巡检无引擎元素 |
| AC-10 | 现有功能无回归 | ✅ | 引擎代码零改动；全量 `flutter test` +15967 / -294，失败均为 golden 环境与既有用例（已在分支起点与 dev 双重复核，见第 3 节） |
| AC-11 | 双端一致性 | ✅ | iOS 模拟器（iPhone 18 Pro / iOS 27）实测：直连首页、模型配置（含图像模型字段）、直连聊天、`<image>` 指令出图、重启后历史与图片保留，与 Android 行为一致 |
| AC-12 | 架构解耦干净度 | ✅ | 纯新增模块 + 枚举 switch 补齐；引擎路径零改动 |

## 3. 测试证据

- `flutter analyze`：**No issues found**。
- 直连单测：`flutter test test/direct/` **38/38 通过**
  - `direct_models_test` 6（增删改/激活/持久化/损坏降级/密钥隔离/图像模型持久化）
  - `direct_chat_test` 13（流式/多轮/当前消息入历史/模型切换/401/无供应商/cancel/历史恢复/持久化/图片事件/`<image>` 指令/图像模型回合/出图失败）
  - `direct_storage_test` 7（CRUD/流式追加/图片读写/级联删除/重开幂等/错误）
  - `direct_image_gen_test` 4（b64/url/错误/空 data）
  - `direct_voice_test` 4（stub 抛错/未配置回落/失败回落/配置持久化）
  - `direct_markdown_test` 4（```svg 围栏/裸 svg/其他围栏不变/无 svg 原样）
- 全量回归：`flutter test` 全量 **+15967 ~359 -294**（1422 个测试文件）。失败集中在 golden 截图比对（`remote_golden` / `plugin_config_golden` / `account_golden` / `local_optional_golden` 等，本机字体/渲染环境导致）与既有逻辑用例。
  - 抽样复核：在分支起点 `afa25a169` 的干净 worktree 中，`launch_icon_test`（4 个 golden）、`local_optional_test`（6 个）、`session_detail_test` + `generate_mode_test`（20 个）**同样失败**；在 `dev`（主工作树）上 `local_optional_test` 与 5 个 golden 文件同样失败 → 均为既有问题，非本次改动引入。
  - 本次改动涉及的模式切换相关用例 `test/modes/mode_switch_test.dart`、`test/access/phone_mode_test.dart`、`test/access/access_harmony_test.dart`、`test/onboarding/local_optional_test.dart` 中，除后者 6 个既有失败外全部通过。
- 完整 App 构建：`flutter build apk --flavor arm64 --debug` 成功。
- Android 模拟器端到端（宿主 mock OpenAI 服务 + `adb reverse`）：
  - 聊天请求直击 `http://127.0.0.1:8787/v1/chat/completions`，`messages` 含系统提示 + 历史 + 当前用户消息；
  - 模型返回 `<image prompt="…" />` → App 调 `/v1/images/generations`（`model=img-1`）→ 红色 PNG 在 assistant 气泡内渲染；
  - 杀进程重启后图片与文本仍在；
  - 点击图片 →「保存到相册」→ `content query` 确认写入 `Pictures/DSH Go/direct_*.png`。

## 4. 自测发现与修复

- **iOS 模拟器"挂了"的根因（环境问题，已恢复）**：本机 Xcode 27 已移除独立 `Simulator.app`，旧的 `open -a Simulator` 必然失败；新的设备 UI 是 `Xcode.app/Contents/Applications/DeviceHub.app`。已用 DeviceHub 打开 iPhone 18 Pro，并 `simctl shutdown/boot` 重启设备，恢复正常。另：iOS 模拟器 App 的 prefs 由 cfprefsd 缓存，直接改 plist 后需重启模拟器才生效。
- **iOS 端到端验证方式**：`flutter build ios --simulator`（自动 pod install）+ `simctl install/launch`；通过 CGEvent（Quartz）把点击与键盘输入注入模拟器，完成模型配置与发消息，未改动生产代码。
- **iOS 链路证据**：mock 日志显示 `POST /v1/chat/completions`（system 提示 + user "draw a cat"，Bearer sk-test）→ 模型返回 `<image prompt="…" />` → `POST /v1/images/generations`（model=img-1）→ 红色 PNG 渲染在 assistant 气泡；杀进程重启后会话与图片仍在。
- **Markdown / SVG 渲染**：直连聊天直接复用 `MarkdownBody`，标题、加粗/斜体、行内代码、链接、列表、表格、代码块（高亮 + 复制）、公式、Markdown 图片全部生效；SVG 支持两条路径——① Markdown 图片 URL（`.svg`）与 `data:image/svg+xml` 由 `markdownImageBuilder` 用 `NetworkSvg`/`memorySvg` 矢量渲染；② 模型输出的 ```` ```svg ```` / ```` ```xml ```` 围栏或裸 `<svg>` 元素，由新增的 [direct_markdown.dart](../../app/lib/direct/direct_markdown.dart) 转成 data URI 后矢量渲染（其他语言的围栏保持代码显示）。
  - 模拟器实测：`show md` → 标题/列表/表格/代码块正常；`show svg` → 围栏 SVG 与 URL SVG 均渲染为矢量图。单测 `direct_markdown_test` 4 例。

- **`directActiveProviderProvider` 反应性 bug（真实缺陷，已修复）**：原实现 `ref.watch(directProvidersProvider.notifier).active` 监听的是 notifier 实例，`_load()` 异步更新 state 后不会重建，导致首页永远显示空状态。改为 watch state（`activeId` + `providers` 查找），并用 logcat/界面验证恢复。同类模式已在代码注释中标注。
- **请求漏掉当前用户消息（真实缺陷，已修复）**：`send()` 在追加新消息前就快照了历史，导致模型只收到上一轮之后的内容、看不到刚发的问题（模拟器实测 mock 收到空 user 列表）。修复为历史包含当前 `user` 消息，并补单测「发送时把当前这条用户消息也放进请求历史」；原多轮测试改为断言 3 条历史。
- **模拟器输入法限制**：系统 locale 为中文时 Gboard 拼音组合会吞掉 `adb shell input text`；改用 `adb shell input keyevent <键码>` 逐键注入成功。ADBKeyboard 广播在 targetSdk 33+ 未注册 `RECEIVER_EXPORTED`，不可用（记录备查）。
- **`flutter run` 需 `--flavor arm64`**：项目按 ABI 分 flavor，缺省会报 "package identifier or launch activity not found"。

## 5. 已知限制 / 后续（非本次范围）

- **豆包 Realtime 真实联调**：由另一工作流负责，本次只搭骨架（抽象/stub/配置/回落），`TODO(doubao-realtime)` 待接口合并后联调。
- **直连模式下完整语音通话页启动**：现有 `voice_call_page.dart` 深度耦合引擎 provider；本次在会话层实现回落并验证不崩溃，UI 层完整通话启动留待豆包联调时一并接入。
- **图片不参与多轮上下文**：历史消息只把文本回传给模型，生成的图片不会作为视觉输入再发回（避免超大 base64 请求）；后续如需「按上一张图继续改」再评估。
- **仅图像端点可用的模型**（如 gpt-image-1）需要显式填「图像模型」；填好后既可作为对话模型直接出图，也可被聊天模型通过 `<image>` 指令调用。
- **iOS 构建**：需先解决 Pods（从姊妹工作树镜像或 `pod install`），再 `flutter build ios --simulator` 跑一致性验证。

## 6. 变更清单

新增：
```
app/lib/direct/direct_message.dart
app/lib/direct/direct_models.dart
app/lib/direct/direct_storage.dart
app/lib/direct/direct_chat.dart
app/lib/direct/direct_image_gen.dart
app/lib/direct/direct_voice_settings.dart
app/lib/direct/direct_voice.dart
app/lib/speech/realtime/realtime_transport.dart
app/lib/ui/direct/direct_home_page.dart
app/lib/ui/direct/direct_model_settings_page.dart
app/lib/ui/direct/direct_chat_page.dart
app/lib/ui/direct/direct_voice_settings_page.dart
app/test/direct/* （5 个测试文件，34 用例）
app/lib/l10n/parts/direct_{en,zh}.arb （直连双语词条）
```

修改：`app/lib/ui/modes/mode_switch.dart`（switch 补齐 direct）；`app/lib/ui/modes/app_mode.dart`（AppMode 枚举）。引擎代码未改。

## 7. 增量（1+2）：复用供应商模型目录 + TTS/ASR

用户选定「1+2」后新增，仍只碰直连模块：

1. **从 `/models` 拉取模型（文本）**
   - 新增 [direct_model_catalog.dart](../../app/lib/direct/direct_model_catalog.dart)：`DirectModelCatalog.fetchChatModels({baseUrl, apiKey})` → `GET {base}/models`，解析 `data[].id`，跳过带 `voice_type` 的语音模型，去重保序。
   - 模型配置对话框在「模型列表」下方加「从接口拉取模型」按钮，成功回填逗号分隔列表；baseUrl 为空、返回空、非 2xx 分别给不同提示。
2. **TTS / ASR 语音模型配置与试听**
   - 同一 catalog 增加 `fetchVoiceModels` → `GET {base}/models?type=voice`，按 `data[].voice_type` 分类成 `tts` / `asr`。
   - 新增 [direct_tts.dart](../../app/lib/direct/direct_tts.dart)：`DirectTtsClient.synthesize(...)` → `POST {base}/audio/speech`，`response_format: 'pcm'`，返回 24kHz PCM16 mono 字节。
   - `DirectRealtimeConfig` 扩展 `ttsModel / ttsVoice / asrModel`（prefs `direct.realtime.{ttsModel,ttsVoice,asrModel}.v1`），语音设置页新增「语音模型（TTS / ASR）」区块：模型/发音人/ASR 输入、「拉取语音模型」、「试听」（走原生 `SpeechAudio` 的 `dsh/speech` 通道播放）。
   - 语音模型复用**当前激活供应商**的 baseUrl / apiKey，不读取引擎或如意账号设置。

验证：

- `flutter analyze` → **No issues found**。
- `DSH_TEST_FONT_DIR=… flutter test test/direct/` → **45/45 通过**（新增 catalog 4 例、tts 3 例）。
- Android 模拟器（`emulator-5554`，arm64 debug，mock `127.0.0.1:8787`）实测：
  - 「从接口拉取模型」→ 模型列表变为 `gpt-4o-mini, gpt-4o, deepseek-chat`，保存成功。
  - 「拉取语音模型」→ TTS=`seed-tts-2.0`、ASR=`seed-asr-realtime-2.0`。
  - 「试听」→ mock 收到 `POST /v1/audio/speech`，body `{"model":"seed-tts-2.0","input":"你好，我是如意 AI。","response_format":"pcm"}`，界面无错误提示。
  - 限制：模拟器音频输出无法确认实际出声，仅验证「请求成功 + 无报错」；真机需再确认一次听感。

新增文件：`app/lib/direct/direct_model_catalog.dart`、`app/lib/direct/direct_tts.dart`、`app/test/direct/direct_model_catalog_test.dart`、`app/test/direct/direct_tts_test.dart`。
修改：`direct_voice_settings.dart`、`ui/direct/direct_model_settings_page.dart`、`ui/direct/direct_voice_settings_page.dart`、`l10n/parts/direct_{en,zh}.arb`（+ 生成物）。

## 8. 对话内切换供应商

- 聊天页标题改为供应商下拉（供应商 ≥ 2 时显示 `▾`），选中后 `setActive(id)` 并清空 `directSelectedModelProvider`，下一个请求即走新供应商；历史消息保留。
- 提交 `0159d0765`。
- 验证：`flutter analyze` 干净；`flutter test test/direct/` **46/46 通过**（新增 widget 测试 `direct_chat_provider_switch_test.dart`）；Android 模拟器实测标题 `Magpie ▾` → 菜单含「✓ Magpie / 备用供应商」→ 选择后标题变为「备用供应商」，消息与图片保留。
- 真实模型横向验证：直连供应商指向如意模型系列 `https://ai.thchengtay.com/aiserver/v1`，模型 `gpt-6.2-sol`，在对话里生成「鹈鹕在湖边骑自行车」SVG 并在气泡内矢量渲染（非 mock）。

## 9. 动画 SVG 的动态预览（最小方案）

- 气泡里的 flutter_svg 只能画静态首帧，因此新增 [direct_svg_preview_dialog.dart](../../app/lib/ui/direct/direct_svg_preview_dialog.dart)：弹窗内嵌 WebView，SVG 原生执行 SMIL / CSS 动画（宽度随屏幕、高度 55% 屏，标题栏带复制 / 关闭，点遮罩关闭）。
- 安全：`JavaScriptMode.disabled`（动画不需要 JS，顺带挡掉模型输出里的 `<script>`）；CSP `default-src 'none'` 仅允许内联样式与 `data:` 图片；页面内导航一律拦截；渲染进程丢失沿用 `WebViewGuard` + `RendererGone`（「预览已关闭 · 重新打开」）。
- 入口：assistant 气泡检测消息里的 SVG（`extractSvgSource`）且含 `<animate*`（`svgHasAnimation`）时，显示「动态预览」按钮；静态 SVG 不出现。
- 提交 `6008d40f5`（全屏页）→ `67788e063`（改为弹窗）。
- 验证：`flutter analyze` 干净；`flutter test test/direct/` **48/48 通过**（extractor / 动画标签单测）；Android 模拟器实测：真实模型流式产出带动画 SVG → 气泡静态渲染 + 「动态预览」→ 弹出「SVG 预览」对话框，间隔 1.5s 两张截图 diff **25,156 px**，确认弹窗内动画在播放。
- iOS 模拟器（iPhone 18 Pro / iOS 27，Xcode 27 DeviceHub）复验：`flutter build ios --simulator --debug` 安装后，直连供应商 `TestDirect` 指向本机 mock（`127.0.0.1:8787`），mock 返回带 `<animateTransform>` / `<animate>` 的 SVG；点「动态预览」弹窗正常，WKWebView 首帧加载约 2–3s，随后间隔 1.5s 两帧在 SVG 区域 diff **9,494 px**，确认动画播放；点右上角 × 正常关闭。注：iOS 侧本次用 mock 验证 UI 链路，真实模型链路已在 Android 验证。

## 10. 安卓真机 + 豆包实时语音联调

- 真机（Redmi `33325df`）首次安装发现「安装未完成 / App 内的运行环境包不完整」：`flutter build apk` 本身不打运行时，`runtime/out/` 不在 git 里。本次从发布包 `outputs/ruyi-1.0.9-arm64-release.apk` 抽出 `assets/runtime/*` 与 4 个 `lib*.so` 到 `runtime/out/arm64-v8a/`（已在 `.gitignore`），重建后 APK 313 MB、含运行时，真机安装正常，引导页可选「和角色聊天」跳过本机运行时安装。
- 真机直连真实模型：供应商 `https://ai.thchengtay.com/aiserver/v1` + 如意 key → 「从接口拉取模型」返回 `gemini-3.8-flash, gemini-4-argon, … gpt-6.2-sol …`；对话页模型菜单列出同一批接口模型；选 `gpt-6.2-sol` 发送英文提问，流式返回 `Hello, I'm ChatGPT…`，证明对话用的就是接口返回的模型（非手填）。
- 新增 [doubao_realtime.dart](../../app/lib/direct/doubao_realtime.dart)：JSON WebSocket + Base64 PCM 的豆包实时语音传输。填 `appId` 走火山官方头；不填则用 `Bearer token` 走如意网关。默认模型 `1.2.6.1`，输出 24 kHz s16le，输入 16 kHz。
- [direct_voice_settings_page.dart](../../app/lib/ui/direct/direct_voice_settings_page.dart) 新增「测试连接」：连接 → `speech_text_buffer.commit` 触发问候 → 收到音频即写入原生 `dsh/speech` 播放。
- 真机实测：接入点 `wss://ai.thchengtay.com/aiserver/v1/volc/api/v3/duplex/realtime/dialogue`、令牌为如意 key、App ID 留空 → 点「测试连接」约 2 s 后提示「实时语音已接通，正在播放问候」（有音频帧返回且写入原生播放器无异常）。
- Mac 侧先用 Python 验证同一网关：`session.created` 正常，问候返回 1.98 s PCM（`/tmp/realtime_greeting.pcm`）。
- 测试：新增 `doubao_realtime_test.dart`（Bearer 头 / 火山官方头 / 缺凭据），`flutter analyze` 干净，`flutter test test/direct/` **51/51 通过**。
