# 如意 AI 移动端二开台账与上游合并参考

> 更新：2026-11-11。用于后续上游同步、二开维护、打包和交接。
> 本文记录事实与验证边界，不表示上游合并已验收或已发布。

## 1. 基线、范围与当前状态

| 项目 | 记录 |
|---|---|
| 项目 | `dsh-Go` 的如意 AI 定制；重点 Android，包含共享 Dart/SDK 与关联 iOS 改动 |
| 已提交定制基线 | `ios-ruyi-handoff`，`83ca3227` |
| 本次合并目标 | 本轮取得的上游 `origin/main`：`07ac5715`；不是未来持续有效的“最新版本” |
| 预演分支 | `merge/upstream-main` |
| 预演工作树 | `/Users/binny/workspace-sdd/mcp-demo/dsh/wt-merge-upstream-main` |
| 用户决策 | 独立工作树预演、定制优先；保留如意品牌与登录路径 |
| 合并状态 | 23 个文件、30 个冲突块已解决；merge commit `124d356e`（双亲 `83ca3227` + `07ac5715`）已提交；未合回主线、未推送 |
| 验收状态 | **验收范围限定为远程功能**（T22，11-11 用户决策；本机运行时与本机页面沿用原版，不验收）。静态分析无 error/warning，APK 可编译，上游登录测试已适配（10/10）；`test/remote/` 另余 10 项环境性失败见 §4（26 golden 与 10 secret 等已按 T16/T17/T19 修）；正式签名与真机验收未完成，完整运行时产物按范围外不补 |
| 本文操作人 | AI 助手整理；历史提交作者由 Git 核实为 `oymy`，不据此推断需求/测试责任人 |
| 本文提交日期 / Commit ID | 尚未提交 / 待提交；记录日期为 2026-11-11 |

本文只记录移动端仓库内改动。中继服务端、桌面发行包的二开属于其他仓库，不算本次移动端已实现能力。历史提交标题中的“实验”“计划”不等于当前功能仍开放。

## 2. 已提交二开地图

路径均相对仓库根目录；完整文件列表以对应提交为准。以下是功能级索引，不逐个重复列举图标尺寸和生成文件。

