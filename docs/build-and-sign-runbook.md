# 本机构建与真机验收执行清单（如意 AI 客户端）

- 更新日期：2026-11-11
- 适用仓库：`dsh-Go`，分支 `ios-ruyi-handoff`
- 适用读者：在这台 Mac 上出 Android 正式包、并在真机完成验收的人
- 定位：**执行清单（Runbook）**，只给顺序、可复制命令与验收判据；原理与完整说明按章节号引用 §5 文档索引，不在此重复
- 安全边界：本文不含明文密码、keystore 内容、个人账号标识；凭证一律由执行者在本机持有

---

## 0. 开始前必读：当前阻断事实

> 以下为 2026-11-11 10:46 实测状态，执行前请先复核，不要按记忆操作。

| # | 事实 | 影响 | 必须动作 |
|---|---|---|---|
| B1 | `~/keys/ruyi-release.jks`（4388 字节）与 `app/android/key.properties`（101 字节、权限 600）**已于 11-11 10:03 生成成功**，`build.gradle.kts` 不再回落 debug 签名 | 密钥已存在，但**备份尚未确认完成**；keystore 一旦丢失，已发布版本将永久无法覆盖升级 | 只补做 §2.1 的「备份」一步，**不要重建密钥** |
| B2 | 11-10 17:31 的旧 `app-arm64-release.apk` 实测证书为 `C=US, O=Android, CN=Android Debug`；该文件**已随 10:16 清空而消失**，但测试机上若残留旧包仍是 debug 签名 | 用正式包直接覆盖会报 `INSTALL_FAILED_UPDATE_INCOMPATIBLE` | 装正式包前仍必须卸载测试机上的旧包（§2.4） |
| B3 | `adb devices` 当前**一台设备都没有**（11-11 10:46 实测，此前连过的日常机 `33325df` → `24122RKC7C` / `miro` / Android 17 也已断开）；测试机 `M2102K1AC`（mars）未连接 | 无设备时 `adb install` 直接失败；而 `miro` 是日常机，误装会清空其上的会话与设置 | 接上测试机并 `adb devices -l` 逐条报出序列号、型号、用途确认；`miro` 一律跳过 |
| B4 | `app/build` 与 `app/.dart_tool` 于 **11-11 10:16 被清空**（`build-apk.sh` 内既无 `flutter clean` 也无 `rm`，系脚本之外的操作所致），当前仓库内**不存在任何 APK** | 直接执行 §2.3 必然报 `FileNotFoundException` / `failed opening zip: I/O error` | 先完整跑完 §2.2 出包，再执行 §2.3 |

**贯穿全程的两条硬规则**：

1. 生成密钥、备份、真机安装、iOS 签名等步骤由**你在本机终端/Xcode 执行**；Agent 不接触明文密码，不代执行设备操作。
2. 任何 `adb install` / `adb uninstall` 之前，先 `adb devices`，逐条报出序列号、型号、用途并确认；`miro` 一律跳过。

**环境前置**（缺失时按项目规则，依赖安装命令由你在本机终端执行）：Flutter `/Users/binny/dev/flutter/bin`、Android SDK `~/Library/Android/sdk`、CocoaPods 1.17.0、Xcode 与命令行工具。

---

## 1. 执行顺序总览

| 步 | 动作 | 执行位置 | 验收判据 | 引用 |
|---|---|---|---|---|
| 1 | 生成 Android 发布密钥 | 本机终端 | `~/keys/ruyi-release.jks` 存在；打印出证书 SHA-256 | §2.1 / `signing-setup.md` §2.1 |
| 2 | 立即备份 keystore 与密码 | 项目之外 | 公司密钥库／离线介质／密码管理器各有一份 | §2.1 / `signing-setup.md` §2.4 |
| 3 | 重打 arm64 正式包 | 仓库根目录 | 脚本尾部输出版本与 APK 路径，无 error | §2.2 / `release.md` §构建号 |
| 4 | 校验签名与包信息 | 本机终端 | 证书 DN 为 `CN=Ruyi AI`；包名 `com.xxt.ai.ruyi`；显示名「如意 AI」 | §2.3 / `signing-setup.md` §2.3 |
| 5 | 测试机卸载旧包并装新包 | 连接测试机后 | `adb install` 返回 Success；App 能启动 | §2.4 / `signing-setup.md` §2.5 |
| 6 | iOS 真机 Release | Xcode 或终端 | 拔线后从主屏幕点图标能启动，界面为中文 | §2.5 / `ios-install-on-device.md` §1.8、§5 |
| 7 | App 内确认中继地址 | 手机 App | 不再提示「中继尚未配置 IAM 单点登录」 | §2.6 / `signing-setup.md` §4.2 |
| 8 | 勾选本文 §3 验收清单 | — | 全部勾完 | §3 |

