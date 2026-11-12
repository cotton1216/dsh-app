# 任务推进看板（如意 AI 移动端）

- 更新：2026-11-11
- 作用：只记「谁在推什么、到哪一步、卡在哪」。决策依据、验收证据与回滚边界在 [ruyi-customization-ledger.md](ruyi-customization-ledger.md)，本文引用其章节，不重复抄写。
- 交接入口：[ruyi-handoff-2026-11-11.md](ruyi-handoff-2026-11-11.md)——坐标、构建/装机/产物取证 SOP、踩过的坑。
- 维护：状态变化当场改对应行，不攒批。任务完成即填「凭什么算完成」列的实际证据。
- **验收范围（T22，11-11 用户决策）**：只覆盖**远程功能**（IAM/扫码/授权码登录、中继连接、会话收发、重连、后台保活）。本机运行时与本机页面沿用原版，不验收、不处理相关 golden；远程模式不读 rootfs，故 T10 不再阻塞。

## 状态定义

| 状态 | 含义 | 判定 |
|---|---|---|
| `todo` | 可执行，未开始 | 前置条件已满足，无外部输入也可开工 |
| `doing` | 正在进行 | 已实际动手，且有可中断的中间产物 |
| `blocked` | 卡住，需外部输入 | 卡在哪一列必须写明缺失的具体东西与找谁要 |
| `done` | 已完成 | 凭什么算完成一列必须有可复核的证据，不能写「已处理」 |
| `dropped` | 明确不做 | 写明放弃原因与决策人 |

## 任务表