| 分类 | 已做改动 / 设计意图 | 主要代码位置 | 提交（作者均为 oymy） |
|---|---|---|---|
| 新增：安装身份隔离 | Android `applicationId` 从上游标识改为 `com.xxt.ai.ruyi`，支持与上游 App 并存；namespace/Kotlin 包名不改 | `app/android/app/build.gradle.kts`、`app/android/app/src/main/res/xml/shortcuts.xml` | `6f9f6197`，11-10 |
| 新增：品牌 | 显示名“如意 AI”、远程页品牌图标、各尺寸启动图标与 logo | `app/assets/brand/logo.png`、Android `res/mipmap-*`、`app/lib/ui/remote/remote_screen.dart`、`app/tool/make_ruyi_icons.py`；关联 iOS 图标 | `34f6fca2`、`04d4bfdc`，11-08；`1b3bc7fb`，11-10 |
| 新增：主题 | 增加支付宝蓝 `#1677FF` 并设默认配色 | `app/lib/ui/theme/accent.dart`、`app/lib/state/appearance_state.dart`、l10n | `39f58207`，11-10 |
| 新增/调整：远程入口 | 远程页面收敛为如意连接路径，使用 IAM、扫码、授权码三入口 | `app/lib/ui/remote/remote_screen.dart`、`host_switcher.dart`、`relay_login_sheet.dart`、设置索引 | `a9a15a56`、`59ef2ede`、`34f6fca2`，11-08 |
| 新增：构建期中继 | `DSH_DEFAULT_RELAY` 可覆盖默认中继；表单预填、空服务器选择与网页控制台随配置走 | `app/lib/remote/relay/relay_defaults.dart`、`app/lib/state/hosts_state.dart`、远程 UI | `f100a93a`、`d12dd4e1`、`06f8c6e7`，11-07 |
| 新增：设备授权码 | 手机可输入授权码绑定账号；SDK 增加相关接口；登录后展示中继账号真实名称 | `app/lib/remote/relay/relay_backend.dart`、`dsh_remote_backend.dart`、`packages/dsh_remote/lib/src/account/remote_account.dart`、`server/server_api.dart` | `6c83fb85`，11-07；`080dfa94`，11-08 |
| 新增/调整：手机出码 | 曾加入手机生成授权码供电脑加入账号，随后暂时下架 UI 入口；不能把底层 API 存在等同于 UI 已上线 | `app/lib/ui/remote/pairing_code_page.dart`、`hosts_state.dart`、SDK | `e6b58211` → `06923bb9`，11-08 |
| 新增/修复：扫码 | 确认扫码中的服务器，再配对并连接目标电脑，返回远程会话；调整取景框及几何测试 | `app/lib/ui/remote/scan_connect_sheet.dart`、`app/test/remote/scan_sheet_layout_test.dart` | `fba438d9`、`065e4cb1`、`b14811d1`、`f38b7d1f`，11-07 |
| 新增：IAM OIDC | 系统浏览器授权、PKCE、state/nonce 与 `dshgo://auth/callback` 回跳，中继换票 | `app/lib/remote/relay/iam_oidc_client.dart`、`iam_oidc_flow.dart`、`app/lib/links/app_links.dart`、IAM UI | 早期 `0817f47b`，11-07；当前系统浏览器链路 `6600c395`，11-08 |
| 修复：Android IAM 兼容 | MIUI 深链投递修复；绕开夸克页面白屏，使用 Chromium 系统浏览器路径 | Android `MainActivity.kt`、`links/LinksPlugin.kt`、`links/LinkTrampolineActivity.kt`、Manifest | `8bf626a4`、`4ab1150f`，11-08 |
| 新增：后台保活 | Android 前台服务与 Flutter 生命周期协作，回前台主动重连；不承诺所有 ROM 永不杀进程 | Android `remote/RemoteKeepAlivePlugin.kt`、`RemoteKeepAliveService.kt`、`app/lib/remote/remote_keep_alive.dart`、连接状态 | `935e5d80`，11-10 |
| 修复：登录依赖/列表 | 拆开服务器切换与账号登录以避免 provider 依赖环；登录后列表重试；SDK 跟随 `nextCursor` 拉取 Host 列表 | `hosts_state.dart`、`packages/dsh_remote/lib/src/account/remote_account.dart`、相关测试 | `993f0757`、`dd807700`、`7ff0a5e7`，11-07；测试时序 `f4c2f17e`，11-08 |
| 新增：iOS/平台能力 | iOS 远程客户端及同机连接交接；按平台限制手机控制/本地运行时；启动即建立深链通道 | `app/lib/platform_capabilities.dart`、`app/lib/phone/phone_channel.dart`、SSH/runtime、`app/ios/Runner/` | `908f8b66`，11-07；`6600c395`、`2b1c086a`、`3aeaccaa`，11-08 |
| 修复：构建与交付 | 修复出包脚本空数组处理、保活资源引用；收敛 iOS 签名配置并记录签名安装流程 | `tooling/build-apk.sh`、Android 资源、iOS 工程、`docs/signing-setup.md` | `e5622363`、`83ca3227`，11-11 |

### 必须保留的身份与兼容约束

- **包名确实在历史二开中改过**：`6f9f6197` 将安装标识改为 `com.xxt.ai.ruyi`；本次上游合并没有再次修改它。
- namespace、Kotlin 类路径仍是 `io.github.ccch1mneyyy.dsh_app`；shortcuts 的 `targetPackage` 用如意 applicationId，`targetClass` 用原类路径。两者不可机械全局替换。
- 原包升级要求 applicationId、签名证书兼容，且 versionCode 合理递增；不要用卸载清数据来掩盖签名冲突。
- `relay_defaults.dart` 不传构建参数仍回落上游托管地址。正式如意包必须显式核对构建期中继，不能只凭 UI 名称判断配置。
- 中继 origin 与 IAM issuer 是不同概念；不要把中继地址改成 IAM 地址，也不要未经服务端支持给中继增加子路径。
- IAM 客户端不保存 client_secret。文档、仓库、日志和 APK 中均不得写入口令或签名私钥。