> 步骤 1→4 为一条链，未通过第 4 步不得进入第 5 步；步骤 5 与 6 相互独立，可按设备可用性调整先后。

---

## 2. 分步命令与判据

### 2.1 生成发布密钥并立即备份（不可逆点）

```bash
# 在任意目录执行；密码不回显、不进 shell history
bash ~/keys/setup-android-signing.sh
```

脚本会生成 `~/keys/ruyi-release.jks`（RSA 4096 / 别名 `ruyi`）、写入 `app/android/key.properties`（权限 600、已被 `app/android/.gitignore:14` 忽略）、打印证书 SHA-256。脚本不存在时按 `signing-setup.md` §2.1 的等价 `keytool` 命令手工生成。

**验收判据**：

```bash
cd /Users/binny/workspace-sdd/mcp-demo/dsh/dsh-Go
ls -l ~/keys/ruyi-release.jks app/android/key.properties
git check-ignore -v app/android/key.properties    # 期望命中 .gitignore
```

**紧接着执行备份（不可跳过）**：把 keystore 与密码／别名存到项目之外。keystore 丢失后所有已发布版本将永久无法覆盖升级，只能让用户卸载重装、数据清零。证书指纹留档命令见 `signing-setup.md` §2.4。

### 2.2 重打正式包

```bash
cd /Users/binny/workspace-sdd/mcp-demo/dsh/dsh-Go
bash tooling/build-apk.sh -- --dart-define=DSH_DEFAULT_RELAY=https://118.196.18.181:8443
```

`DSH_DEFAULT_RELAY` 只影响**默认值**，App 里已保存的地址优先（`hosts_state.dart`）；老用户仍需在 App 内改设置，见 §2.6。构建号、flavor 等约定见 `release.md` §构建号；脚本支持 `--dry-run -f arm64|x64|all`，可在不实际打包的前提下核对命令拼装。

**验收判据**：脚本尾部输出 `dsh-go 1.0.9 (<构建号>, <时间>)` 与 APK 路径，退出码 0。

> 产物目录不会自愈：执行过 `flutter clean`、切换过分支或换过 Flutter 版本后，`app/build` 与 `app/.dart_tool` 都是**空目录**。此时直接跳到 §2.3 只会得到 `FileNotFoundException` 与 `failed opening zip: I/O error`，必须先把本节完整跑完。

### 2.3 校验签名与包信息

```bash
cd /Users/binny/workspace-sdd/mcp-demo/dsh/dsh-Go
APK=app/build/app/outputs/flutter-apk/app-arm64-release.apk
test -f "$APK" && echo "✔ 找到产物" || echo "✘ 产物不存在：先执行 §2.2 出包，本节无法进行"

BT=$(ls -d ~/Library/Android/sdk/build-tools/*/ | sort -V | tail -1)
"$BT/apksigner" verify --print-certs "$APK" | grep -E 'certificate DN|SHA-256'
"$BT/aapt2" dump badging "$APK" | grep -E '^package:|application-label:' | head -2
shasum -a 256 "$APK"
```

**验收判据（四条全部满足）**：

- DN 显示 `CN=Ruyi AI, OU=Mobile, O=XXT, ...`，**不再是** `CN=Android Debug`；
- `package: name='com.xxt.ai.ruyi'`、`application-label:'如意 AI'`；
- 记录 SHA-256 留档，便于后续核对分发包；
- `apksigner verify -v` 显示 **v2 = true、v3 = true**。v1 为 `false` **属预期**：`minSdk = 26`，AGP 对 24+ 自动丢弃 JAR 签名（见 `app/android/app/build.gradle.kts:101` 注释），Android 8.0+ 安装不受影响。

