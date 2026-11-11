# dsh-Go 上游合并预演：交接文档

- 更新：2026-11-11 18:40（GMT+8）
- 读者：接手这份工作树的人或智能体
- 文档性质：怎么接、怎么做、坑在哪。**不表示已合主线、已推送或已发布。**
- 任务状态看 [TASKS.md](TASKS.md)，决策与验收证据看 [ruyi-customization-ledger.md](ruyi-customization-ledger.md)。本文只补它们不回答的三件事：坐标、操作、前车之鉴。

## 0. 接手前必须知道的六件事

1. **代码不在主线。** 在独立工作树 `wt-merge-upstream-main`、分支 `merge/upstream-main`，HEAD `f8f7c34c`。主线 `ios-ruyi-handoff`（`83ca3227`）未动，仍是 merge commit 的祖先，可 `--ff-only`。
2. **验收范围是纯远程**（T22，用户 11-11 决策）。本机运行时与本机页面沿用原版，**不验收、不改、不重画相关 golden**（另有 334 张本机页面 golden 属范围外）。
3. **未推送、未合主线。** `merge/upstream-main` 只存在于本机；T21「ff 主线 + 推 xxt」需用户单独授权。
4. **中继默认值已经固化。** 任何一次 `tooling/build-apk.sh` 都会带 `--dart-define=DSH_DEFAULT_RELAY=https://118.196.18.181:8443`，不用再手写；漏写曾导致包静默回落上游托管 `dsh.r2049.cn`。
5. **密钥不进仓库。** `app/android/key.properties` 由用户本机提供，未入库；不要重建密钥、不要在文档/日志/命令里打印口令或私钥。
6. **miro 是用户的日常机**（`33325df` / `24122RKC7C`）。每次安装前先报序列号与型号并等确认；当前装着 `1.0.15 (11111824)` 正式签名包。

## 1. 坐标

| 项目 | 值 |
|---|---|
| 预演工作树 | `/Users/binny/workspace-sdd/mcp-demo/dsh/wt-merge-upstream-main` |
| 预演分支 / HEAD | `merge/upstream-main` / `f8f7c34c` |
| 定制基线 | `ios-ruyi-handoff`，`83ca3227` |
| merge commit | `124d356e`（双亲 `83ca3227` + `07ac5715`） |
| 合入的上游 | `07ac5715`（不是持续有效的"最新版"） |
| 主线工作树 | `dsh/dsh-Go`（**不要在此动手**） |
| 远端 | `origin` = 上游 GitHub；`xxt` = 内网 GitLab；`me` = 公开仓，用户 11-11 决定不推 |
| 已装产物 | `app/build/app/outputs/flutter-apk/app-arm64-release.apk`，`1.0.15 (11111824)`，46,649,593 字节，SHA-256 `516608d8…7f10f8` |

## 2. 本轮新增的两个提交

| 提交 | 内容 | 为什么 |
|---|---|---|
| `5ec9419b` | `remoteRestoreServer` 改 `{host}` 占位符，调用点传 `defaultRelayHost` | 原来写死 `dsh.r2049.cn`。默认值改成自建后，这行按钮仍在告诉用户错误地址，且点完确实回落到自建地址——文案与行为互相矛盾 |
| `f8f7c34c` | `build-apk.sh` 默认注入中继；新增 `--relay` / `--no-relay-define` | 手写 define 漏一次不会报错，包会静默连上游。本轮就这么漏了一次，靠解包 `libapp.so` 才发现 |

两者都是增量修复，可单独 `git revert`，与合并结果无耦合。

## 3. 构建

唯一入口是 `tooling/build-apk.sh`，`cd` 到工作树根目录：

```bash
export PATH="$HOME/dev/flutter/bin:$PATH"          # 3.47.7，与 CI 一致
export ANDROID_HOME="$HOME/Library/Android/sdk"
export ANDROID_SDK_ROOT="$ANDROID_HOME"
unset HTTP_PROXY HTTPS_PROXY ALL_PROXY http_proxy https_proxy all_proxy

bash tooling/build-apk.sh --keep-daemon            # 约 3–4 分钟
```

- **不用再传 `--dart-define=DSH_DEFAULT_RELAY`**；脚本默认就是自建中继。临时换地址 `--relay https://其它地址:端口`；上游/对齐构建要彻底不带这个 define 用 `--no-relay-define`。
- 少设 `ANDROID_HOME` 会以 `No Android SDK found` 或 `aapt2 not found` 收场，跟签名、依赖都无关。
- versionCode = 构建分钟（`tooling/build_number.py`，固定 UTC+8），必然递增，覆盖安装靠它。
- `--dry-run` 先看命令，不会构建。

## 4. 装机