## 3. 本次上游同步的适配决策（未提交）

本节为 2026-11-11 的合并结果，由 AI 助手执行，用户确认“定制优先”；尚未完成测试验收。原代码属于上游及已有如意提交；逐文件原作者需要时用 `git blame` 追溯，不能把合并执行者写成全部原始作者。

| 文件/模块 | 处理与原因 | 保留/新增的验证边界 |
|---|---|---|
| `app/lib/state/hosts_state.dart` | 保留我方 `setServer`、账号登录方法；恢复上游 `loginWithPassword` 委托与独立 `_RelayServerActions`，保留 `_operation` / `_owns` 检查，避免跨服务器旧请求错误发布结果 | 编译通过；三个登录测试文件 10/10 通过，含「迟到请求不发布结果」断言；A→B→A 的独立复现尚未新增（T09） |
| `app/lib/ui/remote/remote_screen.dart` | 保留如意 IAM/扫码/授权码入口；保留仍被支持检测使用的 `pairing_page.dart` 导入；移除 `relay_credit` 引用 | 上游邮箱入口测试与定制界面不匹配 |
| `app/lib/remote/relay/dsh_remote_backend.dart` | 同时实现 `RelayPairingBackend` 与 `PairingCodeBackend`，保留上游配对与我方授权码能力 | 接口/编译兼容不代表两套协议已分别完成真机端到端验收 |
| Android `MainActivity.kt` | 合并我方 `openSignInBrowser` 与上游 `initializePairingScanner` 分支 | Android 构建通过，扫描器真机验收待做 |
| Android `links/LinksPlugin.kt` | 保留 `deliverFromHost` 与实例转发，采用上游注释修正 | MIUI/IAM 真机回跳须回归 |
| `app/lib/phone/phone_channel.dart` | 保留平台能力门禁，合入技能重放导出及 preview 通道 | iOS 不支持能力仍应显式受限，不能无条件调用 Android 通道 |
| `app/lib/remote/ssh/ssh_link.dart` | 保留 managed 模式条件，吸收上游诊断码与结构调整 | SSH managed/attach 两路径待回归 |
| `app/lib/ui/remote/ssh_host_form.dart` | 采用上游保存失败处理，保留保存后的 host link 失效刷新 | 保存失败与切换主机边界待回归 |
| `app/lib/ui/shell/page_frame.dart` | `iconWidget` 优先，否则回落 `Icon` | 保留品牌图标同时兼容上游调用 |
| SDK `dsh_remote.dart`、`remote_account.dart` | 合并导出、授权码账号标识、上游 pairing API 与账号存储状态 | 不改服务端数据结构；账号并发/退出验证仍有缺口 |
| `app/pubspec.yaml`、lock | 版本采用上游 `1.0.15+1` 占位构建号；合并 archive/image、integration_test 等依赖并重新解析锁文件 | 实际 APK 构建号由脚本产生；依赖升级需回归，不视为纯文本变更 |
| l10n | 配色键 `phoneAccentAlipay` 写入 `parts/phone_{zh,en}.arb`；恢复 `remoteSelfHostedEmailSignIn`、`remoteSignInWithProvider` 到 remote parts；重新生成主 ARB/Dart | 63 parts / 6267 keys；生成文件不是维护源 |
| 旧入口 | 删除 `app/lib/ui/remote/relay_credit.dart` 与其测试（合并决策），引用已清零 | 不等同于删除当前仍失败的 7 项登录测试 |

**l10n 的已确认根因：** 配色键过去只在主 ARB 中，`app/tool/l10n_merge.py` 从 parts 重建后会丢失；以后修改 parts，再执行生成。不要仅手改 `app_zh.arb`、`app_en.arb` 或 `gen/*.dart`。

## 4. 2026-11-11 验证记录与未通过项