**2026-11-11 10:45 实测基线（可直接用于核对）**：

| 项 | 值 |
|---|---|
| 证书 DN | `CN=Ruyi AI, OU=Mobile, O=XXT, L=Shanghai, ST=Shanghai, C=CN` |
| 证书 SHA-256 | `053343ed671cdd2dac6e6cec1e0b7494dcd1e00bb291d7a8e32d030a7a53adde` |
| 包名 / 版本 | `com.xxt.ai.ruyi` / `1.0.9`（versionCode `11111040`） |
| APK SHA-256 | `c25fb47eeb7e049d1bbd797bf470cd99d41d9504db21f32b5cf3a234f41a5212` |
| 体积 | 204 MB（214.3 MB 十进制） |

> APK 的 SHA-256 每次重打都会变（构建号取构建分钟），只有**证书** SHA-256 才是跨版本稳定的留档对象。

### 2.4 测试机卸载重装

```bash
ADB=/Users/binny/Library/Android/sdk/platform-tools/adb
$ADB devices                       # 逐条报序列号、型号、用途并确认
```

当前日常机 `33325df` / `24122RKC7C` / `miro` **跳过**；测试机 `M2102K1AC`（mars，无线调试 `192.168.1.3:37441`）未连接时先连上并再次核对型号。确认无误后：

```bash
$ADB -s <测试机序列号> uninstall com.xxt.ai.ruyi
$ADB -s <测试机序列号> install app/build/app/outputs/flutter-apk/app-arm64-release.apk
```

**验收判据**：`install` 返回 Success；App 从主屏幕启动；「设置 → 远程访问」可见远程主机入口。

> 卸载会清空该 App 的会话与设置，这是签名变更的必要代价。完整说明与 `INSTALL_FAILED_UPDATE_INCOMPATIBLE` 处理见 `signing-setup.md` §2.5、§4.3。

### 2.5 iOS 真机 Release

```bash
open /Users/binny/workspace-sdd/mcp-demo/dsh/dsh-Go/app/ios/Runner.xcworkspace
```

必须打开 `.xcworkspace`（不是 `.xcodeproj`），否则 CocoaPods 依赖缺失。在 **TARGETS → Runner → Signing & Capabilities** 勾选 Automatically manage signing、选择你自己的 Personal Team、确认 Bundle ID 为 `com.xxt.ai.ruyiapp`；再把 **Edit Scheme → Run → Build Configuration 改为 Release**，选真机后 ⌘R。

命令行等价方式（`signing-setup.md` §3.3）：

```bash
cd /Users/binny/workspace-sdd/mcp-demo/dsh/dsh-Go/app
export PATH="/opt/homebrew/bin:/Users/binny/dev/flutter/bin:$PATH"
flutter devices
flutter run --release -d <设备ID> --dart-define=DSH_DEFAULT_RELAY=https://118.196.18.181:8443
```

**验收判据**：拔线后从主屏幕点图标能启动、界面为中文；若出现英文提示 `In iOS 14+, debug mode Flutter apps can only be launched...`，说明装的是 Debug 包，按 `ios-install-on-device.md` §5 第一条重来。

**已知约束**：免费签名 7 天过期、最多 3 台设备、Release 为 AOT 无热重载；给同事分发需付费账号，见 `ios-install-on-device.md` §2–§3 与 `signing-setup.md` §3.4。

### 2.6 App 内确认中继地址

手机 App：**设置 → 远程访问 → 中继地址**，填 `https://118.196.18.181:8443`。

**验收判据**：不再出现「中继尚未配置 IAM 单点登录」。该提示仅在收到 HTTP 404 时触发（`iam_oidc_client.dart`）；自建中继返回 `401 AUTH_INVALID` 属正常，上游托管 `https://dsh.r2049.cn` 返回 404 才会误报。判据与心跳参数见 `signing-setup.md` §4.2、§4.4。

---

## 3. 验收清单（勾完即完成）