| ID | 状态 | 任务 | 卡在哪 / 依赖 | 凭什么算完成 | 更新 |
|---|---|---|---|---|---|
| T01 | `done` | 解决上游合并的 23 文件 / 30 冲突块 | — | `git diff --name-only --diff-filter=U` 输出为空 | 11-11 |
| T02 | `done` | 合并 `pubspec.yaml` 版本与依赖，重建 lock | — | 版本取上游 `1.0.15+1`；`flutter pub get` 解析成功，Changed 166 dependencies | 11-11 |
| T03 | `done` | l10n 合并与重新生成 | — | `l10n_merge.py` 输出 63 parts / 6267 keys；`phoneAccentAlipay`、`remoteSelfHostedEmailSignIn`、`remoteSignInWithProvider` 在主 ARB 与 `gen/` 中各 1 处 | 11-11 |
| T04 | `done` | 按定制优先解决 4 处架构分歧 | — | 详见台账 §3；保留三入口登录、`setServer`、平台能力门禁、两套配对协议 | 11-11 |
| T05 | `done` | 补回 `loginWithPassword` 与三个 l10n 键，清空分析报错 | — | `flutter analyze` 0 error / 0 warning / 23 info | 11-11 |
| T06 | `done` | 预演工作树 arm64 编译验证 | — | APK 构建成功，`com.xxt.ai.ruyi` / `1.0.15` / versionCode `11111144` / 46,591,368 字节；IAM OIDC 两文件 13/13 通过 | 11-11 |
| T07 | `done` | 二开台账落盘 | — | `docs/ruyi-customization-ledger.md` 存在，3 相对链接可达，无行尾空白 | 11-11 |
| T08 | `done` | 适配 7 项失败的上游登录测试 | — | 三个文件 **10 pass / 0 fail**（`relay_login_origin` 3、`relay_login_publish` 1、`relay_logout_owner` 6，其中 1 项按注释 dropped）；改法为直驱控制器，未删断言、未放宽判定；`flutter analyze` 仍 0 error / 0 warning | 11-11 |
| T09 | `todo` | 验证登录/退出/服务器切换的并发边界 | 依赖 T08（已完成）；台账 §3 记录的 `_operation` / `_owns` 保护未被单点复现 | 存在能复现「A→B→A 切换后旧请求不得发布结果」的独立测试，且通过 | 11-11 |
| T10 | `dropped` | 打完整运行时正式包 | 用户 11-11 决策：**只用远程功能，本机运行时沿用原版**。本工作树缺 `runtime/out`（原正式包内 rootfs 约 158MB）；远程模式不读 rootfs（iOS 定制 `908f8b66` 即 remote-only、无 on-device runtime），故不补 | —（范围外；远程验收不依赖此项。将来启用本机功能时重开本项） | 11-11 |
| T11 | `done` | 用如意正式证书重打并校验签名 | 密钥配置 `app/android/key.properties` 已就位于本工作树（被 `app/android/.gitignore:14` 忽略，不入库）；**不得重建密钥** | 已用正式证书成功重打两次。最近一次 `1.0.15 (11111824)`，46,649,593 字节，SHA-256 `516608d8…f10f8`；`apksigner verify` 显示 DN `CN=Ruyi AI, OU=Mobile, O=XXT, L=Shanghai, ST=Shanghai, C=CN`、证书 SHA-256 `053343ed…a53adde`、v2/v3 均为 true；`adb install -r` Success 且 `firstInstallTime` 未变（数据保留） | 11-11 |
| T12 | `done` | 提交 merge commit | — | 用户 11-11 授权。`124d356e`，双亲 `83ca3227` + `07ac5715`；2374 文件 / +259,665 −17,563；提交后工作区干净，`flutter analyze` 0 error / 0 warning，被修的 11 项测试 11/11 通过 | 11-11 |
| T21 | `blocked` | 把主线 ff 到 merge commit 并推 `xxt` | 需用户单独授权；`ios-ruyi-handoff` 仍是 `124d356e` 的祖先（`git merge-base --is-ancestor` 为真），可 `git merge --ff-only` | 主线指向 `124d356e`，`xxt/ios-ruyi-handoff` 同步，且 bundle/tag 之外的兜底仍有效 | 11-11 |
| T13 | `blocked` | 真机安装与功能验收 | 需接测试机 `M2102K1AC` 并确认序列号；`miro` 日常机每次安装都需单独豁免 | 登录、中继连接、会话收发、后台重连在目标机型逐项记录结果 | 11-11 |
| T14 | `todo` | 清理整批暂存的空白告警 | 1678 条（1642 缩进空白、35 行尾空白、1 EOF 空行），来源未逐项归因；不可整批自动清理，需先分类 | 告警数降到 0，或逐条归类为「上游原样保留」并记录 | 11-11 |
| T15 | `todo` | 修订 `docs/signing-setup.md` 的过期陈述 | 该文档仍写「密钥未生成 / release 都是 debug」，与原工作树实测不符；改动他人文档需确认范围 | 状态表与实物一致，且不丢失原有操作步骤 | 11-11 |
| T16 | `done` | 改写 `relay_login_submit_test.dart`（1 项） | — | 用户 11-11 决定「直驱弹窗、保留原语义」。测试改为宿主页按钮调 `showSelfHostedLogin` 打开弹窗，绕开已下线的入口文案；三条断言（忙碌期第二次提交被忽略、服务器选择不变、新弹窗能提交）原样保留，未删未放宽。`1 pass / 0 fail` | 11-11 |
| T17 | `done` | 让 26 项 golden 可复现 | 定性修正：不是「26/26 仅字形边缘」，而是 6 张（`host_key_dialog_*`/`host_sheet_*`/`remote_network_details_*`）Linux 逐像素一致、20 张是真内容差异（品牌 DSH→如意 AI、`PageFrame.canPop` 返回按钮、登录卡片 GitHub/知乎/Google→IAM/扫码/授权码、顶栏 logo、副标题文案、分组标题）。修法 = CI 等价容器（ubuntu-24.04 + 3.47.7 + pinned Noto）内 `--update-goldens` 重画 20 张（用户授权）+ `_skipOffLinux` 非 Linux 跳过 + `dsh/links` 通道 mock 根除残留 Timer | Linux `+26 All tests passed`；非 Linux `+0 ~26 skipped`；`flutter analyze` 零新增；20 张逐张三联图审查均为真内容变化，无光栅化噪声 | 11-11 |
| T18 | `todo` | 让 `remote_bootstrap_test.dart`（10 项）在 Agent 沙箱外可跑 | 已实证：测试把 `command -v mkdir` 的结果软链进受限 PATH，本沙箱里那是 `#!/usr/bin/env sh` 包装脚本，`env sh` 找不到 → `mkdir -p` 失败 → `DSHAPP nodir` / 退出码 70；普通终端指向 `/bin/mkdir` 实体二进制 | 用户本机终端跑一次该文件，10/10 通过即可关闭 | 11-11 |
| T19 | `done` | 修 `ssh_secret_load_edits_test.dart`（10 项） | — | 期望值改为 4（`password` / `privateKey` / `passphrase` / `backendToken`），并新增「`readKeys` 去重后长度 == `reads`」断言锁住「每个键只读一次」；`10 pass / 0 fail`，未改产品代码 | 11-11 |
| T20 | `todo` | 邮箱模式已是 UI 不可达的死通路 | 11-11 用户决定「先记录，不动代码」：`RemoteScreen` 只剩 IAM / 扫码 / 授权码三入口，`showSelfHostedLogin(codeMode: false)` 无调用方，但仍可被 T16 直驱。删不删留到合回主线时单独决策 | 要么补回入口，要么删除 `_login` 的邮箱分支与相关 l10n 键并更新 T16 测试 | 11-11 |
| T22 | `done` | 验收范围收缩为纯远程 | 用户 11-11 决策：只需要远程功能，本机运行时与本机页面沿用原版。依据（只读核查）：`runtime_bridge.dart` 合并仅 +11 行且 `setWorkspaceRecovery` 全仓零调用、默认 `false`；`platform_capabilities.dart` 合并前后零差异；`activeHostProvider` 的 local/ssh/relay 三路径独立，只连远程时本机运行时不被实例化 | 验收只覆盖 IAM/扫码/授权码登录、中继连接、会话收发、重连、后台保活；本机功能不验收、本机相关 golden 不处理 | 11-11 |
| T23 | `todo` | 重连慢：先量再改 | 已有 debug + iOS 模拟器 + 本机 LAN 三次冷启动读数（`link.open`→`link.connected` = **2.76/2.74/2.75s**）：`host.list` **1018/1021/999ms**、漏斗 606/619/654ms（control 158–174 + p2p lan 416 + noise 109）、`describe` **1008/1011/1011ms**。网络基线已排除：ping **8.4ms**、`curl` 到中继 total **33–51ms**、未授权 `/api/v1/devices` **37–93ms** ⇒ `host.list` 的 1s 里约 970ms 不在网络/服务端入口。`describe` 是在 **LAN p2p** 上测的，热态同一会话仅 **22ms**（后台恢复整段 764ms）⇒ 两个 1s 都是**每进程冷启的首次调用成本**，不是路径延迟。退避不是原因（单测 `e100d658` 已锁：`resolves==1`、`connects==0`）。`host.list` 与隧道建立**严格串行**（+1018ms 后才 `connect.begin`） | 三件事：① **剥离 JIT 混淆**——iOS 模拟器只能 debug，需真机 release 或 Android release APK 复测这两个 1s 是否仍在（决定值不值得改）；② 四组慢场景仍缺三组（飞行模式 / Wi-Fi↔蜂窝 / Host 断网），模拟器做不到蜂窝与 ICMP 断网；③ 若 1s 属实，唯一有收益的方向是**并行化/预热 `host.list` 与隧道建立**，漏斗与退避不在这条关键路径；SOP 见交接文档 §10 | 11-11 |