| 检查 | 实测结果 | 可证明的范围 |
|---|---|---|
| 冲突标记状态 | 未解决文件数 0 | 文本冲突已处理，不等于逻辑验收 |
| merge commit | `124d356e`，双亲 `83ca3227` + `07ac5715`；2374 文件 / +259,665 −17,563 | 提交后工作区干净；主线 `ios-ruyi-handoff` 未动，仍是该 commit 的祖先（可 ff） |
| `flutter analyze` | 0 error / 0 warning / 23 info | 23 条为 `deprecated_member_use`；尚未逐项对比纯上游基线 |
| IAM 两个测试文件 | `iam_oidc_client_test.dart`、`iam_oidc_flow_test.dart` 合计 13/13 通过 | 授权参数、换票、回跳与链接路由的自动化覆盖；不替代真机浏览器登录 |
| 上游登录三个测试文件 | `relay_login_origin_test.dart` 3/3、`relay_login_publish_test.dart` 1/1、`relay_logout_owner_test.dart` 6/6，合计 **10/10 通过**（原 4 pass / 7 fail）；其中 1 项按源码注释标 `dropped` | 服务器切换、请求归属、迟到请求不发布结果等原断言均保留，只是改为直驱控制器而非查找已下线的弹窗；不替代真机登录 |
| 登录弹窗与凭据测试 | `relay_login_submit_test.dart` 1/1、`ssh_secret_load_edits_test.dart` 10/10，合计 **11/11 通过**（原 0 pass / 11 fail） | 前者直驱弹窗、三条断言原样保留；后者对齐二开多出 `backendToken` 的键数，并加锁「每键只读一次」。改法见 §4「T16 / T19 收尾」 |
| `test/remote/` 全目录 | **329 pass / 33 skip / 10 fail**（11-11 18:45 实跑，非 Linux；33 = 原有 7 + T17 转 skip 的 26 张 golden）。历史节点：合并后未修 318 / 7 / 47，修完 T16/T19 为 329 / 7 / 36；合并前基线 `83ca3227` 实测 **237 / 7 / 46**（15:0x 复核，早期记的 318/7/47 是误记，已纠正） | 47 项 = 46 项既有 + 1 项上游新用例；差额 11 项即 T16/T19 修掉的那批；T17 再修 26 项 golden，本机跑剩余 10 项 bootstrap；基线通过数低是因为合并带进约 82 个新用例 |
| Android 编译 | arm64 release 构建成功，约 5 分 17 秒 | 仅证明可编译 |
| APK 标识 | `com.xxt.ai.ruyi`、`1.0.15`、versionCode `11111144`、minSdk 26、targetSdk 28 | 身份与 SDK 配置可从产物读出 |
| APK 签名 | `Android Debug` | 新工作树没有 `app/android/key.properties`，回落调试签名；不是正式如意签名包 |
| APK 资源 | 46,591,368 字节；工作树无 `runtime/out`，缺原正式包内 158,276,592 字节的 rootfs | 不能用这份包验收本地运行时或作为完整升级包 |
| 空白检查 | 本轮未暂存修复通过；整批暂存合并 1678 条告警 | 1642 条缩进空白、35 条行尾空白、1 条 EOF 空行；来源尚未逐项归因，不做大面积自动清理 |
| 真机/正式发布 | 本次未做 | 原手机正式安装状态不受本次预演影响 |

### 既有失败的定性（2026-11-11）

结论：合并后首批 47 项里，**46 项在合并前就失败**，**1 项是本次合入的上游新用例**。判定方法是对照实验——同一条命令、同一环境，在基线工作树 `dsh-Go`（`83ca3227`）上跑 `test/remote/` 全目录，实测 **237 pass / 7 skip / 46 fail**；那 46 项与合并树里的失败名逐一对应。其中 11 项已在同日下午修掉（见下一小节），26 项 golden 由 T17 修掉（§4「T17 收尾」），当前余 10 项 `remote_bootstrap_test`（T18）。

> 更正：13:0x 第一次对照实验记成「基线同为 318/7/47」，是用合并树的数字回填的误记。15:0x 在基线上实际跑了一遍，基线与合并树的**通过数本来就不同**（合并带进约 82 个新用例），失败数也差 1。

