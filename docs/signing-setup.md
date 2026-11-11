# 签字与真机安装操作手册（如意 AI 客户端）

- 更新日期：2026-11-11
- 适用仓库：`dsh-Go`，分支 `ios-ruyi-handoff`
- 读者：需要出 Android 正式包、或在 iPhone 上装包的人
- 范围：只讲「签名 + 安装」。Android 完整发版流程见 [release.md](release.md)，iOS 免费账号细节见 [ios-install-on-device.md](ios-install-on-device.md)。

---

## 0. 当前状态速览（2026-11-11，本次核验）

| 项 | 状态 | 依据 |
|---|---|---|
| Android 包名 | `com.xxt.ai.ruyi` | `app/android/app/build.gradle.kts:42` |
| Android 显示名 | 如意 AI | `app/android/app/src/main/AndroidManifest.xml:51` |
| Android 发布签名 | **未配置**，当前所有 release 包都是 debug 签名 | `app/android/key.properties` 不存在；`build.gradle.kts:110` 回落 `signingConfigs.getByName("debug")` |
| iOS Bundle ID | 已补回 `com.xxt.ai.ruyiapp` | `project.pbxproj` 三处 Runner target；`xcodebuild -showBuildSettings` 已能读回 |
| iOS 开发者团队 | 本地 Xcode 选择的个人 Team（不固化入仓库） | Xcode 缓存 `isFreeProvisioningTeam = 1` |
| iOS 分发能力 | 仅 development 签名 | 钥匙串无 iOS Distribution 证书 |
| Android 发布密钥 | 脚本已就位，keystore **尚未生成** | `~/keys/setup-android-signing.sh` 存在；`~/keys/ruyi-release.jks` 不存在 |

---

## 1. 待办清单（按顺序勾）

- [ ] **1.1** 生成 Android 发布密钥（§2.1）
- [ ] **1.2** 备份 keystore 与密码（§2.4）
- [ ] **1.3** 重新打包并用 `apksigner` 校验签名（§2.3）
- [ ] **1.4** 测试机卸载旧包后安装新包（§2.5）
- [ ] **1.5** Xcode 里选 Personal Team，真机跑 Release（§3.2–3.3）
- [ ] **1.6** App 内确认中继地址为 `https://118.196.18.181:8443`（§4.2）
- [ ] **1.7** 需要给同事时，先确认是否有付费开发者账号（§3.4）

预计耗时：1.1–1.4 约 30 分钟（含一次 Gradle 打包 3–4 分钟）；1.5–1.6 约 40 分钟（首次真机编译 5–15 分钟）。

---

## 2. Android 发布签名

### 2.1 生成密钥

已有脚本：`~/keys/setup-android-signing.sh`（权限 700）。直接执行：

```bash
bash ~/keys/setup-android-signing.sh
```

脚本行为：

1. 提示输入两次密码（`read -s`，不回显、不进 shell history），至少 6 位；
2. 用 `keytool` 生成 `~/keys/ruyi-release.jks`（RSA 4096 / 10000 天 / PKCS12，别名 `ruyi`）；
3. 写入 `app/android/key.properties`（`storeFile` 用绝对路径，文件权限 600）；
4. 打印证书 SHA-256 供核对。

如果脚本不存在（换机器了），手动执行等价命令：

```bash
mkdir -p ~/keys && chmod 700 ~/keys
keytool -genkeypair -v \
  -keystore ~/keys/ruyi-release.jks \
  -alias ruyi \
  -keyalg RSA -keysize 4096 -validity 10000 \
  -storetype PKCS12 \
  -dname "CN=Ruyi AI, OU=Mobile, O=XXT, L=Shanghai, ST=Shanghai, C=CN"
```

然后手写 `app/android/key.properties`：

```properties
storeFile=/Users/binny/keys/ruyi-release.jks
storePassword=你设的密码
keyAlias=ruyi
keyPassword=你设的密码
```

> `storeFile` 必须绝对路径。`build.gradle.kts:94` 用 `file(it)` 相对 `app/android/app` 解析，写相对路径会找不到文件。
> 该文件已被 `app/android/.gitignore:14` 忽略，不会误提交。

### 2.2 确认配置生效

```bash
cd /Users/binny/workspace-sdd/mcp-demo/dsh/dsh-Go
export PATH="/Users/binny/dev/flutter/bin:/opt/homebrew/bin:$PATH"
export ANDROID_HOME="$HOME/Library/Android/sdk"
ls -l app/android/key.properties          # 期望 -rw-------
git check-ignore -v app/android/key.properties   # 期望命中 .gitignore:12
```

### 2.3 重新打包并校验

```bash
bash tooling/build-apk.sh
```