```bash
ADB=$ANDROID_HOME/platform-tools/adb
$ADB devices -l                                    # 先确认序列号与型号
$ADB -s 33325df install -r app/build/app/outputs/flutter-apk/app-arm64-release.apk
$ADB -s 33325df shell am start -W -n com.xxt.ai.ruyi/io.github.ccch1mneyyy.dsh_app.LauncherMist
```

- **启动活动是 `io.github.ccch1mneyyy.dsh_app.LauncherMist`**，不是 `com.xxt.ai.ruyi.MainActivity`——猜包名会得到 `Error type 3: Activity class does not exist`。
- 覆盖安装成功判据：`dumpsys package com.xxt.ai.ruyi` 里 `versionCode` 变成新值、`lastUpdateTime` 变、`firstInstallTime` **不变**（数据保留）。
- 签名不一致就去查证书，**不要用卸载清数据掩盖**——那会丢掉用户的账号与会话。

## 5. 产物取证

```bash
BT=$(ls -d $ANDROID_HOME/build-tools/* | sort -V | tail -1)
$BT/aapt2 dump badging app/build/app/outputs/flutter-apk/app-arm64-release.apk | head -1
$BT/apksigner verify --print-certs app/build/app/outputs/flutter-apk/app-arm64-release.apk
$BT/apksigner verify -v app/build/app/outputs/flutter-apk/app-arm64-release.apk | grep scheme
shasum -a 256 app/build/app/outputs/flutter-apk/app-arm64-release.apk
```

正式证书应为 DN `CN=Ruyi AI, OU=Mobile, O=XXT, L=Shanghai, ST=Shanghai, C=CN`、SHA-256 `053343ed…a53adde`，v2/v3 均 true（minSdk 26 下 v1=false 正常）。

**验证中继真的编进包里**（这一条是本节课的重点）：

```bash
unzip -o -q .../app-arm64-release.apk "lib/arm64-v8a/libapp.so" -d /tmp/apkchk
python3 - <<'EOF'
data = open('/tmp/apkchk/lib/arm64-v8a/libapp.so','rb').read()
print('origin:', b'118.196.18.181:8443' in data)
print('上游域名残留:', b'r2049' in data)
EOF
```

判据：`origin` 为 True、`r2049` 为 **False**。传了 define 后 `String.fromEnvironment` 的 `defaultValue` 被常量折叠，上游域名在整个 `.so` 里会彻底消失——这比"我传了参数"可信得多。

**编码坑**：Dart AOT 里中文按 **UTF-16LE** 存。用 `grep` 按 UTF-8 搜"改回默认服务器"一定搜不到，会误判成没编进去；ASCII（域名、URL）才是原样字节。

## 6. 测试

```bash
cd app
DSH_TEST_FONT_DIR=/Users/binny/dev/fonts/noto-cjk flutter test test/remote/
```

- 本机实测（11-11 18:45，非 Linux）：**329 pass / 33 skip / 10 fail**，10 项全部落在 `remote_bootstrap_test.dart`。33 个 skip 是 T17 的 26 张 golden 加原有 7 项。
- 那 10 项是**沙箱环境性**失败：测试把 `command -v mkdir` 的结果软链进受限 PATH，本机沙箱里那是 `#!/usr/bin/env sh` 包装脚本，`env sh` 找不到 → 退出码 70。普通终端跑一次就该过（T18）。**不要当回归重查。**
- 换 Flutter SDK 前必须挪走 `app/.dart_tool/hooks_runner`，否则 `Invalid SDK hash`。
- 构建脚本自测：`python3 -m unittest discover -s tooling -p 'test_build_number.py'`，17/17。

## 7. 待办

| 事项 | 状态 | 说明 |
|---|---|---|
| T21 合主线 + 推 `xxt` | 待授权 | 在主线工作树 `git merge --ff-only merge/upstream-main`——**目标以该分支当前 HEAD 为准**（写本文时为 `95cf0f09`，文档类提交后已前移到 `712a67a6`，照抄旧哈希会漏提交）。工作树之外的动作，需用户点头 |
| 手机端确认中继 | **未验** | 已保存的地址优先于新默认值。需要在 App 内点一次「改回默认服务器 118.196.18.181」才会落到自建 |
| T18 bootstrap 10 项 | 待用户终端 | 沙箱外跑一次即可判定 |
| T13 真机功能验收 | 待做 | IAM / 扫码 / 授权码登录、中继连接、会话收发、重连、后台保活，逐项记录 |
| T09 A→B→A 并发 | 待做 | `_operation` / `_owns` 保护仍缺独立复现测试 |
| T14 空白告警 1678 条 | 待分类 | 不可整批自动清理 |
| T15 `signing-setup.md` 过期陈述 | 部分已修 | §2.3 的打包命令已随 `f8f7c34c` 更新；其余「密钥未生成」类陈述待核 |
| T20 邮箱死通路 | 待决策 | `showSelfHostedLogin(codeMode: false)` 已无生产调用方，删不删留到合主线时定 |
| T11 看板状态 | **已同步** | 看板已置 `done`，附重打尺寸/哈希/签名 DN 与装机结果 |