| 文件 | 数量 | 直接原因（已实证） | 归属 | 现状 |
|---|---|---|---|---|
| `remote_golden_test.dart` | 26 | 定性修正：不是「仅字形边缘」，而是 6 张 Linux 逐像素一致、20 张真内容差异（品牌 DSH→如意 AI、`PageFrame.canPop` 返回按钮、登录卡片→IAM/扫码/授权码、顶栏 logo、副标题文案、分组标题）。见下方「T17 收尾」 | 定制 UI 与上游基线不同步，非回归 | **已修**（T17） |
| `remote_bootstrap_test.dart` | 10 | 测试把 `command -v <tool>` 的结果软链进受限 `PATH`（只有 `bin` + `tools`）。本沙箱里 `mkdir`/`cat`/`grep` 指向 WorkBuddy 的 `#!/usr/bin/env sh` 包装脚本，包装脚本自身要 `sh`，而受限 `PATH` 无 `sh` → `env: sh: No such file or directory` → `mkdir -p` 失败 → `DSHAPP nodir`、退出码 70 | Agent 沙箱环境；普通终端指向实体二进制 | 未修（T18，需用户终端复核） |
| `ssh_secret_load_edits_test.dart` | 10 | 全部卡在 `_Rig.loaded` 的 `expect(secrets.reads, 3)`。二开 `908f8b66` 给 `SshSecrets` 增加 `backendToken`，`loadSecrets` 由读 3 个键变 4 个，断言未同步 | 定制与上游常量不同步，非逻辑回归 | **已修**（T19） |
| `relay_login_submit_test.dart` | 1 | `Found 0 widgets with text "自建服务器 · 邮箱登录"`。该文件由上游 `cd6c1097`（2026-11-07）新增，基线 `83ca3227` 里**没有这个文件**（主线只有 `relay_login_lifecycle_test.dart`） | **上游新用例撞上定制改版**：如意三入口下线了邮箱入口，弹窗本体与 `_busy` 守卫仍在 | **已修**（T16，直驱弹窗） |

#### T16 / T19 收尾（2026-11-11）

两项都只改测试，未动产品代码，改完 `test/remote/` 从 318 / 7 / 47 变为 **329 / 7 / 36**。

- **T19（10 项）**：把 `expect(secrets.reads, 3)` 改为 4，并在 `_SlowSecrets` 里记录 `readKeys`，追加 `expect(secrets.readKeys.toSet(), hasLength(secrets.reads))`。这样既对齐二开多出的 `backendToken`，又把原断言真正想守的「每个键只读一次」写成了显式条件——将来再加键时，只有重复读取才会再次变红。
- **T16（1 项）**：用户 11-11 决定「直驱弹窗、保留原语义」。测试不再找 `RemoteScreen` 上的入口文案，改为宿主页放一个按钮调 `showSelfHostedLogin(context)` 打开弹窗；随后三条断言原样保留——忙碌期间第二次键盘提交被忽略、`relayServerProvider` 仍是 A、关掉重开的新弹窗能正常提交。`_login` 里 `if (_busy) return;` 的守卫本来就在，因此这不是「为测试造入口」，只是把「从哪打开」换成仍可达的那条路。
- **顺带记录**：`RemoteScreen` 现在只有 IAM 单点 / 扫码 / 授权码三入口，`showSelfHostedLogin(codeMode: false)` 已无生产调用方，邮箱模式是 UI 不可达的死通路。按用户意见只登记（任务板 T20），本次不删代码，避免合并预演里混入功能删减。

#### T17 收尾（2026-11-11）

改动只在测试侧（`app/test/remote/remote_golden_test.dart`、`app/test/shell/golden_harness.dart`）+ 20 张 golden PNG，未动产品代码。