`tooling/build-apk.sh` 现在会**自动注入** `--dart-define=DSH_DEFAULT_RELAY=https://118.196.18.181:8443`（见脚本头注释），不用再手写，漏写也不会再静默落到上游托管中继。临时换地址用 `--relay URL`，上游/对齐构建想彻底不带这个 define 用 `--no-relay-define`（或 `DSH_DEFAULT_RELAY=`）。

预期脚本尾部输出 `dsh-go 1.0.9 (<构建号>, <时间>)` 与 APK 路径。

校验三件事：

```bash
BT=$(ls -d /Users/binny/Library/Android/sdk/build-tools/*/ | sort -V | tail -1)
APK=app/build/app/outputs/flutter-apk/app-arm64-release.apk

# 1) 签名不再是 CN=Android Debug
"$BT/apksigner" verify --print-certs "$APK" | head -3

# 2) 包名与显示名
"$BT/aapt2" dump badging "$APK" | grep -E "^package:|application-label:" | head -2

# 3) 哈希留档
shasum -a 256 "$APK"
```

通过标准：

- 证书 DN 显示 `CN=Ruyi AI, OU=Mobile, O=XXT, ...`（不再是 `C=US, O=Android, CN=Android Debug`）；
- `package: name='com.xxt.ai.ruyi'`、`application-label:'如意 AI'`。

### 2.4 立即备份（不可跳过）

把下面两样东西存到**项目之外**（公司密钥库、离线介质、密码管理器）：

1. `~/keys/ruyi-release.jks`
2. keystore 密码与别名 `ruyi`

**这是不可逆点**：keystore 丢失后，所有已发布的「如意」版本将永久无法覆盖升级，只能让用户卸载重装、数据清零。

建议同时记下证书指纹，便于日后核对：

```bash
keytool -list -v -keystore ~/keys/ruyi-release.jks -alias ruyi | grep SHA256
```

### 2.5 测试机重装

现有测试机上装的是 **debug 签名**的 `com.xxt.ai.ruyi`。换正式签名后签名不一致，直接覆盖会报 `INSTALL_FAILED_UPDATE_INCOMPATIBLE`，必须先卸载：

```bash
ADB=/Users/binny/Library/Android/sdk/platform-tools/adb
$ADB devices                                   # 先确认设备序列号与型号
$ADB -s <序列号> uninstall com.xxt.ai.ruyi
$ADB -s <序列号> install app/build/app/outputs/flutter-apk/app-arm64-release.apk
```

> 卸载会清空该 App 的会话与设置。按项目规则，安装前需先报设备序列号与型号并确认，不要装到日常机。

### 2.6 回滚

- 想暂时回到 debug 签名：`mv app/android/key.properties ~/keys/key.properties.bak`，重新打包即可。
- 已发布之后**不能**回滚签名（换 key 等于换身份），只能走版本升级。

---

## 3. iOS

### 3.1 Bundle ID 已修复（2026-11-10）

此前 `project.pbxproj` 的 Runner target 三处 `PRODUCT_BUNDLE_IDENTIFIER` 被删空，导致 `flutter build ios` 打印 `Building $(PRODUCT_BUNDLE_IDENTIFIER)`、产物 Info.plist 没有该键、签名必失败。现已补回：

| 配置 | 行号 |
|---|---|
| Profile | `project.pbxproj:497` |
| Debug | `project.pbxproj:685` |
| Release | `project.pbxproj:711` |

验证：

```bash
cd /Users/binny/workspace-sdd/mcp-demo/dsh/dsh-Go
xcodebuild -showBuildSettings -workspace app/ios/Runner.xcworkspace \
  -scheme Runner -configuration Release 2>/dev/null \
  | grep -E '^ *(PRODUCT_BUNDLE_IDENTIFIER|CODE_SIGN_STYLE) '
```

期望：

```
CODE_SIGN_STYLE = Automatic
PRODUCT_BUNDLE_IDENTIFIER = com.xxt.ai.ruyiapp
```

> `DEVELOPMENT_TEAM` 由本地 Xcode 注入、仓库不固化，因此本校验不检查该键；如需核对请在本地 `xcodebuild -showBuildSettings` 输出中查看。

### 3.2 Xcode 首次签名（只做一次）

```bash
open /Users/binny/workspace-sdd/mcp-demo/dsh/dsh-Go/app/ios/Runner.xcworkspace
```

> 必须打开 `.xcworkspace`，不是 `.xcodeproj`，否则 CocoaPods 依赖缺失。

1. 左侧选 **Runner** → TARGETS → Runner → **Signing & Capabilities**
2. 勾上 **Automatically manage signing**
3. Team 选你自己的 Personal Team（免费个人账号）
4. Bundle Identifier 确认是 `com.xxt.ai.ruyiapp`

若报 `Failed to register bundle identifier ... cannot be registered to your development team`，说明该 ID 已被公司开发者账号占用，免费个人账号无法注册。改成个人唯一值（例如 `com.xubin.ruyi`），并同步修改：

