# dsh-Go iOS 真机安装手册

- 更新日期：2026-11-09
- 读者：需要在 iPhone 上跑 dsh-Go 的同事、开发者
- 文档性质：可照着做的操作手册，覆盖「没有开发者账号」的情况

## 0. 先读这一节：三条路线怎么选

iOS 和 Android 不一样。Android 一个 apk 文件谁装都行；iOS 的每个安装包都必须被 Apple 的签名体系认过，否则手机直接拒绝。所以"打包发给我"在 iOS 上不成立，得先看手上有什么账号。

| 路线 | 需要什么 | 有效期 | 能装几台 | 适合谁 |
|---|---|---|---|---|
| **A. 免费 Apple ID 自签** | Mac + Xcode + 任意 Apple ID | **7 天**，到期重签 | 3 台（同账号） | 个人开发、临时验证 |
| **B. 付费账号 Ad Hoc** | Apple Developer（$99/年）+ 设备 UDID | 1 年 | ≤100 台 | 小团队固定设备 |
| **C. TestFlight** | Apple Developer（$99/年） | 90 天一轮 | 最多 10000 人 | 外部分发、多人试用 |

**没有账号就走路线 A**，这是唯一不需要花钱的路。代价是每 7 天得重新装一次。

> 没有 Mac 也没有账号的情况：iOS 上没有可行方案。Apple 不允许非 Mac 环境产出可安装包。这种情况只能申请开发者账号（路线 B/C），或者先用 Android 版本。

---

## 1. 路线 A：免费 Apple ID 自签（推荐起步）

### 1.1 准备工作

需要的东西：

- 一台 Mac（Intel 或 Apple 芯片都行）
- 一根能连 iPhone 的数据线（原装或 MFi 认证，劣质线经常只充电不传数据）
- 一个 Apple ID（免费的就行，没登录过 Xcode 的也可以）
- iPhone 系统版本 **iOS 15.0 或更高**

先确认 Mac 上装好了工具链：

```bash
# 检查 Xcode 命令行工具
xcode-select -p
# 期望输出类似：/Applications/Xcode.app/Contents/Developer

# 检查 Flutter
flutter --version
```

如果 `flutter` 提示找不到命令，先装 Flutter（推荐用官方安装包或 `brew install --cask flutter`），并确认它在 PATH 里。

### 1.2 取得代码

```bash
git clone ssh://git@10.10.117.12:2222/xxt/ai-server/ai-ruyi-app.git dsh-Go
cd dsh-Go
```

> 如果内网 SSH 没配好，也可以从 Web 界面下载：`http://10.10.117.12:8888/xxt/ai-server/ai-ruyi-app`

**注意分支**：功能在 `ios-ruyi-handoff` 分支上，`main` 是基线不含 iOS 功能。

```bash
git checkout ios-ruyi-handoff
```

### 1.3 拉依赖

```bash
cd app
flutter pub get
```

这一步会下载 Dart 依赖，第一次跑比较慢（几分钟）。

然后处理 iOS 原生依赖：

```bash
cd ios
pod install
cd ..
```

如果报 `CocoaPods not installed`：

```bash
sudo gem install cocoapods
# 或
brew install cocoapods
```

如果报 `pod install` 版本太旧，先 `pod repo update` 再重试。

### 1.4 在 Xcode 里打开工程

**必须打开 `.xcworkspace`，不是 `.xcodeproj`**，这是最常见的错误：

```bash
open ios/Runner.xcworkspace
```

打开 `.xcodeproj` 会缺少 CocoaPods 的依赖配置，编译时报一堆找不到头文件。

### 1.5 登录 Apple ID

Xcode 菜单栏 → **Xcode → Settings**（或按 `⌘,`）→ 切到 **Accounts** 标签页：

1. 点左下角 **+**
2. 选 **Apple ID**
3. 输入你的 Apple ID 和密码
4. 如果开了双重认证，会要求输入验证码

登录成功后，左侧列表会多一行 **"姓名 (Personal Team)"**。这个 "Personal Team" 就是免费签名团队。

### 1.6 配置签名

在 Xcode 左侧导航栏点最顶上的 **Runner**（蓝色图标）→ 中间区域选 **TARGETS → Runner** → 顶部标签选 **Signing & Capabilities**。

按顺序做三件事：

**第一件：勾上 Automatically manage signing**

顶部的复选框。勾上后 Xcode 会自动生成证书和描述文件，不用手动去后台申请。

**第二件：Team 选你的个人团队**

下拉菜单里选 **"姓名 (Personal Team)"**。

**第三件：改 Bundle Identifier（必须做）**