- **定性修正**：把 26 项 `remote_golden_test` 从「26/26 仅字形边缘」修正为「6 张 Linux 逐像素一致 + 20 张真内容差异」。6 张未动的是 `host_key_dialog_*`、`host_sheet_*`、`remote_network_details_*`（各 light/dark）。20 张分三类：
  - 4 张 `drawer_ssh*`：品牌 `DSH` → `如意 AI`（diff bbox 全部 `(102,113)-(218,149)`）。
  - 6 张 `ssh_form_*`：返回按钮消失。`PageFrame` 的 `canPop ? GlassIconButton : SizedBox(width:44)`（`page_frame.dart:150,244`）由定制 `908f8b66` 引入；golden 以页面为根路由，`ModalRoute.canPop == false`，返回按钮不渲染。
  - 10 张 `remote_*`：四件套同时发生——① 返回按钮消失（同 `canPop`）；② 副标题 `接着用电脑或服务器上的`→`继续用电脑上的`（`remote_zh.arb:582`，合并前 `83ca3227` 已是新文案，上游 `07ac5715` 是旧文案）；③ 顶栏星形→品牌 logo（`remote_screen.dart` 有注释「换成应用图标更像个'这是如意'」）；④ 少「DSH Remote」分组标题（`_RelaySection` 无 `title`，合并前同样如此）。其中 `signed_out_*` / `relay_pending_*` 额外是登录卡片 GitHub/知乎/Google→IAM/扫码/授权码。
- **修法（用户授权「重画 20 张 + 非 Linux skip」）**：
  1. 在 CI 等价容器（`ubuntu-24.04` + Flutter 3.47.7 + pinned `fonts-noto-cjk 1:20230817+repack1-3` / emoji `v2.051`）内 `--update-goldens` 重画，只把像素真变的 20 张拷回（6 张逐像素一致不替换）。
  2. `remote_golden_test.dart` 加 `_skipOffLinux = !Platform.isLinux`，`_golden()` 包装 `goldenBoth(..., skip:)`，基线只在 Linux（绘制处）比对。
  3. `golden_harness.dart` 的 `goldenBoth` 加 `bool? skip` 形参，并给 `dsh/links` 通道注册 mock handler 应答 `ready`，根除 `AppLinks._ready()` 每 250ms 重试留下的 pending Timer（否则 drawer 用例因残留 Timer 判失败）。
- **验证**：容器内 `flutter test --no-pub --concurrency=1 test/remote/remote_golden_test.dart` → `+26: All tests passed!`；临时取反 skip → `+0 ~26: All tests skipped`（已还原）；`flutter analyze` 27 项全为既有 deprecated info + 临时探针 unused import，本轮零新增；20 张逐张三联图（old|new|diff）+ 关键区域放大审查完毕，确认为真内容变化、无光栅化噪声、无功能回归。

复现命令（两条都必须带干净环境，见下方「本地跑测试的前提」）：

```bash
cd app && env -u HTTP_PROXY -u HTTPS_PROXY -u http_proxy -u https_proxy \
  DSH_TEST_FONT_DIR=/Users/binny/dev/fonts/noto-cjk \
  /Users/binny/dev/flutter/bin/flutter test --no-pub test/remote/
```

### 本地跑测试的前提（踩过的坑，按顺序检查）

1. **必须清 `HTTP(S)_PROXY`**：否则 `flutter_tester` 起不来，报 `WebSocketException: Invalid WebSocket upgrade request`，表现为整个文件「加载失败」而不是断言失败。
2. **必须在两个 Flutter 间二选一**：PATH 上是 3.47.9，`~/dev/flutter` 是 3.47.7（CI 固定值）。换 SDK 前不清理 `app/.dart_tool/hooks_runner` 会报 `Can't load Kernel binary: Invalid SDK hash`，构建直接失败。本次统一用 3.47.7。
3. **`DSH_TEST_FONT_DIR` 指到 CJK 字体目录**，缺失会抛 `Test font missing`。
4. **macOS 自带 grep 不支持 BRE 的 `\|`**：`grep "a\|b"` 会静默返回空，本轮因此两次误判「文件里没有这个方法」。用 `-E` 或分开查。
5. 用 `--reporter expanded` 时末行会被截成 `... and N more`，要拿完整失败清单应统计 `[E]` 行，不要只看末尾摘要。

### 失败复盘摘要