- `project.pbxproj` 三处 `PRODUCT_BUNDLE_IDENTIFIER`
- `RunnerTests` 三处（`.RunnerTests` 后缀）
- `Info.plist:29` 的 `CFBundleURLName`
- 服务端 IAM 的 OIDC 客户端回调白名单（`dshgo://auth/callback` 与 Bundle ID 无直接关系，但 App ID 变了要同步确认）

### 3.3 装到真机（Release 编译）

Debug 编译的包**拔线后无法从主屏幕启动**，会显示 `In iOS 14+, debug mode Flutter apps can only be launched from Flutter tooling...`。真机验收必须用 Release：

方式一（Xcode）：

1. **Product → Scheme → Edit Scheme… → Run → Build Configuration 改成 Release**
2. 顶部设备选你的 iPhone，⌘R

方式二（命令行，需 CocoaPods 在 PATH）：

```bash
cd /Users/binny/workspace-sdd/mcp-demo/dsh/dsh-Go/app
export PATH="/opt/homebrew/bin:/Users/binny/dev/flutter/bin:$PATH"
flutter devices                     # 记下真机 ID
flutter run --release -d <设备ID> \
  --dart-define=DSH_DEFAULT_RELAY=https://118.196.18.181:8443
```

注意：

- 免费签名 **7 天**过期，到期 App 点开闪退，需重新 ⌘R；
- 免费账号最多 **3 台设备**，新设备必须先连 Mac 注册；
- Release 是 AOT 编译，首次 5–15 分钟，**无热重载**；
- `flutter build ios --release` 只产 `build/ios/Release-iphoneos/Runner.app`，不会自动装机；`--no-codesign` 产物无签名，不可安装。

### 3.4 分发给同事（需付费账号）

| 方式 | 谁能装 | 有效期 | 成本 | 体验 |
|---|---|---|---|---|
| Development（当前能力） | 你账号注册的 ≤3 台 | 7 天 | 免费 | 手机必须连你的 Mac |
| Ad Hoc | 后台登记 UDID，≤100 台 | 1 年 | $99/年 | 收 UDID→重打 ipa→Apple Configurator 安装 |
| TestFlight | 内部测试员 ≤100（无需审核） | 每版 90 天 | $99/年 | 装 TestFlight 接受邀请即用 |
| Enterprise | 企业内部任意设备 | 1 年 | $299/年 | 需企业账号与合规审批 |

结论：**用现在的免费账号打出的 ipa 发给同事装不上**（对方设备不在描述文件里）。要给同事用，先确认公司是否有 Apple Developer 账号。

---

## 4. 常见问题

### 4.1 拔线后点图标只显示英文，App 不启动

Debug 编译限制，不是崩溃、不是签名过期。见 [ios-install-on-device.md](ios-install-on-device.md) 第 5 节第一条，用 Release 重装。

### 4.2 App 提示「中继尚未配置 IAM 单点登录」

这是**收到的 HTTP 404**（`iam_oidc_client.dart:25`：只有 404 才判定未配置），几乎都是 App 连错了中继：

| 中继 | `POST /api/v1/auth/iam/oidc` |
|---|---|
| `https://118.196.18.181:8443`（自建） | 401 AUTH_INVALID（路由已启用，正常） |
| `https://dsh.r2049.cn`（上游托管） | 404 unknown API route（没有该路由） |

处理：App 内「设置 → 远程访问 → 中继地址」填 `https://118.196.18.181:8443`。

注意 `DSH_DEFAULT_RELAY` 只影响默认值，**App 里已保存的地址优先**（`hosts_state.dart:385`）。所以重打包带 define 也不能覆盖老用户的既有设置。

### 4.3 安装报签名不一致

- Android：`INSTALL_FAILED_UPDATE_INCOMPATIBLE` — 新包与已装包签名不同，卸载后重装（§2.5）。
- iOS：`Unable to Install` / 未受信任 — 设备不在描述文件里，或未在"设置 → 通用 → VPN 与设备管理"里信任开发者证书。

### 4.4 远程重连要等一分多钟

已于 2026-11-10 调整线上中继心跳：间隔 25 s → **10 s**，判死 75 s → **30 s**（最坏发现断线 ~100 s → ~40 s）。客户端无需发版，`hello.ack` 会下发新间隔。

如仍觉得慢，可再降到 5 s / 15 s，代价是手机唤醒与耗电上升。中继容器：`118.196.18.181` 的 `dsh-relay-multi`，改环境变量需重建容器。

---

## 5. 变更记录

| 日期 | 内容 | 责任人 |
|---|---|---|
| 2026-11-10 | 建立本手册；记录 Android 签名待办、iOS Bundle ID 修复证据、中继心跳调整 | 待补 |
| 2026-11-11 | 收敛个人账号信息；校正 `.gitignore` 行号、发布密钥状态与 Team 选择说明；本手册入库 | 待补 |