## 8. 会重复踩的坑

- **macOS 的 `grep` 不支持 BRE `\|`。** 写 `grep "A\|B"` 会静默返回空、退出码 1，看着像"没有匹配"。用 `grep -E`。
- **l10n 只能走生成链。** 源在 `app/lib/l10n/parts/*.arb`，跑 `app/tool/l10n_merge.py`（注意在 `app/` 下，不是根目录的 `tool/`），它合并出 `app_{zh,en}.arb` 再 `gen-l10n`。手改 `app_*.arb` 或 `gen/*.dart` 会被下次生成覆盖。
- **已保存的中继地址优先。** `ref.watch(relayServerProvider) ?? defaultRelayServer`——改默认值不会覆盖老用户的既有设置，UI 上必须手动清一次。
- **release 包非 debuggable**，`adb shell run-as` 读不到 SharedPreferences，无法旁路取证中继配置；只能看 UI 或解包 `.so`。
- **多设备必须 `-s <序列号>`**，否则 adb 报 `more than one device`。

## 9. 回滚

- 只想撤本轮修复：`git revert f8f7c34c 5ec9419b`，合并结果不受影响。
- 想撤整个预演：主线 `ios-ruyi-handoff` 从未指向 `124d356e`，丢弃本工作树即可，主线不受影响。
- 手机侧回滚：装回上一版正式包（`11111803` 及更早），`install -r` 会因 versionCode 更低而拒绝，需要先卸载——**会丢数据**，只在用户明确同意时做。

## 10. 重连计时怎么测（11-11 新增）

「重连慢」一直只有体感没有数字，所以先量再改。`RelayTrace` 是**编译期开关**的探针，默认构建一行都不打印。

```bash
# 一次性诊断包（不要发出去）
bash tooling/build-apk.sh -- --dart-define=DSH_RELAY_TRACE=true
adb -s M2102K1AC install -r app/build/app/outputs/flutter-apk/app-arm64-release.apk
adb -s M2102K1AC logcat -c
adb -s M2102K1AC logcat -s flutter | grep RELAYTRACE
```

复现四组，每组只做一件变量：① 飞行模式 10 秒再关；② 后台压 2 分钟再回来；③ Wi-Fi ↔ 蜂窝互切；④ 拔 Host 侧网线。

读法——每行的两个数回答不同问题：

| 记号 | 含义 | 用来判断 |
|---|---|---|
| `#N` | 周期号，`BEGIN` 起算 | 两条链路同时重连时靠它区分（单进程只有一个时钟） |
| `+Xms` | 距本周期起点 | **用户实际等了多久** |
| `ΔXms` | 距上一行 | **这一段吃了多少** |
| `note`（无偏移） | 周期外的事件 | 网络切换／前台恢复，可当锚点前一行 |

阶段名与代码一一对应，别猜：

| 日志 | 位置 |
|---|---|
| `BEGIN kick` / `retry` / `link.open` / `carrier.reopen` | 四个用户可感起点：`relay_backend.dart` `kick`/`retry`/`_run`、`tunnel_carrier.dart` `_openSession` |
| `health.dead` | `tunnel_carrier.dart` `_check`（`sinceInbound` 只是下界，任何入站帧都会重置它） |
| `account.token.*` / `account.descriptor.*` | `remote_account.dart` `_openHostSessionOnce`：两笔 HTTPS |
| `funnel.route` / `control#1·#2` / `p2p.*` / `turn.*` / `relay.connect.begin` | `remote_account.dart` `_connectTransport`：传输漏斗，三次开控制通道夹两次 ICE |
| `noise.*` / `describe.*` / `account.ready` | 同上，Noise 握手、能力探测；`account.ready` 附 `setup=`（**不含**首次信任弹窗的人工时间，与 `+` 口径不同） |
| `backoff.wait` / `backoff.skip` / `attempt.fail` | `relay_backend.dart` 应用层双层退避 |
| `relay.state` / `link.connected` | 中继客户端状态机与落定 |

预期待验证（**不要当结论**）：蜂窝下 `p2p.fail` 应≈`directTimeout`（8s）、`turn.fail` 同理，两段加三次 `control#` 就是漏斗的主要开销；`health.dead` 的 `sinceInbound` 应在 25–50s 量级。

注意：只在 Android release 可见（iOS release 的 stdout 不进 Console）；日志含主机 id 前 8 位与传输模式，不含令牌、密钥、IP；`attempt.fail` 刻意只打 `kind` + `diagnosticCode` + `detail`，不打带主机名的 UI 文案。测完记得重打不带 define 的正式包。