1. **现象与层级**：合并后分析曾缺少登录 API / l10n 键；补齐后，7 项 Widget 测试卡在登录 UI 入口查找。
2. **责任追溯**：如意入口改版见 `34f6fca2` 等提交；上游测试预期仍是邮箱入口。本次适配执行人为 AI；具体测试原提交人、需求/验收负责人尚未逐项确认。
3. **原因链**：定制 UI 与上游测试入口契约不同；测试未进入目标逻辑，所以不能把它们简单归为“可忽略假红”。l10n 的另一个根因是维护源放错层级。
4. **即时修复**：共享 API 与 parts 文案已恢复；11 项已改为直驱控制器 / 直驱弹窗或对齐键数并通过（见上表），未通过删测试、跳过断言或恢复上游 UI 来凑通过数。
5. **长期治理**：以稳定入口 key 覆盖如意真实用户路径；保留底层并发测试；每次同步执行 parts 重建和关键定制测试。负责人/完成日期待后续验收安排。
6. **影响评估**：服务器切换与账号状态会影响扫码、IAM、授权码、退出及后台重连；无数据库迁移，但账号状态和凭据归属须验证。平台门禁影响 Android/iOS 分流；依赖升级影响编译和运行时；后台服务有耗电/ROM 限制。暂未取得性能基线，不宣称无性能或并发副作用。

## 5. 正式包、密钥与旧文档注意事项

- 已有正式签名材料完成本机备份；**不要因为新工作树没有配置就重建密钥**。本文不复制口令或私钥。
- 本机正式配置位于原工作树 `dsh-Go/app/android/key.properties`，不受 Git worktree 自动复制。使用正式签名须单独确认，配置必须保持忽略并限制权限。
- 原正式包为 `1.0.9 / 11111040`，此前已校验证书 DN `CN=Ruyi AI, OU=Mobile, O=XXT, L=Shanghai, ST=Shanghai, C=CN`，证书 SHA-256：`053343ed671cdd2dac6e6cec1e0b7494dcd1e00bb291d7a8e32d030a7a53adde`。
- 原正式包已按用户当次豁免装入日常机，未卸载或清数据。该豁免不延续到下一次安装；每次先报告设备序列号和型号并确认。
- 构建必须检查签名配置；`runtime/out` 资源只在需要本机功能时才必须（远程包不读 rootfs，见 T22）。编译工具成功不会自动保证资源完整、证书正确。
- `minSdk=26` 时 AGP 可能不生成 v1/JAR 签名；以适用的 v2/v3 校验和平台安装要求判断，不把 v1=false 单独视为故障。
- 桌面入口先通过系统解析，不能硬编码 `LauncherInk`；此前正式包实际解析为 `LauncherMist`。
- **旧文档时效警告**：[signing-setup.md](signing-setup.md) 当前快照仍含“密钥尚未生成/所有 release 都是 debug”的旧描述，与原工作树后续实测不符。它可作操作参考，不可据此重建密钥；正式使用前按实物校验并更新该文档。

## 6. 下一次上游同步的检查清单

### 开始前

- [ ] 确认本地定制基线、上游目标 SHA、工作树状态；把未提交改动与历史提交区分。
- [ ] 使用独立工作树并保留主分支作为隔离基线；检查 `git worktree list` 后命名。
- [ ] 阅读本文及 [remote-connection-plan.md](remote-connection-plan.md)、[design/multi-device-architecture.md](design/multi-device-architecture.md)。历史方案不自动代表当前实现。

### 冲突处理与验证

- [ ] 保留 applicationId、品牌、默认配色、三入口登录、OIDC 回跳、构建期中继、平台能力边界。
- [ ] 同时检查服务器切换、登录、退出、账号凭据归属和后台重连；避免只恢复方法签名而忽略调用路径。
- [ ] l10n 改 parts 再生成；对比定制键是否丢失，检查占位符元数据。
- [ ] 保留上游新增能力的接口与必要导入；两套配对协议分别做契约测试。
- [ ] 测试随产品契约适配，保留原有竞态断言；不能用删除/跳过失败测试替代验证。
- [ ] 核对包版本递增、依赖变化、`runtime/out` 完整性、签名身份；构建前后分别验证。
- [ ] 执行静态分析、IAM/扫码/授权码、登录退出竞态、后台重连、SSH 与平台能力回归；记录未测项目。
- [ ] 真机验证前单独确认目标设备；覆盖升级保数据、浏览器回跳、会话收发和本地运行时。