仓库当前值是 `com.xxt.ai.ruyiapp`（`app/ios/Runner.xcodeproj/project.pbxproj`，Debug/Release/Profile 三个配置各一处，RunnerTests 三处跟着变成 `com.xxt.ai.ruyiapp.RunnerTests`）。

**先判断这个 ID 归谁所有**，两种情况的处理完全不同：

**情况 A：公司已经在开发者后台注册了 `com.xxt.ai.ruyiapp`**

直接沿用，不用改。用公司团队的账号签名即可。这也是公司内部统一分发的正确做法 —— 所有人签出来的包 Bundle ID 一致，升级时可以覆盖安装。

**情况 B：这个 ID 还没被注册，你在用免费个人账号**

免费账号只能注册自己名下的 ID，`com.xxt.ai.ruyiapp` 这种看起来是公司域名的 ID 可能已被占用，也可能因为其他原因注册失败，报错长这样：

```
Failed to register bundle identifier. The app identifier
"com.xxt.ai.ruyiapp" cannot be registered to your development team
because it is not available.
```

这时改成你自己的：

```
com.你的名字拼音.dshapp
```

例如 `com.zhangsan.dshapp`。只能用字母、数字、连字符和点，不能有下划线或中文。

> **历史值提醒**：早期版本这个 ID 是 `io.github.ccch1mneyyy.dshApp`（原作者的 ID）。如果你拿到的是更早的代码或分支，看到那个值同样需要改掉。

改完等几秒，Xcode 会自动去 Apple 后台注册这个 ID 并生成描述文件。**这一步需要联网**。

### 1.7 连接 iPhone 并信任

1. 用数据线把 iPhone 连到 Mac
2. iPhone 上会弹 **"要信任此电脑吗？"** → 点 **信任** → 输入锁屏密码
3. 如果没弹窗：拔掉重插，或者点 iPhone 设置 → 通用 → 还原 → 还原位置与隐私，再重连

在 Xcode 顶部的设备选择器里，现在应该能看到你的 iPhone 名字。如果显示 "iPhone (unsupported OS version)"，说明系统版本太低，需要 iOS 15+。

**如果是第一次用这台 iPhone 做开发**，还要在手机上开启开发者模式（iOS 16+ 才有这个开关）：

iPhone 设置 → 隐私与安全性 → 滑到底 → **开发者模式** → 打开 → 重启手机 → 重启后确认打开

### 1.8 运行

顶部设备选中你的 iPhone，点左上角的 ▶️（Run），或者按 `⌘R`。

第一次编译会比较久（5-15 分钟，取决于 Mac 性能），会看到大量编译输出，正常。

编译成功后 App 会自动装到手机并启动。