- [x] 1.1 `ruyi-release.jks` 与 `key.properties` 均已生成，后者被 git 忽略（11-11 10:03 生成；`git check-ignore` 命中 `app/android/.gitignore:14`）
- [ ] 1.2 keystore 与密码已备份到项目之外，证书 SHA-256 已留档（指纹见 §2.3 基线表，**备份动作待你确认**）
- [x] 1.3 正式包构建成功，脚本输出版本与 APK 路径（11-11 10:40 `dsh-go 1.0.9 (11111040)`，4m33s）
- [x] 1.4 `apksigner` 显示 `CN=Ruyi AI`；`aapt2` 显示 `com.xxt.ai.ruyi` /「如意 AI」；APK SHA-256 已记录（11-11 10:45 校验通过）
- [ ] 1.5 测试机序列号与型号已报备确认，**未**对 `miro` 执行任何安装/卸载
- [ ] 1.6 测试机卸载旧包后装上新包，App 可启动
- [ ] 1.7 iOS 真机以 Release 运行，拔线后可从主屏幕启动
- [ ] 1.8 App 内中继地址为 `https://118.196.18.181:8443`，不再报 IAM 未配置
- [ ] 1.9 已确认是否需要付费 Apple Developer 账号用于分发（`signing-setup.md` §1 待办 1.7）

> `release.md` §真机验证清单列出的是**应用内更新**的验收项（覆盖安装、断点续传、国产 ROM 拦截页等），与本清单的构建签名验收互补，正式分发前也应单独跑一遍。

---

## 4. 阻断、兜底与回滚

| 情形 | 触发条件 | 动作 |
|---|---|---|
| 只想回到 debug 签名 | 正式签名配置尚未分发 | `mv app/android/key.properties ~/keys/key.properties.bak` 后重新打包，见 `signing-setup.md` §2.6 |
| 安装报签名不一致 | `INSTALL_FAILED_UPDATE_INCOMPATIBLE` | 卸载后重装；注意会清数据，见 §2.4 |
| keystore 丢失 | 不可逆 | 无回滚；只能换 key，已发布版本无法覆盖升级 → 因此 §2.1 备份不可跳过 |
| iOS 拔线后打不开 | Debug 包或免费签名过期 | Release 重装 / 重新 ⌘R，见 `ios-install-on-device.md` §5 |
| 仍报「中继尚未配置 IAM」 | App 连到了上游托管中继 | 改 App 内中继地址，见 §2.6 |
| 本次文档需要回滚 | 内容不适用或引用失效 | 删除本文件即可；不涉及线上、不影响代码与配置 |

**不在本文范围**：iOS 后台长期保持 WebSocket（系统挂起机制限制，沿用「回前台主动重连 + Android 前台服务」）；线上中继镜像切换与部署脚本修订（属独立任务）。

---

## 5. 文档索引

| 文档 | 用途 | 本文引用章节 |
|---|---|---|
| [signing-setup.md](signing-setup.md) | 签字与真机安装操作手册（权威） | §1 待办、§2 Android 签名、§2.4 备份、§2.5 重装、§2.6 回滚、§3 iOS、§4 FAQ |
| [release.md](release.md) | 发版与应用内更新 | §构建号、§签名、§真机验证清单、§发版步骤 |
| [ios-install-on-device.md](ios-install-on-device.md) | iOS 真机安装三条路线 | §1 免费自签、§2 Ad Hoc、§3 TestFlight、§5 常见问题 |
| [tooling/build-apk.sh](../tooling/build-apk.sh) | 唯一出包入口 | 脚本头部 usage 与 `--dry-run` |

---

## 6. 变更记录

| 日期 | 内容 | 责任人 |
|---|---|---|
| 2026-11-11 | 建立本机构建与真机验收执行清单；固化 keystore 未生成、现有包为 debug 签名、日常机禁止安装三条阻断事实 | 待补 |
| 2026-11-11 | 按 10:46 实测状态修正阻断表：B1 密钥已生成（只差备份）、B2 旧 debug 包已随清空消失、B3 adb 无任何设备；新增 B4「产物目录被清空，§2.3 必须先跑 §2.2」，并在 §2.2/§2.3 各加一道前置检查；§2.3 补签名基线与 v1=`false` 属预期的说明；勾选已通过的 1.1/1.3/1.4 | 待补 |