### 完成条件与回滚

- **合并完成条件**：上述关键测试通过或风险逐项由用户接受；完整正式签名包验收通过；取得提交/合回主线授权。
- **兜底**：预演失败或资料不全时继续使用原已验证版本，不安装调试签名/缺资源 APK；原工作树保持不变。
- **回滚对象与触发**：当前仅独立工作树发生合并。若验证失败，保留现场与差异并停止晋级；如需撤销合并或移除工作树，先确认保全方式及用户授权，本文不提供自动破坏性命令。
- **已安装后的回滚**：后续若发生正式安装，须另行评估 versionCode、签名与数据兼容；旧 APK 不保证可直接降级，不默认卸载。

## 7. 决策与待办闭环

> 任务级的推进状态与阻塞原因见 [TASKS.md](TASKS.md)（`todo` / `doing` / `blocked` / `done`）。本节只记需要判断的决策项，不再重复任务进度。

| 事项 | 分类/状态 | 依据、动作与兜底 | 责任与期限 |
|---|---|---|---|
| 独立工作树、定制优先 | 已确认并执行 | 本轮用户选择；主分支未变 | 用户决策，AI 执行；11-11 |
| 本地二开台账 | 可实现项，已编写 | Git 历史、当前代码、本轮验证记录；不改业务逻辑 | AI 整理；11-11；Commit 待提交 |
| UI 测试适配 | 已完成（11/11），并发单点验证待做 | 7 项改为直驱控制器、1 项改为直驱弹窗（T16）、10 项对齐二开键数（T19）；服务器切换与迟到请求断言保留；A→B→A 的独立复现未新增（T09） | AI 执行，用户确认改法；11-11 |
| `test/remote/` 合并后 47 项失败 | 37 项已修，余 10 项已定性未修 | 对照基线实测 46 项可复现；第 47 项是上游 `cd6c1097` 新用例（基线与树里没有该文件），属定制撞改版；已修 11 项（T16/T19）+ 26 项 golden（T17）；余下 10 项 bootstrap（T18）需沙箱外复核 | AI 定性并修 37 项；用户 11-11 确认 T16/T19/T17 改法 |
| 验收范围收缩为纯远程 | 已确认并落档（T22） | 用户 11-11 决策：只需要远程功能，本机运行时与本机页面沿用原版。只读核查依据：`runtime_bridge.dart` 合并仅 +11 行（`workspaceRecovery` 字段 + setter，全仓零调用、默认 `false`）、`platform_capabilities.dart` 合并前后零差异、`activeHostProvider` 的 local/ssh/relay 三路径独立。兜底：将来启用本机功能时重开 T10 并补 `runtime/out` | 用户决策，AI 落档；11-11 |
| 完整 runtime 与正式签名重打 | runtime 已定范围外；正式签名待确认 | 远程模式不读 rootfs（iOS 定制 `908f8b66` 即 remote-only），故不补运行时产物（T10 `dropped`）；正式签名仍需，缺 `app/android/key.properties`，核对材料兼容性并确认凭证使用后实施 | 用户确认签名流程后处理；日期待定 |
| 合回主线、推送、真机安装 | 合回与推送待授权 | merge commit `124d356e` 已就绪，主线可 ff；推送 `xxt`、真机验收未做，兜底继续原已验证版本 | 用户 11-11 授权「add + commit」，未授权合回与推送 |
| “本次调试签名包直接覆盖正式包并保数据” | 当前产物约束下不可行 | 签名不一致；解除条件是用原正式证书重打完整包，不靠卸载规避 | 用户确认签名流程后处理 |
| UI 测试失败、空白告警 | 未被接受为发布风险 | 本文只记录，不能据此视为用户批准带问题发布；缺 runtime 已按 T22 定为范围外，不在此列 | 验收时逐项处理；日期待定 |

后续修改本台账时，增加日期、代码位置、提交 ID、验证证据、延期原因与用户确认结论。未提交写“待提交”，未验证写“未验证”，不把历史成功移用到新构建。