> **重要**：这里默认装的是 **Debug 编译**的 App。拔掉数据线、从主屏幕点图标时，iOS 14+ 会显示一页英文 "In iOS 14+, debug mode Flutter apps can only be launched from Flutter tooling..."，App 不会启动。这是系统对 debug 模式 Flutter App 的限制，不是崩溃也不是签名过期。需要脱离电脑独立打开时，改用 Release 配置重装，见 [5. 常见问题](#5-常见问题) 第一条。

### 1.9 首次启动遇到"未受信任的开发者"

如果 App 装上了但点开闪退，或者提示 **"不受信任的开发者"**：

iPhone 设置 → 通用 → **VPN 与设备管理** → 在"开发者 App"下面找到你的 Apple ID → 点进去 → 点 **信任 "你的邮箱"**

回到桌面再点开 App 就能用了。

### 1.10 7 天到期怎么办

免费签名只有 **7 天**有效期。过期后 App 点开直接闪退，图标还在但打不开。

续期方法：手机连 Mac，Xcode 打开工程，再按一次 `⌘R` 重装即可。数据不会丢（除非你删了 App）。

**做不到每周重签的话，看第 2 节走付费账号。**

---

## 2. 路线 B：付费账号 Ad Hoc 打包分发

适合：公司有 Apple Developer 账号，需要给固定几台设备装一年期的包。

### 2.1 需要准备

| 项目 | 来源 |
|---|---|
| Apple Developer Program 会员 | 公司，$99/年 |
| iOS Distribution 证书（.p12，含私钥） | 开发者后台 → Certificates 生成并导出 |
| App ID | 开发者后台 → Identifiers 创建 |
| 设备 UDID 列表 | 每台目标设备都要提供 |
| Ad Hoc 描述文件 | 开发者后台 → Profiles，类型选 Ad Hoc |

### 2.2 收集设备 UDID

在**目标 iPhone** 上操作：

**方法一（无需电脑）**：用 Safari 打开 `https://udid.tech`，按提示安装描述文件即可看到 UDID。注意这是第三方服务，公司有安全要求的话别用。

**方法二（连 Mac）**：
```bash
system_profiler SPUSBDataType | grep -A2 -i iphone
```
或者在「访达」左侧点设备 → 点设备信息那一行连续点几下，会循环显示序列号、UDID 等，出现 UDID 时右键拷贝。

**方法三（Xcode）**：Window → Devices and Simulators → 选中设备，Identifier 那一栏就是 UDID。

拿到后，把所有 UDID 加到开发者后台 **Devices** 里，然后重新生成描述文件（描述文件必须包含所有目标设备）。

### 2.3 配置工程

```bash
cd app/ios
open Runner.xcworkspace
```

Signing & Capabilities 里：

- Team 选公司的团队
- Bundle Identifier 改成公司注册好的那个
- 确认 **Automatically manage signing** 勾上

### 2.4 打包 ipa

```bash
cd app
flutter build ipa --release --export-method ad-hoc
```

产物路径：`build/ios/ipa/*.ipa`

如果报找不到描述文件，可以在 `ios/ExportOptions.plist` 里显式指定：

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key>
    <string>ad-hoc</string>
    <key>teamID</key>
    <string>你的团队ID</string>
    <key>signingStyle</key>
    <string>manual</string>
    <key>provisioningProfiles</key>
    <dict>
        <key>com.你的公司.dshapp</key>
        <string>描述文件名称</string>
    </dict>
</dict>
</plist>
```

然后 `flutter build ipa --export-options-plist=ios/ExportOptions.plist`。

### 2.5 把包发给同事

ipa 文件可以直接通过内网 IM、网盘、邮件（注意附件大小限制，通常几十 MB）传给同事。

**同事那边怎么装**：

**方式一：Apple Configurator**（推荐）
1. Mac 上从 App Store 装 Apple Configurator
2. 手机连 Mac
3. 把 ipa 文件拖到 Apple Configurator 里的设备图标上
4. 等待安装完成

**方式二：Finder 拖拽**
部分系统版本支持把 ipa 拖到 Finder 的设备页面，但不是所有情况都行，成功率不如方式一。

**方式三：第三方工具**
iMazing、爱思助手等都能装 ipa，但会有隐私和广告问题，公司环境慎用。

装完第一次打开如果提示不受信任，去 设置 → 通用 → VPN 与设备管理 里信任对应证书。

---

## 3. 路线 C：TestFlight

适合：需要给不特定的多人分发、需要长期维护、能接受审核流程。

### 3.1 前置条件

- 公司 Apple Developer 账号
- App Store Connect 里的 App 记录（Bundle ID 要对应）
- 上传的是 **Release 包**

### 3.2 上传

```bash
cd app
flutter build ipa --release
```

产物在 `build/ios/ipa/`，然后用 **Transporter**  App（Mac App Store 免费下载）上传，或者：

```bash
xcrun altool --upload-app \
  --type ios \
  --file build/ios/ipa/你的App.ipa \
  --username 你的AppleID \
  --password 应用专用密码
```

应用专用密码在 `appleid.apple.com` → 安全 → App 专用密码 里生成，不是你的 Apple ID 密码。

### 3.3 分发

1. App Store Connect → 你的 App → TestFlight
2. 内部测试：最多 100 个团队成员，上传后几分钟就能测
3. 外部测试：需要 Apple 审核（通常 1-2 天），最多 10000 人，通过邀请链接或邮箱加入

同事收到邀请后，装 **TestFlight** App，用邀请里的邮箱登录，就能看到并安装。

---

## 4. 关于中继地址

App 默认连的是托管的 `https://dsh.r2049.cn`。要连公司自建中继，构建时加参数：

```bash
flutter build ipa --release \
  --dart-define=DSH_DEFAULT_RELAY=https://你的中继地址:8443
```

Android 同理（走 `tooling/build-apk.sh` 时会自动带上自建中继，无需手写）：

```bash
flutter build apk --dart-define=DSH_DEFAULT_RELAY=https://你的中继地址:8443
```

`DSH_DEFAULT_RELAY` 只影响默认值，用户仍可以在 App 设置里手动改。

---

## 5. 常见问题

### 拔线后从主屏幕点开，只显示 "In iOS 14+, debug mode Flutter apps can only be launched from Flutter tooling..."

**这不是崩溃、不是白屏 bug，也不是 7 天签名过期**。Xcode 的 ▶️（⌘R）和 `flutter run` 装的是 **Debug 编译**；iOS 14 起，debug 模式的 Flutter App 必须由 Flutter 工具链、带 Flutter 插件的 IDE 或 Xcode 附着启动。直接从主屏幕点图标时，Flutter engine 主动显示这页说明并停住，App 代码根本没跑。

按需要选一种：

| 方式 | 操作 | 结果 |
|---|---|---|
| 继续调试 | 手机连着 Mac，重新 `flutter run`（或 Xcode ▶️） | 只在工具链附着时能启动；拔线后点图标仍是这页 |
| **想从桌面正常打开**（真机验收推荐） | `flutter run --release -d <设备ID>`；或 Xcode **Product → Scheme → Edit Scheme… → Run → Build Configuration 改成 Release**，再 ⌘R | 装的是 **Release 编译 + Apple Development 签名**，可以从主屏幕启动。免费个人签名仍受 7 天有效期限制，续期见 1.10 |
| 分发给同事 | `flutter build ipa --release --export-method ad-hoc` 出 ipa，用 Apple Configurator 安装 | 见第 2 节；需要付费账号、Distribution 证书和设备 UDID |

查设备 ID：`flutter devices`。Release 是 AOT 编译，首次明显更慢，且**没有热重载**，改代码要重新编译安装。

> `flutter build ios --release` 只会产出 `build/ios/Release-iphoneos/Runner.app`，不会自动装到手机；装到真机仍要走 `flutter run --release`、Xcode 或导出 ipa。另外 `--no-codesign` 的产物没有签名，不能直接安装。

### 编译报 "Runner.xcodeproj" 相关错误

你打开错文件了。必须打开 `Runner.xcworkspace`。

### `pod install` 卡住或超时

CocoaPods 要访问 GitHub 拉 spec 仓库，国内网络常卡。试：

```bash
cd ios
pod repo update --verbose
```

还是不行的话，可以换镜像源（改 `~/.cocoapods/repos` 或 Podfile 里的 source），或者挂代理。

### "Failed to register bundle identifier"

Bundle ID 被占了。改成一个你自己唯一的，见 1.6 第三件事。

### "No signing certificate iOS Development found"

Xcode → Settings → Accounts 里确认 Apple ID 已登录，然后 Signing & Capabilities 里重新选一次 Team。

### 装上后闪退 / 提示不受信任

见 1.9，去手机设置里信任开发者。

### "This app is not available for your device" / 装不上

- 检查 iPhone 系统版本是否 ≥ iOS 15
- Ad Hoc 包：检查这台设备的 UDID 是否在描述文件里
- 免费签名：检查是否超过 3 个 App 的限制（删掉旧的）

### App 能连上但显示"中继尚未配置 IAM 单点登录"

这是中继服务端的问题，不是 App 的问题。需要在部署中继时注入 IAM 相关配置并重启。App 侧已正常完成换票流程。

### 7 天后打不开了

免费签名过期，重连 Mac 在 Xcode 里按 `⌘R` 重装。

### 想用 iOS 模拟器快速看一眼

不用签名，但要 Mac：

```bash
cd app
flutter build ios --simulator
open -a Simulator
# 然后在 Xcode 里 Run，或者：
xcrun simctl install booted build/ios/iphonesimulator/Runner.app
```

模拟器版本和真机行为基本一致，适合快速验证界面；但推送、深链回跳等真机特性测不了。

---

## 6. 检查清单

装之前对着过一遍：

- [ ] Mac 已装 Xcode，`xcode-select -p` 有输出
- [ ] Mac 已装 Flutter，`flutter --version` 正常
- [ ] 代码在 `ios-ruyi-handoff` 分支
- [ ] `flutter pub get` 成功
- [ ] `pod install` 成功
- [ ] 打开的是 **Runner.xcworkspace**
- [ ] Apple ID 已登录 Xcode（免费版）或已配置公司团队（付费版）
- [ ] **Bundle Identifier 可用**：公司账号沿用 `com.xxt.ai.ruyiapp`，免费个人账号改成自己唯一的（见 1.6）
- [ ] iPhone 系统 ≥ iOS 15
- [ ] iPhone 已信任 Mac
- [ ] iOS 16+ 已开启开发者模式

---

## 7. 本文不涉及的内容

以下内容不在本文范围内，需要单独处理：

- 中继服务端的 IAM 配置（见 `dsh-remote-upstream` 仓库的 `docs/iam-oidc-integration.md`）
- Android 打包（见 `tooling/build-apk.sh`）
- App 之间的配对与连接流程（见 `docs/remote-connection-plan.md`）

**安全提示**：本文不包含任何密钥、证书私钥、API Token。`.p12` 证书文件和描述文件不要提交到仓库，也不要通过 IM 明文传输。