## 与台账的分工

| 文档 | 回答的问题 | 什么时候改 |
|---|---|---|
| 本文件 | 现在有什么要做、卡在哪、算不算完成 | 任务状态变化时 |
| [ruyi-customization-ledger.md](ruyi-customization-ledger.md) | 为什么这么改、改了什么、验证到什么程度、怎么回滚 | 决策、验收证据、风险边界变化时 |

同一事实只在一处维护：本文件的「凭什么算完成」指向证据位置，不复制证据正文。

## 变更记录

| 日期 | 变更 | 操作人 |
|---|---|---|
| 2026-11-11 | 建立看板，迁入合并任务 T01–T07 与待办 T08–T15 | AI 助手 |
| 2026-11-11 | T08 置 `done`（10 pass / 0 fail）；新增 T16–T19 记录 `test/remote/` 47 项既有失败的分类 | AI 助手 |
| 2026-11-11 | T16 / T19 置 `done`（`test/remote/` 从 318 pass / 47 fail 变为 **329 pass / 7 skip / 36 fail**）；新增 T20 记录邮箱模式死通路 | AI 助手 |
| 2026-11-11 | T12 置 `done`（merge commit `124d356e`）；新增 T21 记录「主线 ff + 推 xxt」待授权；「已知失败池」按基线实测（237/7/46）更正 47 项的归因 | AI 助手 |
| 2026-11-11 | T17 置 `done`：26 项 golden 定性修正（6 张逐像素一致 + 20 张真内容差异），CI 等价容器重画 20 张 + 非 Linux skip + `dsh/links` mock；Linux 26/26 通过 | AI 助手 |
| 2026-11-11 | 新增 T22（验收范围收缩为纯远程）；T10 由 `blocked` 置 `dropped`（远程不读 rootfs）；334 张本机页面 golden 标注为范围外 | AI 助手 |
| 2026-11-11 | 新增交接文档 `ruyi-handoff-2026-11-11.md`（`5ec9419b` 文案动态域名、`f8f7c34c` 构建脚本默认注入自建中继）；`test/remote/` 实测复核为 329 / 33 / 10 | AI 助手 |
| 2026-11-11 | 新增 T23：重连计时探针 `RelayTrace`（`DSH_RELAY_TRACE` 编译期开关，默认零输出）已落四处打点；T11 由 `blocked` 置 `done`：密钥配置已就位，正式证书重打两次并校验通过（此前「缺 key.properties」的阻塞理由已不成立） | AI 助手 |
| 2026-11-12 | T23 补记冷启实测与网络基线：2.75s 里两段各约 1s（`host.list` / `describe`）且均非网络（ping 8.4ms、中继 total 33–51ms），热态 `describe` 仅 22ms ⇒ 定性为每进程首次调用成本；同时证明 `host.list` 与隧道建立严格串行。删掉「重试嫌疑」：`e100d658` 单测锁住未登录失败只试一次（`resolves==1` / `connects==0`） | AI 助手 |

## 已知失败池（不阻塞 T01–T08，但未验收）

`test/remote/` 全目录：合并后、修 T16/T19 之前是 318 / 7 / 47；修完 T16/T19 是 329 / 7 / 36；T17 把 26 项 golden 改为「Linux 重画 + 非 Linux skip」后，这 26 项在非 Linux 主机从 fail 变 skip，**11-11 18:45 实跑为 329 pass / 33 skip / 10 fail**（33 = 7 + 26），失败只剩 `remote_bootstrap_test` 的 10 项。

**归因已用对照实验复核过两次，第一次记的数不准，以这里为准**：同一条命令在合并前基线 `dsh-Go`（`83ca3227`）上跑，实际是 **237 pass / 7 skip / 46 fail**（11-11 15:0x 复核）。所以 47 项里：

- **46 项是既有失败**，基线可逐一复现（26 golden + 10 bootstrap + 10 secret）；
- **1 项是本次合入的上游新用例**：`relay_login_submit_test.dart` 由上游 `cd6c1097`（2026-11-07「忙碌时按完成键不再重复提交」）新增，基线里没有这个文件；它红是因为我们下线了邮箱入口，属「定制与上游新用例冲突」，不是既有债。已按 T16 改写通过。

基线通过数只有 237 而不是 318，是因为这次合并带进来约 82 个新测试文件/用例，不是回归。

剩下 10 项固定落在 `remote_bootstrap_test`（T18，Agent 沙箱的 `sh` 包装脚本问题），**需要在沙箱外用 CI 同款环境复核后才能判定真假**，不要在这里当回归重查。26 项 golden 已按 T17 关闭（见 T17 条目与台账 §4）。

**范围外（T22，11-11 用户决策）**：全量 golden 扫描另有 **334 张失败**（254 张为「返回按钮/品牌如意 AI」同源，其余散在 `shell/`、`chat/`、`settings/`、`launch/` 等本机页面）。按「只验收远程、本机沿用原版」的决策，这批**不重画、不处理**，也不计入验收口径。
