# 远程连接方案对比与选型（iOS 客户端接入如意）

- 更新时间：2026-11-10（§23 新增 Host 设备名自定义；§0.3/§0.4 核对并标注已完成项）
- 状态：**C（relay 账号登录）已端到端跑通**：如意作为 Host 上线、iOS 客户端登录即连、公网 IP + HTTPS 中继已部署（§11）。**多账号（§19/§21）与 IAM 接入（§22）随后已完成并线上验证**，账号按 `iam:sha256(issuer+sub)` 统一派生（`900c2de`），桌面端自动换票（`0703de1`）。**未完成**：真实 iPhone 真机验收（进行中，见 `docs/ios-install-on-device.md`）、App 默认地址固化（§13.2）、Host 设备名自定义（§23，客户端无改名入口，暂靠 hostname 兜底）。
- 读者：接手本仓库的智能体、开发者
- 相关：`docs/ios-ruyi-handoff-2026-11-07.md`（iOS 适配与同后端连接的实施记录）

## 0. 当前状态总览（2026-11-07 14:00）

按「已验证 / 部分 / 未做」三档区分，**避免把计划当成已完成**。

### 0.1 已完成并实测

| 事项 | 证据 | 出处 |
|---|---|---|
| 选型定为 C（relay 账号登录） | 五种方式对比 + 可实现性分类 | §2 §4 |
| 如意装 `ds-harness-remote` 0.6.3 并热加载 | `application=applied`，PID/端口未变 | §5 |
| 局域网自建 relay 跑通 | 登录→发现设备→连接→会话列表 | §9 |
| 公网 IP 的 Let's Encrypt 证书 | `SAN=IP:118.196.18.181`，6 天，自动续期已演练 | §10 |
| Nginx 443 反代 + WebSocket 升级 | `/ws/v1/connect` 返回 101 | §10.4 §11.1 |
| 公网中继部署 | 容器只绑 `127.0.0.1:18080`，对外只有 443 | §11.1 |
| 如意作为 Host 上线 | `ws_hello_authenticated role=host plugin=0.6.3` | §11.3 |
| 公网端到端回合 | 客户端库登录→连接→9~10 会话→发消息收到「中继连通」 | §11.3 |
| iOS 模拟器登录即连 | `signedIn=true online=1 listed=true`，真实表单集成测试 | §11.3 |
| 登录页循环依赖缺陷 | 已修，37 项 relay 测试通过 | 提交 `993f075` |
| 首次拉设备列表偶发失败 | 自动重试两次 | 提交 `dd80770` |
| 状态持久化目录 | 改挂命名卷到 `/data`（原先落在匿名卷） | §11.5 |

### 0.2 部分完成

| 事项 | 现状 | 缺口 |
|---|---|---|
| 账号体系 | 自建中继的单账号（`DSH_SERVER_ACCOUNT`） | 不支持一人一号，见 §16 |
| 地址配置 | 手机端可填自定义地址，服务器地址已预置 | App 默认值仍指向 `dsh.r2049.cn`（§13.2） |
| WebRTC | 客户端库有代码 | 未启用 STUN/TURN，实际只走 relay |
| 证书运维 | 6 天证书 + cron 续期 + reload 钩子 | 只做过 `--dry-run`，尚未观察一次真实自动续期 |

### 0.3 尚未开始

> 本节为 2026-11-07 的原始记录。**多账号与 IAM 接入已在此后完成**，见 §19、§21、§22 及下方「已补做」表；保留原文是为了记录当时的判断。

- 真实 iPhone 真机验收（模拟器之外的一次完整验收）。
- ~~多账号 / 组织隔离（§16）~~ → **已完成**（§21 单实例多账号、§19 实施方案）。
- ~~接公司 IAM（§13/§15），硬阻塞是 IAM 未提供 token 校验接口~~ → **已完成**（§22，OIDC 提供 JWKS 与 id_token 验签，硬阻塞解除）。
- 审计日志、设备吊销面板、监控告警、备份策略。

### 0.4 相对 0.3 已补做（2026-11-10 核对）

| 原「未开始」项 | 现状 | 依据 |
|---|---|---|
| 多账号 / 组织隔离 | 已实现，线上多账号实例运行中 | §21、§19；中继 `dsh-relay-multi` |
| 接公司 IAM | 已实现并线上验证 | §22；服务端 `900c2de` 统一 `issuer+sub` 派生 |
| 桌面端自动换票 | 已实现（原文 §22.6 判定"不必需"，后已补做） | 插件 `0703de1` `authorizeHostWithIamToken` |
| 手机端系统浏览器 OIDC | 已实现 | `6600c39`，`app/lib/remote/relay/iam_oidc_flow.dart` |
| 真实 iPhone 真机验收 | **仍未完成**（本轮正在做） | `docs/ios-install-on-device.md` |

## 1. 背景

iOS 端 MVP 只完成了端侧代码，打通了**一种**与如意的通信方式：SSH 隧道 + 手工粘贴含 token 的授权 URL（`SSH attach`）。这条路可行，但不是最终形态——它要求 Mac 网络可达、每次如意重启后要重新配对。

真正想要的是：**手机上登录一次，就能远程操作如意**，不用管网络、不用传地址。

## 2. 五种连接方式对比

| # | 方式 | 依赖条件 | 跨网络 | 端到端加密 | 代码状态 |
|---|---|---|---|---|---|
| A | SSH managed（远端起 `dsh web`） | SSH 可达 + 远端装 dsh | 需内网/VPN | SSH 传输层 | 已有 |
| B | SSH attach（连已有 Host） | SSH 可达 + 授权 URL | 需内网/VPN | SSH 传输层 | 本次新增，已验 |
| C | **relay 账号登录**（ds-harness-remote） | 桌面装 Host 插件 + 服务器 | ✅ 任意网络 | Noise IK | **已有完整实现** |
| D | WebRTC 直连（LAN/P2P/TURN） | 同 C，额外打洞 | ✅ | Noise IK | 代码有，iOS 未验 |
| E | 反向隧道（frp / Cloudflare Tunnel） | 桌面跑隧道客户端 + 公网服务 | ✅ | 取决于隧道 | 无 |

### 2.1 首次配置与日常使用

| 方式 | 首次配置 | 日常使用 | 如意重启后 |
|---|---|---|---|
| A | Mac 开 SSH → 手机填地址/密钥 → 确认指纹 | 打开即连 | 自动起新引擎 |
| B | 同上 + 取授权 URL 粘贴 | 打开即连 | **需重新配对** |
| C | Mac 装插件并登录 → 手机登录同账号 | 打开 → 选 Host → 连 | **无需操作** |
| E | 隧道客户端常驻 + 公网配置 + 手机填地址 | 同 B | 需重新配对 |

### 2.2 失效与安全

| 方式 | 主要失效场景 | 加密 | 撤销方式 |
|---|---|---|---|
| A / B | SSH 不通；B 额外受如意重启影响 | SSH 传输层 | 改密码/换密钥 |
| C / D | 中继服务器不可用、Host 离线 | **Noise IK，中继看不到明文** | 服务端踢设备 / 登出 |
| E | 隧道进程挂掉、公网地址变更 | 依赖隧道 | 换密钥 + 换隧道地址 |

### 2.3 成本

| 成本项 | A | B | C | D | E |
|---|---|---|---|---|---|
| 客户端开发 | 0 | 0（已完成） | **0（已有）** | 小 | 中（需新增直连类型） |
| 桌面改动 | 无 | 无 | 装插件 | 同 C | 装隧道客户端 |
| 运维 | 无 | 无 | 服务器 | 同 C + TURN | 隧道服务 |

## 3. 可实现性分类

| 方案 | 状态 | 判断依据 | 兜底方案 | 回滚方案 |
|---|---|---|---|---|
| C relay 账号登录 | **可实现项** | `packages/dsh_remote` 完整客户端；`relay_login_sheet.dart` 登录 UI；`HostKind.relay` 路由；插件 0.6.3 已装并加载 | 中继不可用时退回 B（内网 SSH） | 移除插件 + 恢复 profile 备份 |
| B SSH attach | 可实现项（已验） | 58 项测试通过 + 模拟器实跑 | 无网时不可用，属预期 | 保留，不影响 |
| A SSH managed | 可实现项（原有） | 既有功能 | — | — |
| D WebRTC 直连 | 当前暂不实现项 | 代码在（`flutter_webrtc 1.6.3`），但只是 C 的加速层，且 iOS 真机未验 | C 的中继路径本身可用 | 不启用 `peerConnector` 即退回纯中继 |
| E 反向隧道 | 当前暂不实现项 | 无客户端支持，需新增直连 Host 类型 | 用 B 或 C | 停隧道进程 |
| 局域网直连 HTTP | **技术不可实现项** | DSH 不支持 `--host 0.0.0.0`，Host 只绑回环 | 用 C 或 B | — |
| liveshare 当通道 | 技术不可实现项 | 定位是会话分享，非设备接入 | — | — |
| 插件与如意长期兼容 | 待确认项 | 如意升级 DSH 时插件可能失效，无通知机制 | 保留 B 作退路 | 卸载插件 |

## 4. 选型结论

**选 C（relay 账号登录）**，理由：

1. 唯一同时满足「登录即用 + 任意网络 + 端到端加密 + 手机零配置」。
2. App 侧代码已经写好，工作量集中在桌面端。
3. B 保留为内网备用通道，成本为零。

## 5. C 的验证记录（本次实际执行）

### 5.1 兼容性核查

| 项目 | 插件要求 | 如意实际 | 结论 |
|---|---|---|---|
| `@deepseek-ai/dsh-settings` | `>=0.2.2-0 <0.2.3-0` | `0.2.2-rc.1` | ✅ 落在区间内 |
| `dsh-api-gateway` | 同上 | `0.2.2-rc.1` | ✅ |
| `dsh-client-connection` | 同上 | `0.2.2-rc.1` | ✅ |
| `@deepseek-ai/cordis` | `>=4.0.1 <5` | `4.1.0` | ✅ |
| react | `>=18.2 <19` | 宿主未独立安装 | ✅ 插件自带 react |

插件来源：npm `ds-harness-remote`，最新 0.6.3（README 曾写 0.6.0 未上架，实际已发布至 0.6.3）。

### 5.2 安装方式

**CLI 不可用**：`dsh plugin --profile desktop` 直接报
`profile "desktop" is managed exclusively by the Electron application`。

改用如意自带的插件管理器 RPC（等价于在界面里点安装）：

```
方法：pluginManager/installBundle
args：{"spec":"ds-harness-remote@0.6.3","options":{"enabled":true,"saveExact":true}}
```

要点：
- 网关要求 `payload.args` 是**单个 plain object**，不能是数组；参数名为 `spec` 与 `options`。
- 通过既有 owner-only 配对 socket 取授权即可调用，无需额外凭据。

### 5.3 安装结果

```
changed = True
application = applied      # 热加载生效，未要求重启
stage = enable
target = ds-harness-remote
enabled = True
耗时 28.8s
```

安装后核对：

| 检查项 | 结果 |
|---|---|
| 如意进程 | PID 90187 未变，端口 54829 未变（**未重启**） |
| `package.json` dependencies | 已含 `ds-harness-remote` |
| `dsh.profile.bundles` | 已含 `ds-harness-remote` |
| 安装目录 | `profiles/desktop/node_modules/ds-harness-remote`，版本 0.6.3 |
| 界面入口 | 左下角新增带显示器图标的条目（侧栏窄，名称截断为「R...」） |

### 5.4 当前阻塞点

如意进程 `90187` 的 TCP 连接**只有本地回环，没有任何外网连接**，说明插件已加载但**尚未登录账号**，Host 未注册到 relay。

插件实现里存在 `signInOpen` / `signInRegisterHost`，登录走浏览器 OAuth，**必须由人完成**，脚本无法代劳。

## 6. 剩余步骤（需人工）

1. 在如意左下角点击那个新出现的入口（显示器图标，名称「R...」），打开 Remote 面板。
2. 在面板里登录账号（浏览器 OAuth）。登录时确认选择**把本机注册为 Host**。
3. 登录成功后回到本页验证：如意进程应出现到 `dsh.r2049.cn:443` 的连接。
4. 手机端 `relay_login_sheet` 用同一账号登录 → 看到这台 Host → 连接。
5. 发一条新消息，确认手机端与如意桌面端看到同一会话。

**判定标准**：手机端不填任何地址、不粘贴 token，只靠账号登录就能连上并出话。

## 7. 回滚方案

按以下顺序，任一环节出问题都可退回原状态：

1. 插件配置层面：`pluginManager/installBundle` 同族方法可移除；或直接恢复备份。
2. 备份位置：`~/.xianxingtong/profile-backup-20261107-112416/`
   （含 `package.json`、`cordis.patch.yml`、`cordis.yml`、`required-bundles.json`）
3. 恢复后需重启如意使其重新加载。
4. **B（SSH attach）全程未被改动**，即使 C 失败也不影响现有能力。

## 8. 风险与待确认

| 风险 | 影响 | 应对 |
|---|---|---|
| 如意升级 DSH 导致插件不兼容 | Host 无法上线 | 保留 B；出错时先看 `HARNESS_VERSION_INCOMPATIBLE` |
| 依赖公共服务 `dsh.r2049.cn` | 服务停止则不可用 | 可自建 `apps/server`（需配 `DSH_SERVER_ACCOUNT`/`PASSWORD`） |
| 账号泄露 | 他人可列出设备 | 服务端踢设备；指纹 pin 会拦住换密钥的冒名 Host |
| 插件自带 81 个依赖 | profile 依赖树变复杂 | 已 `saveExact` 锁定版本 |
| 移动端与桌面端同会话并发 | 写冲突 | 不同时对同一会话发消息 |

## 9. 自建服务器验证记录（局域网，2026-11-07）

### 9.1 部署形态

局域网自建，服务跑在 Mac 本机 Docker，手机或模拟器需同一 Wi-Fi。

| 项目 | 值 |
|---|---|
| 目录 | `~/dsh-relay/` |
| 镜像 | `ghcr.io/liguobao/ds-harness-remote/server:latest` |
| 端口 | 宿主 8090 → 容器 8080（8080 被本机 java 进程占用） |
| 平台 | `linux/amd64`（**镜像无 arm64 版本**，Apple Silicon 需 Rosetta 模拟） |
| 账号 | 在 `docker-compose.yml` 的 `DSH_SERVER_ACCOUNT` |
| 密码 | 同文件 `DSH_SERVER_PASSWORD`；文件权限 600，不写入文档与日志 |
| 数据 | 命名卷 `dsh-relay_server-data` |
| 自启 | `restart: unless-stopped` |

`DSH_SERVER_PUBLIC_URL` 必须写成局域网可访问地址 `http://<内网IP>:8090`，不能写 `127.0.0.1`，否则手机端页面白屏。

### 9.2 如意侧配置

在 `~/.xianxingtong/profiles/desktop/cordis.patch.yml` 追加覆盖条目：

```yaml
- id: ds-harness-remote
  name: ds-harness-remote
  config:
    enabled: true
    role: host
    serverUrl: http://192.168.1.6:8090
    codex:
      enabled: true
      binary: codex
```

修改前备份：`cordis.patch.before-selfhost.yml`。

注意：覆盖 `config` 后运行中的实例不会立刻改地址，需在界面重开远程面板，或重启如意。

### 9.3 实测结果（全部通过）

服务端日志：

```
ws_hello_authenticated
  deviceId: 01a1b41e-...   role: host   clientVersion: 0.6.3
  capabilities: [transport.lan, transport.p2p, transport.relay]
```

客户端库（`packages/dsh_remote`）完整链路：

```
LOGIN ok  provider=password
HOSTS count=1
  - name=XBB-4.local online=true platform=darwin
    harness=0.2.2-rc.1 plugin=0.6.3 trust=unpinned
state=connecting → connected  transport=relay
CONNECTED sessions=8
  小通 / 今天星期几 / 手机双端连接验证 ...
```

结论：**账号登录 → 发现设备 → 建立加密连接 → 拉取会话，全链路可用**，且 Host 是如意本进程，不是另起的引擎。

### 9.4 部署时踩到的坑

| 现象 | 原因 | 处理 |
|---|---|---|
| `no matching manifest for linux/arm64/v8` | 官方镜像只发布 amd64 | compose 里加 `platform: linux/amd64`，走 Rosetta |
| 8080 起不来 | 本机 java 进程占用 8080 | 宿主端口改 8090 |
| Docker 未运行 | Docker Desktop 没启动 | `open -a Docker` 后等 daemon 就绪 |
| 改了 YAML 但插件仍连旧地址 | 运行中实例读的是启动时配置 | 界面重开面板，或重启如意 |
| 手机打开白屏 | `PUBLIC_URL` 写成 127.0.0.1 | 改成局域网 IP |

### 9.5 这套部署的边界

- **只在同一局域网可用**。手机出门后 `192.168.1.6` 不可达，需要公网部署（见第 5 节形态②）。
- Rosetta 模拟有性能损耗，但不是瓶颈（服务本身很轻）。
- 单账号：所有设备共用一个账号，无多用户隔离。
- 本轮**未验证手机 App 的界面流程**，只用客户端库验证了链路；真机与 UI 仍待验证。

## 10. 公网服务器 IP + HTTPS 实施记录（2026-11-07）

目标服务器：`118.196.18.181`（Ubuntu 24.04 / x86_64，Docker 29.1.3，Nginx 1.24）。
该机已有在跑的业务站点 `vastudio.thchengtay.com`，本实施**未改动**其配置与证书。

### 10.1 为什么可以用 IP 而不买域名

Let's Encrypt 自 2026-01 起正式签发 IP 证书（IPv4/IPv6），但有两个硬约束：

- **必须是 shortlived 配置档，有效期 160 小时（约 6 天）**，续期必须全自动。
- 验证只支持 HTTP-01 / TLS-ALPN-01，且必须打到该 IP 的 80 或 443。

客户端要求 Certbot ≥ 5.4（`--ip-address` 自 5.3 起，webroot 支持自 5.4 起）。
服务器自带的 2.9.0 不满足，且 `python3.12-venv` 未安装，因此采用 **pip --target 隔离安装**：

```bash
mkdir -p /root/.certbot-ip
python3 -m pip install --index-url https://pypi.org/simple --target /root/.certbot-ip "certbot==5.9.0"
```

注意：该机 pip 默认指向内网镜像，镜像里只有 5.2.2，必须显式 `--index-url https://pypi.org/simple`。

### 10.2 签发（与系统证书完全隔离）

```bash
export PYTHONPATH=/root/.certbot-ip
B=/root/.certbot-ip/bin/certbot
CFG="--config-dir /root/.certbot-ip/config --work-dir /root/.certbot-ip/work --logs-dir /root/.certbot-ip/logs"

# 先用 staging 验证
$B certonly --staging --preferred-profile shortlived --webroot   --webroot-path /var/www/certbot --ip-address 118.196.18.181   --non-interactive --agree-tos --register-unsafely-without-email $CFG

# 正式签发（已有同标识证书时需先 delete，否则报 "not yet due for renewal"）
$B delete --cert-name 118.196.18.181 --non-interactive $CFG
$B certonly --preferred-profile shortlived --webroot   --webroot-path /var/www/certbot --ip-address 118.196.18.181   --non-interactive --agree-tos --register-unsafely-without-email $CFG
```

结果：`SAN = IP Address:118.196.18.181`，签发者 `Let's Encrypt YE1`，链 4 段，`openssl verify` 通过。
证书落在 `/root/.certbot-ip/config/live/118.196.18.181/`，**未触碰 `/etc/letsencrypt`**。

ACME 验证复用现有站点的 80 端口规则（`/.well-known/acme-challenge/` → `/var/www/certbot`），**无需改 Nginx**。

### 10.3 自动续期

6 天证书必须高频续期，已配置：

```text
/etc/cron.d/certbot-ip      每天 03:17 / 15:17 执行 renew
/root/.certbot-ip/deploy-hook.sh   先 nginx -t 再 systemctl reload nginx
```

`certbot renew --dry-run --run-deploy-hooks` 演练通过，钩子实际执行并写入
`/root/.certbot-ip/deploy.log`。

### 10.4 Nginx 挂载

新增 `sites-available/dsh-remote-ip.conf`，软链为
`sites-enabled/zz-dsh-remote-ip.conf`（**zz- 前缀保证排在现有站点之后**）。

关键坑：

1. `nginx.conf` 里 `conf.d/*.conf` **先于** `sites-enabled/*` 加载，配置放 conf.d 会抢走默认站点。
2. **客户端访问纯 IP 时不发送 SNI**，Nginx 只能落到 `default_server`。因此 IP 站点必须显式
   `listen 443 ssl http2 default_server;`，否则永远返回域名站的证书，报
   `no alternative certificate subject name matches target ipv4 address`。
3. 域名站靠 `server_name` 匹配 SNI，**不受** default_server 影响。

实测：

| 目标 | 结果 |
|---|---|
| `https://118.196.18.181/healthz` | 200，`verify=0`，返回 `ok` |
| `https://vastudio.thchengtay.com/` | 200，`verify=0`，证书仍是原生产证书（至 2027-01-04） |

### 10.5 该机的宝塔（BT Panel）评估

结论：**不建议在本机直接安装**。

- 系统与资源满足（Ubuntu 24.04、31G 内存、24G 空闲盘）。
- 但宝塔官方要求「服务器上未安装任何 Web 环境，为纯净系统」。本机已有 apt 版 Nginx 在服务
  真实业务站点，另有 PostgreSQL、Redis 与 3 个 Docker 容器，80/443 已被占用。
- 宝塔会安装自己的 `/www` 与 Nginx 并接管 80/443，有搞挂现有站点的实质风险。

若确实要用宝塔，应另开一台干净服务器，或先做快照与完整备份并接受接管现有 Nginx 的代价。

### 10.6 尚未完成

- 中继服务本体尚未部署；当前 `https://118.196.18.181` 只返回占位响应。
- 未配置 WebSocket 反代（`/ws/v1/connect`，idle timeout 需 > 75 秒）。
- 如意与手机端仍指向家中局域网中继 `192.168.1.6:8090`。

## 11. 公网中继部署与双端验证（2026-11-07）

### 13.1 部署形态

服务器 `118.196.18.181`，中继容器**只绑回环**，由现有 Nginx 的 443 对外：

| 位置 | 端口 | 说明 |
|---|---|---|
| 容器 `dsh-relay-server-1` | `127.0.0.1:18080` → 容器 `8080` | 不直接对外 |
| Nginx | `443`（IP 站点 `default_server`） | 反代到 `18080`，含 WebSocket 升级 |
| Nginx | `80` | 仍是原有域名站点 + ACME 验证 |

对外地址：`https://118.196.18.181`（**不写端口**）。填 `:80` 会打到原有业务站点，填 `:18080` 只有服务器本机可达。

部署文件在 `/root/dsh-relay/`：

```yaml
services:
  server:
    image: ghcr.io/liguobao/ds-harness-remote/server:latest
    restart: unless-stopped
    ports: ["127.0.0.1:18080:8080"]
    environment:
      DSH_SERVER_ACCOUNT: ${DSH_SERVER_ACCOUNT}
      DSH_SERVER_PASSWORD: ${DSH_SERVER_PASSWORD}
      DSH_SERVER_PUBLIC_URL: ${DSH_SERVER_PUBLIC_URL}   # https://118.196.18.181
      DSH_SERVER_HOST: "0.0.0.0"
    volumes: [relay-data:/app/data]
```

Nginx 反代要点：

```nginx
location / {
    proxy_pass http://127.0.0.1:18080;
    proxy_http_version 1.1;
    proxy_set_header Host $host;
    proxy_set_header X-Forwarded-Proto https;
    proxy_set_header Upgrade $http_upgrade;
    proxy_set_header Connection $dsh_relay_upgrade;   # map: upgrade / close
    proxy_read_timeout 3600s;    # 控制通道空闲上限是 75 秒，必须远大于它
    proxy_send_timeout 3600s;
    proxy_buffering off;
}
```

### 13.2 部署时踩到的坑

| 现象 | 原因 | 处理 |
|---|---|---|
| `docker pull ghcr.io/...` 卡住 8 分钟无进展 | 该机直连 ghcr 极慢 | 用 `ghcr.nju.edu.cn` 镜像源拉取（10 秒），再 `docker tag` 打回原名 |
| WebSocket 握手测出 404 | 用 HTTP/2 发 `Upgrade` 头无意义 | 必须用 `curl --http1.1` 测；服务端本身正常 |
| 容器起了但外网打不开 | 容器只绑 `127.0.0.1` | 这是刻意的，对外由 Nginx 443 承担 |

### 13.3 双端实测结果

服务端日志（如意上线）：

```json
{"event":"ws_hello_authenticated","meta":{"role":"host","clientVersion":"0.6.3",
 "capabilities":["transport.lan","transport.p2p","transport.relay"]}}
```

客户端库走公网中继的完整回合：

```
LOGIN ok provider=password
HOSTS count=1  XBB-4.local online=true harness=0.2.2-rc.1 plugin=0.6.3
state=connecting → connected transport=relay
CONNECTED sessions=9
REPLY len=4 text=中继连通        ← 真实模型回复
PROMPT_OK
```

iOS 模拟器（原生界面，非测试入口）：

```
RELAY_LOGIN: signedIn=true online=1 listed=true names=XBB-4.local
All tests passed!
```

即：**如意作为 Host 上线 → 手机登录 → 发现设备 → 走 relay 建立加密连接 → 拉会话 → 发消息收到回复**，全链路在公网 IP + HTTPS 下成立。

### 13.4 一个间歇性缺陷（尚未根治）

三次 iOS 登录验证中**有一次**出现「没能获取主机列表」，同一时刻 `signedIn` 也变成 `false`。Nginx 访问日志对应：

```
GET /api/v1/devices/01a1b47d-...  401
POST /api/v1/auth/refresh         401
```

即设备详情请求 401，随后刷新令牌也 401，客户端据此判定为登出。属于令牌刷新相关的偶发失败，不是网络不通（同一轮里 `POST /auth/login` 和 `/devices` 都是 200）。

已做的缓解：`RelayAccountController.build()` 首次拉列表失败时**自动重试两次**（0.5s / 1s 退避），避免首次请求抖动直接显示重试卡片。缓解后连续运行 2 次中仍有 1 次失败，说明重试没覆盖到 `401 → 登出` 这条路径。

待办与判断依据：

- 优先怀疑 iOS 钥匙串**跨重装保留旧凭证**（集成测试每次重装 App，钥匙串不清），旧 refresh token 已被轮换 → 401。可用 `xcrun simctl keychain reset` 验证。
- 若排除旧凭证，则查 `dsh_remote` 的单飞刷新是否覆盖 App 内多个 `RemoteAccount` 实例（单实例内有 `_refreshing` 保护，跨实例没有）。

日志里另有一类 404（`/api/v1/auth/oauth/providers`、`/oauth/status`、`/oauth/github/status`）：App 探测的服务端能力，这台自建服务器未实现该路径，不影响密码登录，属正常降级。

### 11.5 状态持久化修复（同日晚）

镜像自身声明了 `VOLUME /data`，并且默认 `DSH_SERVER_DATA_FILE=/data/state.json`；
但 compose 最初把卷挂在 `/app/data`，于是：

- `/app/data` 是空的（白挂一个卷）；
- 真正的 `state.json` 落在 Docker 为 `/data` 自动创建的**匿名卷**里。

匿名卷不会被 compose 复用逻辑管理，`docker system prune --volumes` 或清理机器时会**静默删除设备凭据**，所有设备都要重新登录。

已改为命名卷挂到正确路径，并把现有 `state.json` 迁进去：

```yaml
volumes:
  - relay-data:/data     # 不是 /app/data
```

迁移后核对：`/data/state.json` 在命名卷中、属主 `node`，如意用原 deviceId 自动重连，登录后仍能看到 10 个会话。

## 12. 未验证项（不要当成已通过）

- 真实 iPhone 上的 relay 连接（iOS 尚未做过任何真机验证）。
- 手机 App 界面里完成登录与连接的完整交互（本轮只验到客户端库层）。
- WebRTC 直连（LAN/P2P/TURN）在 iOS 的表现；本轮实际走的是 relay。
- 如意升级后的插件兼容性。
- 公网部署 + HTTPS 反代 + TURN 的完整流程。

## 13. 下一步（2026-11-07 记录，未开始实现）

远程通道在链路上已跑通，但**账号和地址两件事还是临时的**，需要收口成正式形态。以下为待办，不含已完成工作。

### 13.1 待办 A：账号适配 IAM

**现状问题**：当前用的是 ds-harness-remote 自带的账号体系，与公司/项目其他系统不互通。

| 项 | 现状 |
|---|---|
| 登录提供方 | ds-harness-remote 自己的 provider 列表（`password` / `github` / `zhihu` / `google`），由 `server_api.oauthProviders()` 动态返回 |
| 凭据 | 各 Server 独立一套账号，`DSH_SERVER_ACCOUNT` / `DSH_SERVER_PASSWORD`；**每个 server 各自登录** |
| 客户端存的是 | `deviceToken` + `refreshToken`（`RemoteAccount` + `secret_store`），绑定 `serverUrl.origin` 的 hash 作用域 |
| 与 IAM 的关系 | **无**，目前完全是另一套身份 |

**目标**：登录走 IAM，一套账号通用；不再维护独立的中继账号。

#### 11.1.1 登录方式要求（硬性）

适配 IAM 之后，客户端必须**同时**保留下面三种入口，不能只留一种：

| 方式 | 要求 | 现状 |
|---|---|---|
| **扫码登录** | App 内展示二维码供其他已登录设备扫；或 App 扫网页端的码完成授权 | ⚠️ 半成品：库层有 QR 会话（`RemoteAccount.startLogin` → `api.startQrLogin`，轮询 `scanUrl`），但 **App 只是把该链接丢给浏览器打开**（`_Waiting`），界面上没有二维码，扫码动作发生在浏览器里 |
| **账号密码登录** | App 内直接输入账号 + 密码，不跳浏览器 | ⚠️ 只在「自建服务器」高级选项（`SelfHostedLoginSheet`）里有，且强制先填服务器地址；正式入口没有 |
| 浏览器 OAuth 兜底 | IAM 若支持第三方身份，仍可作为补充 | ✅ 现有主路径（`remote_browser_sign_in`） |

**扫码登录的具体形态需要定**——两种都叫"扫码"，实现和适用场景完全不同：

| 形态 | 谁显示码 | 谁扫 | 适用场景 |
|---|---|---|---|
| **A. App 显示码** | 手机 App | 另一台已登录设备 | 多设备加登、换手机时确认身份 |
| **B. App 扫码** | 桌面端（如意远程面板）或网页 | 手机 App 相机 | **本项目的真实场景**：手机连自己的电脑 |

**倾向**：单独实现 B 需要新增相机权限与二维码解析依赖（现有依赖里没有扫码组件），成本不低；而 **A3 内嵌 IAM 登录页天然覆盖 B**——IAM 登录页里本来就有"手机扫页面上的码"这条路，客户端不用碰相机。所以形态选择应跟路径选择一起定，不要先拆开做。

**密码登录的注意点**：密码不落盘、不进日志；`secret_store` 只存 token。现有 `SelfHostedLoginSheet` 已经这么做了，复用即可。

#### 11.1.2 候选路径（含对登录方式的影响）

| 路径 | 做法 | 扫码 | 密码 | 客户端改动 |
|---|---|---|---|---|
| **A1 服务端桥接** | 中继 Server 加一个身份源，把 IAM 当认证方，自己仍签发 device token | 需额外加二维码会话端点（开源 Server 没有） | 需 IAM 暴露密码校验 API（**多数 IAM 不开**，见风险） | 零改动（客户端仍走 provider 列表） |
| **A2 客户端直连 IAM** | App 走 IAM 的 OIDC 授权码 / 设备码流程，中继只校验 IAM token | App 自己渲染二维码、自己轮询 | App 直接调 IAM 密码接口 | 大：改 `remote_account.dart`、`server_api.dart`、登录 UI、token 刷新 |
| **A3 内嵌 IAM 登录页** | App 用 WebView 打开 IAM 登录页，页面自带扫码与密码两种 tab，回调换 token | IAM 页面提供 | IAM 页面提供 | 小：复用现有 `loginUrl` 打开方式 |

**A3 值得优先评估**：它把"扫码 + 密码"两件事交给 IAM 登录页本身，不需要 IAM 额外开放两套登录 API，客户端改动最小。缺点是体验上仍是网页（现有主路径已经是这样，用户无感知落差），且要确认 IAM 登录页允许被内嵌（`X-Frame-Options` / CSP 只影响 iframe，WebView 通常不受限，但需实测）。

**关于密码登录的风险**：多数统一身份平台**不开放明文密码校验接口**（只给 OAuth/OIDC 或扫码）。若 IAM 属于这类，A1/A2 的"账号密码"就无法直连实现，只能走 A3 的内嵌登录页，或由 IAM 侧单独开通。**这是 11.1.3 的首要待确认项。**

#### 11.1.3 待确认（阻塞项）

1. **具体对接哪套 IAM**？（自建统一身份平台 / `ai.thchengtay.com` 体系 / 其他 OIDC 提供方）
2. **IAM 是否开放这三种能力**：① 扫码登录（生成码 + 轮询状态）② 账号密码校验接口 ③ 登录页可被 WebView 内嵌。任一不支持都会砍掉对应路径。
3. IAM 侧能否新增 OAuth 客户端（client_id / redirect_uri / 回调域名）？由谁开通？
4. Host 端（如意插件）是否也要跟着改登录方式，还是继续用本地配置？

### 13.2 待办 B：固化中继服务器地址

**现状问题**：地址散落在 4 处、默认指向第三方公共服务，用户还能在高级选项里随便改成别的 Server。

| 位置 | 内容 | 性质 |
|---|---|---|
| `packages/dsh_remote/lib/src/server/server_api.dart:13` | `defaultRemoteServer = 'https://dsh.r2049.cn'` | 库层默认值 |
| `app/lib/state/hosts_state.dart:374` | `defaultRelayServer = 'https://dsh.r2049.cn'` | App 层默认值（与上面重复定义） |
| `app/lib/remote/relay/relay_backend.dart:182` | `serverLabel => 'dsh.r2049.cn'` | 界面显示用的硬编码字符串 |
| `app/lib/ui/remote/remote_screen.dart:47`、`relay_login_sheet.dart` | 副标题文案、高级选项输入框 | 界面入口 |

另有 `app/lib/l10n/*.arb` 里 3 条含 `dsh.r2049.cn` 的文案（`remoteRestoreServer` / `remoteWebConsoleProvider` / `remoteSelfHostedSignInHelp`），改地址时一并处理，并跑 `python3 app/tool/l10n_merge.py`。

**目标**：默认地址指向**自有中继**，且只有一个来源，改地址不需要动多处。

**要做的三件事**：
1. 消除双份默认值：`dsh_remote` 与 App 各一份 `dsh.r2049.cn`，统一到单一常量（或编译期注入）。
2. 地址改为可配置：建议走 `--dart-define`（如 `RELAY_SERVER`）+ 单一兜底常量，避免再出现"改了一处忘了另一处"。
3. 定夺高级选项里的自定义 Server 是否保留。若要"固化"，应默认隐藏或降级为仅内网调试可见；若不隐藏，需明确它不参与正式分发版本。

**待确认**：自有中继的正式域名/地址还没定，取决于并行进行的中继测试结果（见 13.3）。

### 13.3 与并行任务的分工

**中继服务器的测试由另一个任务在推进中**，本任务不重复做部署与联调，避免两边同时改同一套服务配置。

| 事项 | 归属 |
|---|---|
| 中继服务部署、公网可达性、HTTPS/TURN、压测与稳定性 | **另一个任务（进行中）** |
| 正式中继地址定稿 | 等中继任务结论 |
| 账号适配 IAM 的方案与实现（含扫码 / 密码两种登录入口） | 本任务（待 IAM 信息补齐） |
| 客户端地址固化（13.2 的代码改动） | 本任务，等地址定稿后执行 |
| 手机端 UI 全流程真机验证（含扫码、密码两条登录路径） | 地址与账号都定下来之后 |

### 13.4 可实现性分类

| 事项 | 状态 | 判断依据 | 兜底方案 | 回滚方案 |
|---|---|---|---|---|
| 地址单一化 + `--dart-define` 注入 | 可实现项 | 4 处硬编码已定位，改动局部；现有测试可覆盖 | 地址未定时保留现有默认值 | 还原改动文件，恢复 `dsh.r2049.cn` 默认 |
| 默认地址切到自有中继 | **待确认项** | 依赖 11.3 中继测试结论 | 未定稿前继续用现有地址 | 保留 `relayServerProvider` 手工覆盖入口 |
| App 内渲染二维码（形态 A：App 显示码） | 可实现项 | 库层已有 QR 会话与 `scanUrl` 轮询；只需加一个二维码渲染组件 + 状态页 | 继续用浏览器打开链接 | 保留 `_Waiting` 的原始链接入口 |
| App 扫码（形态 B：相机扫桌面码） | 当前暂不实现项 | 需新增相机权限与二维码解析依赖 | 走 A3 内嵌 IAM 登录页，扫页面上的码 | 不引入权限即退回 A3 / 浏览器 |
| 密码登录提升为正式入口 | 可实现项 | `SelfHostedLoginSheet` 的登录逻辑可复用，去掉"必填服务器地址"即可 | 保留高级选项入口 | 恢复原高级选项形态 |
| IAM 服务端桥接（A1） | 待确认项 | 需 IAM 开通 OAuth 客户端并暴露密码校验；Server 可二开（见 §12），但单账号改多账号是主要工作量 | 改用 A3 内嵌登录页 | 移除新增 provider，回到原 provider 列表 |
| IAM 客户端直连（A2） | 待确认项 | 需改客户端登录链与 token 刷新，工作量最大 | 退回 A1 或 A3 | 保留旧登录路径开关 |
| IAM 内嵌登录页（A3） | 待确认项 | 需实测 IAM 登录页能否在 WebView 内完成回调 | 退回浏览器 OAuth 主路径 | 关闭内嵌开关，走系统浏览器 |
| 密码由 IAM 接口直校验 | **技术不可实现项**（若无条件变化） | 多数统一身份平台不开放明文密码校验接口 | 走 A3 内嵌登录页，密码在 IAM 页面输入 | — |
| 去掉高级选项自定义 Server | 当前暂不实现项 | 内网联调仍需它；正式分发前才收口 | 用编译期开关按构建类型隐藏 | 恢复输入框 |

### 13.5 本节不作为承诺

本节只记录方向与前提，**未做任何代码改动，也没有与中继测试任务合并结论**。动手前需先补齐 11.1.3、11.2 的待确认项，并按仓库规则走方案共识。

登录方式的硬性要求已明确：**扫码登录与账号密码登录两个入口都要有**，不能只保留浏览器 OAuth 一种。具体形态（App 显示二维码 / App 扫码）与实现路径（A1 / A2 / A3）取决于 IAM 实际开放的能力。

## 14. 中继服务器二开可行性（2026-11-07 核实上游源码）

### 14.1 结论先说

**可以二开，且没有许可障碍。** 但要把话说准：**「接 IAM」不是加一个 provider 配置项，而是要把 Server 的单账号模型改成多账号模型**——真正的成本在这一块，不在登录那一行代码。

| 前置条件 | 结论 | 依据 |
|---|---|---|
| 许可允许修改分发 | ✅ | 仓库根 `LICENSE` 为 **MIT**（`THIRD_PARTY_NOTICES.md:120-126` 已登记），允许修改、商用、闭源分发，只需保留版权声明 |
| 源码完整可得 | ✅ | 上游 `apps/server/src` 共 7 个文件（`config.ts` / `gateway.ts` / `ice.ts` / `logger.ts` / `main.ts` / `server.ts` / `store.ts`），合计约 70KB，无二进制黑盒 |
| 官方态度 | ✅ 明确鼓励 | `apps/server/README.zh.md` 的 FAQ：「为什么没有多账号、完整 membership 和 Remote Web？这些能力本身实现门槛不高……**建议按自己的需求修改**」 |
| 是否已有先例 | ✅ 本仓库已改过 | `packages/dsh_remote/tool/e2e/patch-relay-attach.mjs` 就是用字符串锚点替换给上游 `gateway.ts` 挂 relay node 的补丁，注释写明「Fails loudly if upstream moved」 |
| 完整版 Server 是否开源 | ❌ | README 明确「完整 Server Web 的产品形态仍在调整，暂不承诺在本仓库开源」。开源的是**最小自部署版**（单账号） |

### 14.2 认证层的真实现状（改造前）

不要被"provider 列表"迷惑——**开源最小 Server 里没有任何 provider 抽象**，认证写死在一个分支里。

| 环节 | 实现位置 | 真实做法 |
|---|---|---|
| 账号密码校验 | `server.ts` `/api/v1/auth/login`（约 237–246 行） | 直接两次字符串比较：`equal(email, store.account)` 且 `equal(password, config.password)`。账号密码来自环境变量 `DSH_SERVER_ACCOUNT` / `DSH_SERVER_PASSWORD` |
| 登录产物 | 同上 | `secret()` 随机串存进**内存 Map**（`sessions`，key 是 token 的 hash，value **只有过期时间**），8 小时；同时下发 `dsh_session` HttpOnly Cookie |
| 会话校验 | `accountAuth()` | 只判断 token 在 sessions 里且未过期。**不携带任何身份信息**——因为只有一个账号，不需要 |
| 持久化模型 | `store.ts` state schema | `{ version: 1, account, salt, verifier, devices, tokens }`，**单个 `account` 字段为根**；账号变了就清空 `devices` 与 `tokens`（第 39–40 行） |
| 设备归属 | `server.ts` 的 `descriptor()` | `membershipId = account:${hash(store.account).slice(0,16)}`，**所有设备同一个 membershipId** |
| 连接授权 | `gateway.ts` | 全文只有一处 `authorization: 'account'`（约 422 行），**没有任何跨账号校验**，因为不存在第二个账号 |
| 扫码登录 | — | **不存在**。`/api/v1/auth/login` 只有密码一条路。客户端库的 `startQrLogin` 打的是**托管版** `dsh.r2049.cn` 的端点，开源版没有对应路由 |
| 部署形态 | `compose.yaml` | 单容器 + `server-data` 命名卷 + `restart: unless-stopped`，全是环境变量注入，改造成本低 |

### 14.3 接 IAM 的改造分解

四块，按依赖顺序。**第 3 块是主要工作量，不是登录那块。**

| # | 改造块 | 落点 | 改动内容 | 规模 | 风险 |
|---|---|---|---|---|---|
| 1 | 登录分支接 IAM | `server.ts` login 分支 | 把两个 `equal()` 换成「调 IAM 校验 / 验 IAM 签发的 token」，返回账号标识 | 小（几十行） | 低。取决于 IAM 是否开放密码校验接口 |
| 2 | 会话承载身份 | `sessions` Map + `accountAuth()` | value 从 `expiresAt` 改为 `{ account, expiresAt }`，`accountAuth()` 返回账号而非 void，`profile()` 不再返回常量 | 中 | 低。但所有调用 `accountAuth()` 的路由要跟着改签名 |
| 3 | **数据模型多账号化** | `store.ts` + `server.ts` `descriptor()` | state schema 从单 `account` 改为 `accounts: Record<id, {...}>`，`devices` / `tokens` 按账号分区，`membershipId` 按设备所属账号计算；**存量单账号数据要有迁移路径** | **大** | 中高。数据迁移 + 现有 `server-data` 卷里的设备凭据不能丢 |
| 4 | **连接授权按账号隔离** | `gateway.ts` `connect.incoming` | 建立连接前校验双方 `owner_account` 一致，否则拒绝 | 中 | **高（安全）**。不做就是越权：A 账号的手机能连 B 账号的电脑，Noise 加密也救不了——因为身份授权在 Server 侧 |

补充：`gateway.ts` 里还有 relay 分配、TURN 凭据下发等逻辑，多账号后要确认 TURN 凭据也按账号签发（现有 `username=<时间戳>:<deviceId>` 已带 deviceId，问题不大）。

### 14.4 扫码登录的缺口

这是二开里独立的一块缺口，**两条路只能选一条**：

| 做法 | 说明 | 代价 |
|---|---|---|
| 服务端自建二维码会话 | 加 `POST /api/v1/auth/qr`（生成码）+ 轮询状态 + 确认接口，签名沿用现有 session 机制 | 要新增 3 个端点与状态存储；客户端 `startQrLogin` 的字段恰好能对上（它本来就是按托管版协议写的） |
| 走 IAM 登录页（A3） | Server 只留一个「打开 IAM 登录页」的入口，扫码和密码由 IAM 页面提供 | Server 端改动最小，但 App 里是网页体验 |

**建议**：若选 A1（服务端桥接）就必须自建二维码会话；若选 A3 则连第 1 块改造都能省掉一半（只换登录页，不动 `equal()` 比较）。

### 14.5 二开方式：fork，不要继续用字符串补丁

| 方式 | 适用 | 判断 |
|---|---|---|
| 字符串锚点替换（现有 `patch-relay-attach.mjs` 手法） | 挂一个小模块、改一两行 | ⚠️ 只适合 relay node 这种局部挂载。**上游一改锚点就整体失效**，脚本自己都要 `throw` |
| Fork 独立仓库 | 改数据模型、改授权逻辑 | ✅ **本次应该用这个**。改动涉及 `store.ts` schema、`gateway.ts` 授权、登录分支三处联动，补丁方式无法维护 |

Fork 后的维护约定建议：
- 保留 `LICENSE` 与版权声明（MIT 唯一硬性要求）。
- 记录 fork 起点 commit，上游安全修复要能 cherry-pick 回来。
- 与上游协议的线格式**不要动**，否则 `packages/dsh_remote` 客户端与如意插件要同步改，得不偿失。

### 14.6 可实现性分类

| 事项 | 状态 | 判断依据 | 兜底方案 | 回滚方案 |
|---|---|---|---|---|
| Fork `apps/server` 并独立构建 | **可实现项** | MIT 许可 + 源码完整 + 官方鼓励 + 已有补丁先例 | 继续用托管版 `dsh.r2049.cn` | 保留原 `compose.yaml` 与镜像 tag，随时切回 |
| 登录分支换成 IAM 校验（块 1） | 可实现项 | 落点单一，`server.ts` 一处分支 | IAM 不支持密码校验时改走 A3 | 恢复 `equal()` 比较 |
| 会话承载账号身份（块 2） | 可实现项 | 内存 Map 结构简单，改动局限 | 临时用单账号跑通后再改 | 恢复 `expiresAt` 单值 |
| Store 多账号化（块 3） | 可实现项，工作量最大 | schema 集中在一个文件；需写迁移 | 一期可只支持单账号 + IAM 登录，多账号延后 | 保留原 `state.json` 备份，回退旧镜像 |
| Gateway 跨账号校验（块 4） | 可实现项，**安全必做** | `gateway.ts` 只有一处 `authorization: 'account'` 需扩展 | 无兜底——多账号上线前必须做，否则是越权缺陷 | 回退到单账号模式 |
| 服务端自建二维码会话 | 待确认项 | 需先定扫码形态（见 11.1.1）与是否走 A1 | 走 A3 内嵌 IAM 登录页 | 关闭该端点，回退密码登录 |
| 直接对接 IAM 密码校验接口 | **技术不可实现项**（若 IAM 不开放） | 多数统一身份平台不开放明文密码校验 | 走 A3 内嵌登录页 | — |
| 复用上游「完整版 Server」 | 技术不可实现项 | 上游明确不开源完整版 | 自建最小版 + 二开 | — |

### 14.7 风险清单

| 风险 | 影响 | 应对 |
|---|---|---|
| 块 3 数据迁移出错 | 存量设备凭据丢失，所有设备要重新登录 | 迁移前备份 `server-data` 卷；先在同构环境演练 |
| 块 4 漏做跨账号校验 | **跨账号越权**，A 的手机可连 B 的电脑 | 列为一期阻塞项，配一条跨账号连接必须失败的测试 |
| 上游大改导致 fork 偏离 | 无法 cherry-pick 安全修复 | 改动尽量收敛在 4 个落点，不动 `packages/protocol` |
| 误改线协议 | 客户端与插件全要跟着改 | 协议字段只加不改；`packages/dsh_remote` 的 fixtures 当契约测试 |
| 只做块 1、跳过 3/4 | 看起来能用，实为单账号换皮 | 明确分期：一期单账号 + IAM 登录可交付，多账号单独排期 |

## 15. 手机端 IAM 登录完整方案（2026-11-07 实测桌面端登录态）

### 15.1 先厘清一个容易误解的前提

「桌面端如意已经登录 IAM」是事实，但**它登录的 IAM 和中继 Server 用的账号是两套系统，彼此不知道对方存在**。

| 对比项 | 桌面端已登录的 IAM | 中继 Server 的账号 |
|---|---|---|
| 系统 | `https://ai.thchengtay.com/aiserver` | ds-harness-remote 的 `DSH_SERVER_ACCOUNT` |
| 插件 | `@xianxingtong/dsh-ai-server-account` | 无（Server 内置单账号） |
| 凭据形态 | IAM JWT（HS256，24h）+ opaque refreshToken | 账号密码 → 内存 session token |
| 存放位置 | `~/.xianxingtong/.credentials.yaml` 的 `ai-server-account/account` | 环境变量 / `server-data` 卷 |
| 用户标识 | `user.id` / `username` / `email` | 单个字符串 `account` |

实测到的桌面端登录态（值不外泄，只看结构与形态）：

```
status       = active
issuer       = https://ai.thchengtay.com/aiserver
accessToken  = JWT，388 字符，3 段，alg=HS256，有效期 24h
refreshToken = opaque，67 字符（非 JWT）
claims       = user_id, email, role, token_version, sid, bnd, exp, nbf, iat
                （无 iss、无 aud）
user         = { id, username, email, balance, frozen_balance, total_recharged }
```

**所以「手机端呢」的直接答案是**：手机端即使也登录了 IAM，**仍然连不上桌面**——因为中继不认识 IAM，它只认环境变量里那个单账号。桌面端"已登录 IAM"这件事，对中继是隐形的。

要让手机连上，必须**先打通中继与 IAM 的身份识别**，这是所有路径的共同前置。

### 15.2 一个硬约束：中继无法自己验证 IAM 的 token

> **2026-11-07 17:50 更正**：本节结论**已被推翻**，原因是当时探测的路径前缀错了（探的是 `/backend-api/auth/*`，真实 API 在 `/api/v1/*`）。实测：
>
> - `GET {IAM}/api/v1/user/profile`（Bearer）→ 有效 token 返回 `200 {code,data:{id,username,email}}`；无 token → `401 UNAUTHORIZED`；假 token → `401 INVALID_TOKEN`
> - `POST {IAM}/api/v1/auth/login` `{email,password}` → 存在，错误口令返回 `401 INVALID_CREDENTIALS`
>
> 也就是说 **IAM 具备让中继完成身份验证的能力**，P0 外部阻塞不存在。详情与实现见 §22。以下为当时的探测记录，保留作对照。

这一条决定了方案形态，实测证据如下：

| 探测项 | 结果 | 含义 |
|---|---|---|
| JWT 签名算法 | `alg=HS256` | **对称密钥**，第三方没有密钥就无法验签 |
| `iss` / `aud` 声明 | 均缺失 | 没法按标准 OIDC 校验签发方与受众 |
| `/aiserver/.well-known/jwks.json` | 200，但返回 **SPA 的 index.html** | 假 200，实际**不存在** JWKS |
| `/aiserver/.well-known/openid-configuration` | 同上，实为 index.html | **没有 OIDC discovery** |
| `/aiserver/backend-api/auth/{me,userinfo,introspect}` 等 | 全 404 | 常规身份验证接口不存在 |
| 对照：`/backend-api/codex/models` | 无 key → **401**，带 key → **200** | 证明 `backend-api` 前缀是真实 API 区，上面的 404 是真不存在 |

**结论**：现有 IAM **不具备**让中继服务端独立完成身份验证的能力（HS256 无法本地验，又没有 introspect/userinfo/JWKS）。

> **该结论已于 2026-11-08 失效**：IAM 后来提供了标准 OIDC 端点（`/.well-known/openid-configuration`、`/jwks`、`/authorize`、`/token`），中继改为走 OIDC 授权码 + PKCE，用 JWKS 验 `id_token` 签名，外部阻塞解除。实测记录见 §22，联调细节见 `dsh-remote-upstream/docs/iam-oidc-integration.md`。本节保留原文以说明当时为何判定为阻塞。

因此方案有一个**外部阻塞项**：必须由 IAM 侧提供下列任一能力，否则中继无法确认"这个人是同一个人"。

| 需 IAM 提供 | 用途 | 优先级 |
|---|---|---|
| `POST /introspect`（输入 accessToken，返回 user_id 与有效性） | 中继验 token 的唯一可行方式（HS256 前提下） | **必须** |
| 或改为 RS256/ES256 + 提供 JWKS | 中继可本地验签，无需每次回源 | 更优，但要改 IAM |
| 或发放"中继专用"的 client 凭据 + 授权码流程 | 标准 OIDC 路径 | 需 IAM 开 client |

### 15.3 手机端要不要登录 IAM？—— 不必，推荐不登录

关键认知：**手机需要的是中继签发的 device token，不是 IAM 身份本身**。IAM 只在「首次证明我和桌面是同一个人」时用一次。

| 方式 | 手机要登录 IAM 吗 | 用户操作 | 体验 | 前提 |
|---|---|---|---|---|
| **M1 桌面绑定码（推荐）** | ❌ 不需要 | 桌面显示码 → 手机扫码/输码 | 最好，两下完成 | 中继支持 client 绑定码（需二开） |
| **M2 手机自己登录 IAM** | ✅ 需要 | 手机输 IAM 账号密码 / IAM 扫码 | 一般 | IAM 开放登录 + 13.2 的验证接口 |
| **M3 中继独立账号（现状）** | ❌ 不需要 | 手机输另一套账号密码 | 差，记两套密码 | 无，现在就能用 |

**推荐 M1 为主、M2 兜底**：
- 平时用 M1：手机零 IAM 凭据，桌面在线就能授权
- 桌面不在线、需新增手机时用 M2：手机自己登录一次 IAM
- M3 保留为内网调试与 IAM 不可用时的退路

### 15.4 推荐方案端到端流程（M1 为主）

```
桌面如意(已登IAM)        中继 Server              IAM              手机App
     |                      |                     |                  |
     |--① 注册Host(带IAM accessToken)------------->|                  |
     |                      |--② introspect ----->|                  |
     |                      |<-- user_id ---------|                  |
     |<--③ device token ----| owner=iam:<user_id> |                  |
     |                      |                     |                  |
     |--④ 生成绑定码-------->| code → iam:<user_id>|                  |
     |   (界面显示二维码/6位码)                     |                  |
     |                      |                     |                  |
     |                      |<--⑤ 提交码(扫码/输入)------------------|
     |                      |--⑥ 校验码(未用/未过期)                  |
     |                      |---⑦ 签发 device token(同 owner)-------->|
     |                      |<--⑧ 连接(device token)------------------|
     |<=====⑨ Noise 端到端加密(P2P/TURN/Relay) =====>|                  |
```

要点：

| 环节 | 关键设计 |
|---|---|
| ① | 桌面把**已有**的 IAM accessToken 交给中继，不要求重新登录 |
| ② | 中继调 IAM 验证（13.2 的阻塞项）。**只此一次**，之后不再依赖 IAM |
| ③ | 中继签发自己的 device token，`owner_account = iam:<user_id>`。这是长期凭据，走协议已有的 refresh 轮换 |
| ④ | 绑定码 **10 分钟过期、单次消费**，沿用协议 `host-registration-codes` 的既有约束 |
| ⑤⑥⑦ | 手机不需要任何 IAM 凭据，只交一个码 |
| ⑧⑨ | 与现有链路完全一致，Noise IK 端到端加密，中继看不到明文 |

**为什么不让手机直接复用桌面的 IAM token**：IAM accessToken 只有 24h，桌面要长期在线必须能自动续；把 refreshToken 复制到手机等于凭据扩散到多设备，IAM 侧无法区分是哪台设备在用，吊销时会把桌面一起踢掉。**用中继 device token 才是正解**——它本来就有按设备吊销的能力。

### 15.5 三端改造清单

| 端 | 改造 | 依赖 | 规模 |
|---|---|---|---|
| **中继 Server** | ① 加 IAM 身份适配（login 分支换成"收 IAM token → introspect → 写 owner"）<br>② session 承载账号（§12 块 2）<br>③ store 多账号化（§12 块 3）<br>④ gateway 跨账号校验（§12 块 4）<br>⑤ `register-with-code` 扩展支持 `role=client`（协议现状只允许 host）<br>⑥ 新增「账号侧生成绑定码」端点 | IAM introspect 接口 | 大 |
| **桌面如意** | ① Host 注册时带上 IAM accessToken（读 `ai-server-account` 凭据）<br>② 远程面板加「授权手机」入口：生成码 + 显示二维码<br>③ IAM token 过期后自动用 refreshToken 续，再向中继换新 device token | 中继①~⑥ | 中 |
| **手机 App** | ① 新增「扫码绑定」入口：相机扫码 + 手输 6 位码<br>② 新增「用 IAM 账号登录」入口（M2，扫码或密码）<br>③ 登录 UI 按服务端能力动态展示（现有 `providers` 机制可复用） | 中继端点 | 中 |

**手机端扫码要加的依赖**：现有 `pubspec.yaml` 没有二维码解析组件，需引入（如 `mobile_scanner`）并申请相机权限；二维码**渲染**（M1 桌面端显示码）也需要一个轻量组件。

### 15.6 实施顺序（每步都可独立验证）

| 阶段 | 内容 | 验证方式 |
|---|---|---|
| P0 | IAM 侧提供 introspect 或改非对称签名 | 拿真实 token 调通，返回 user_id |
| P1 | 中继：IAM 适配 + session 身份（§12 块 1+2） | 桌面用 IAM token 注册 Host 成功，设备 owner 是 `iam:<user_id>` |
| P2 | 中继：绑定码端点 + `register-with-code` 支持 client | 手工 curl：生成码 → 用码注册 client → 两端 owner 一致 |
| P3 | 桌面：授权手机 UI + 二维码 | 面板能出码，10 分钟过期，二次使用被拒 |
| P4 | 手机：扫码绑定入口 | 真机扫码 → 连上 → 出新消息 |
| P5 | 中继：多账号化 + 跨账号校验（§12 块 3+4） | **跨账号连接必须失败**的测试用例 |
| P6 | 手机：M2 IAM 登录入口（兜底） | 手机独立登录 IAM 后能列出自己的 Host |

**P1~P4 打通就已经能"手机连自己电脑"了**，P5 是上线多用户前必须补的，P6 是体验补充。

### 15.7 可实现性分类

| 事项 | 状态 | 判断依据 | 兜底方案 | 回滚方案 |
|---|---|---|---|---|
| 桌面显示绑定码 + 手机扫码绑定（M1） | **可实现项** | 协议已有匹配码机制可复用；桌面已持 IAM 凭据 | 退 M3 中继账号密码 | 关掉入口，回退密码登录 |
| 手机自己登录 IAM（M2） | 待确认项 | 卡在 13.2：IAM 无 introspect/JWKS，HS256 无法自验 | 只做 M1，M2 延后 | 隐藏入口 |
| 中继验 IAM token | **待确认项（外部阻塞）** | 实测无 introspect、无 JWKS、无 OIDC discovery | 由 IAM 改 RS256 或开 introspect | — |
| `register-with-code` 支持 client | 可实现项 | 协议限定 `role=host`，需改校验；客户端已有对应请求 schema | 不改协议，手机走 M2/M3 | 恢复只允许 host |
| 手机扫码（相机） | 当前暂不实现项 | 需新增加密依赖与权限；P0 不阻塞 | 手输 6 位码 | 不引入权限即只留手输 |
| 桌面 IAM token 过期自动续 | 可实现项 | 凭据里已有 refreshToken 与 expiresAt | 过期后要求重新登录 | 保留手动重登入口 |
| 手机复用桌面 IAM token | **技术不可实现项** | 24h 过期 + 凭据扩散 + 无法按设备吊销 | 用中继 device token 代替 | — |
| IAM 支持标准 OIDC（含 JWKS） | 技术不可实现项（现状） | 无 discovery、无 JWKS，HS256 | 由 IAM 团队改造 | — |

### 15.8 风险与待确认

| 风险 | 影响 | 应对 |
|---|---|---|
| IAM 不提供验证接口 | 整个 M1/M2 无法成立，只能留 M3 | **P0 是唯一硬阻塞**，先谈 IAM |
| IAM token 24h 过期 | 桌面需定期续期，否则无法再注册 Host | 用 refreshToken 自动续；中继 device token 长期有效，断连不影响 |
| 绑定码泄露 | 他人可把自己的手机绑定到你的账号 | 10 分钟 + 单次消费 + 绑定后弹窗确认；协议已有此约束 |
| 跨账号越权（P5 未做） | 任意手机可连任意桌面 | P5 列为上线阻塞项 |
| 手机端多一条相机权限 | 应用商店审核与用户信任 | 仅在扫码时申请，明确文案 |

**待确认（按阻塞顺序）**：
1. IAM 能否提供 introspect / 或改 RS256 提供 JWKS？（**决定方案能否成立**）
2. IAM 是否允许桌面端的 accessToken 被第三方服务验证（跨服务信任）？
3. 绑定码的展示形态：二维码 + 6 位码是否都要？
4. 是否允许多台手机绑同一账号？（协议支持多 Client，确认产品是否要限制）

## 16. 多账号（企业级）方案与成本

### 16.1 现状：上游是**单账号**设计

不是配置没开，而是数据模型和文档都只有一个人：

- 官方 README 第一句：*"A single-account Remote Server ... configured through environment variables."*
- FAQ 明确：*"Why are multi-account support ... not included? These capabilities are not especially difficult to build, but users have different scenarios and trade-offs, so it is reasonable to adapt them to your own needs."*
- 本机实测 `state.json` 结构：

```json
{"version":1,"account":"<唯一账号>","salt":"...","verifier":"...","devices":{"<deviceId>":{...}}}
```

`account` 是**顶层单值**，`devices` 是**扁平表**，没有 owner 字段。

### 16.2 为什么企业级必须解决

单账号下所有同事共用一个登录：

| 问题 | 后果 |
|---|---|
| 设备列表不隔离 | 任何登录的人都能看到并连上别人的电脑 |
| 无法按人吊销 | 一个人离职只能改密码，全员重新授权 |
| 无审计 | 不知道谁在什么时候连了哪台机器 |
| 密码共享 | 无法追责，也不符合最小权限 |

所以「每人一个账号」不是体验优化，是能不能给同事用的前提。

### 16.3 三条路线

| 路线 | 做法 | 隔离方式 | 服务端改动 | 运维成本 | 适合规模 |
|---|---|---|---|---|---|
| **A. 一人一实例** | 每人一个容器 + 独立卷 + 独立地址 | 进程级，天然隔离 | **0** | 每人一个地址/证书，升级要逐个滚 | ≤ 10 人 |
| **B. Fork 改多账号** | 把 `account` 单值改成 `accounts{}`，设备加 `accountId` | 数据级，同一服务 | 中等（见 16.5） | 一套服务，一次升级 | 10 人以上 |
| **C. 网关按子域分流** | 泛域名 + 每个子域一个实例，网关自动建/路由 | 实例级 | 0（只写网关） | 中，要维护实例编排 | 10–50 人 |

三者的共同点：**客户端不用改**。手机端本来只做两件事——填服务器地址、用账号密码登录；账号怎么存、设备怎么隔离全在服务端。

### 16.4 推荐路径

1. **先用 A**，1–2 个实例，把「同事用自己的账号连自己的电脑」真实跑一遍，暴露使用问题（谁需要连谁的机器、是否要跨人协作）。
2. 人数超过 10 或地址管理开始烦，再上 **B**（或先用 C 过渡）。
3. 不建议直接跳到 B：多账号一旦上线就要承担数据迁移和长期跟上游同步的成本，先确认团队真的按"一人一机"用。

### 16.5 B 的改造清单（供评估，未实施）

| 改动点 | 内容 | 难度 |
|---|---|---|
| 数据模型 | `state.json` 升到 v2：`accounts{account:{salt,verifier,devices{}}}`，写迁移函数兼容 v1 | 低 |
| 登录 | `DSH_SERVER_ACCOUNT/PASSWORD` 从单值改为账号表（或接 IAM），登录返回绑定 accountId 的会话 | 低 |
| 令牌 | access/refresh 里带 accountId；刷新时校验仍属同一账号 | 中 |
| 设备 | `devices` 每条加 `accountId`，`GET /api/v1/devices` 按当前账号过滤 | 低 |
| 连接授权 | `connect` 只允许同账号的 host↔client，跨账号直接拒 | 中 |
| Web UI | 登录态 cookie 带 accountId，页面只显示自己的设备 | 中 |
| 测试 | 现有 server 测试 + 新增"跨账号不可见/不可连"用例 | 中 |

**工作量估计**：熟悉 Node/TS 的前提下，MVP 3–5 人日，加回归与上线约 1 周。主要风险不是写代码，而是**长期跟上游同步**——上游还在演进（WebRTC、Remote Web），fork 越深越难合。

### 16.6 企业级还差的其他能力

即使做了多账号，正式给团队用还缺：设备吊销面板、审计日志（谁连了哪台、什么时候）、账号与公司 IAM/SSO 打通（§13 的硬阻塞是 IAM 没有 token 校验接口）、监控告警、数据备份与恢复演练。

### 16.7 一句话结论

**「中继多账号登录」要实现，但不必现在从头改**：单账号是上游的明确设计，不是配置遗漏。最省事的是先一人一实例（零改代码），确认团队用法后再决定要不要 fork 成多账号；客户端在这两种方案下都不用改。

## 17. 下一阶段计划（2026-11-07 定）

按「先验证用法、再投入改造」的顺序，每阶段都有可独立验收的产出。

### 17.1 阶段 1：一人一实例（本周内，零改代码）

| 项 | 内容 |
|---|---|
| 做什么 | 在 `118.196.18.181` 再起一个容器 + 独立数据卷 + 独立账号，给 1 位同事使用 |
| 地址怎么给 | 现有 443 已归你的实例；新实例二选一：① 新端口（如 8443，需在安全组放行）② 子域名（需 DNS + 证书） |
| 验收标准 | 同事用自己的账号登录，**只看到自己的机器**；看不到、也连不上你的 `XBB-4.local` |
| 成本 | 约 30 分钟运维，无代码改动 |
| 风险 | 端口/证书数量随人数线性增长；升级要逐个容器滚动 |

**为什么要先做这一步**：多账号的真实需求（谁能连谁的机器、是否要跨人协作）还没被验证过。先用最小成本跑一轮，避免照着假设去改架构。

### 17.2 阶段 2：中继源码集成 + 多账号（视阶段 1 结论决定）

两种进入方式，选一个：

- **2a. 外部 fork**：fork 上游 `liguobao/ds-harness-remote`，改多账号（§16.5），自己出镜像。
- **2b. 并入自有仓库**：把 `apps/server` + `packages/protocol` 收进如意客户端源码树（§18.2），在同一仓库里改。

| 项 | 内容 |
|---|---|
| 验收标准 | ① 两个账号各自只看自己的设备；② 跨账号连接被拒（有测试用例）；③ 吊销单个设备后该设备立即掉线；④ 原有单账号数据可平滑迁移 |
| 成本 | 3–5 人日 MVP + 回归上线约 1 周 |
| 风险 | 与上游长期分叉；后续上游升级要手工合并 |

### 17.3 阶段 3：企业化配套（暂不排期）

设备吊销面板、审计日志、账号接公司 IAM/SSO（§13 的硬阻塞是 IAM 无 token 校验接口）、监控告警、备份与恢复演练。

## 18. 工作空间迁移与中继源码集成

### 18.1 把仓库移到 `MVP-Server-Demo` 下

> **实际执行记录（2026-11-07 14:2x，已落地）**：没有采用 `MVP-Server-Demo`，仓库已迁到
> `/Users/binny/workspace-sdd/mcp-demo/dsh-Go`（同盘 `mv`，原子 rename，5.8 GB，未复制数据）。
> 校验：顶层 27 项一致、`git` HEAD 未变、仅原有 2 个未跟踪项。
> **遗留**：`app/.dart_tool` 与 `app/build` 里仍有 584 个文件写着旧路径
> `/Users/binny/workspace-sdd/dsh-Go`，下次构建前必须在 `app/` 下执行 `flutter clean && flutter pub get`
> （iOS 另需 `pod install`）。如意侧的插件路径已是稳定位置，不受影响（见下）。

原计划（保留作记录）：当前路径 `/Users/binny/workspace-sdd/dsh-Go`，计划移到 `<MVP-Server-Demo>/dsh-Go`。
**本机尚未找到 `MVP-Server-Demo` 目录**（`/Users/binny`、`/Volumes` 深度 6 内无匹配），迁移前需先确认目标路径。

迁移本身对 git 无影响：remote 是 URL，提交历史与两个远端（`xxt`、`dshapp`）都不依赖本地绝对路径。

**但有一个必须同步改的地方**——如意加载配对插件的路径写死在 profile 里：

```yaml
# ~/.xianxingtong/profiles/desktop/cordis.patch.yml:300
name: /Users/binny/workspace-sdd/dsh-Go/runtime/bridge/desktop-pairing.mjs
```

搬家后不改这一行，**如意下次重启就加载不到插件**（当前运行中的实例不受影响，因为已加载到内存，容易造成"看起来没事"的误判）。

两种处理，推荐第二种：

```bash
# 方案一：跟着改路径（简单，但仍然依赖工作区路径）
sed -i '' 's#/Users/binny/workspace-sdd/dsh-Go#<新前缀>#g' \
  ~/.xianxingtong/profiles/desktop/cordis.patch.yml

# 方案二：把插件放到稳定位置，配置只认这个位置（推荐）
mkdir -p ~/.xianxingtong/phone-pairing
cp runtime/bridge/desktop-pairing.mjs ~/.xianxingtong/phone-pairing/desktop-pairing.mjs
# 再把 cordis.patch.yml 里的 name 改成上面这个路径
```

方案二之后，仓库可以随便挪，插件不受影响；代价是改代码后要重新复制一次（或改成软链接）。

**本机已按方案二执行**（2026-11-07 14:05）：

- 插件副本：`~/.xianxingtong/phone-pairing/desktop-pairing.mjs`（与仓库版本逐字节一致，`node --check` 通过）
- `cordis.patch.yml` 的 `insert.dsh-go-desktop-pairing.name` 已指向该路径，YAML 校验通过（18 个条目）
- 改前备份：`cordis.patch.before-plugin-path.yml`
- **注意**：运行中的如意仍用内存里的旧文件，新路径要等如意下次重启才真正生效；届时若面板消失，先看这一行路径是否存在。

**其余迁移步骤**：

1. 迁移前确认工作区干净：`git status --short`（当前只剩 `.workbuddy/` 与 `docs/ios-ruyi-handoff-2026-11-07.patch` 未跟踪，二者都不入 git）。
2. `mv /Users/binny/workspace-sdd/dsh-Go <目标>/dsh-Go`。
3. 更新如意 profile 的插件路径（见上）。
4. Flutter 构建缓存里带旧绝对路径（`app/build`、`app/.dart_tool`、`app/ios/Flutter/flutter_export_environment.sh`），建议在新位置重建：

```bash
cd <新路径>/app && flutter clean && flutter pub get && \
  cd ios && pod install && cd .. && flutter build ios --simulator --debug
```

5. 验证顺序：① 重启如意 → 看 Remote 面板是否仍在、Host 是否上线；② 装 App 连中继 → 看到 `XBB-4.local`；③ 跑 `flutter test test/remote/hosts_state_test.dart`。
6. **不要**在迁移时删除 `.workbuddy/`（项目记忆在里面）。

### 18.2 把中继服务源码并进如意客户端源码树

你的想法（把中继源码集成进如意客户端源码）在技术上成立，而且**是走多账号路线的必要前提**——否则只能一直依赖外部 fork。

**要拿哪些目录**（上游 `liguobao/ds-harness-remote`，MIT）：

| 目录 | 作用 | 是否必需 |
|---|---|---|
| `apps/server` | 中继服务端（Node 22 + TypeScript） | ✅ |
| `packages/protocol` | 客户端/服务端共用的协议包，server 构建时强依赖 | ✅ |
| `packages/plugin` | 如意侧的 Host 插件（`ds-harness-remote` npm 包） | 可选，改造时要一起升级 |
| `apps/server/web` | Web 登录页/设备页 | 可选，不集成则用自己的页面 |

**建议布局**（保持与上游同构，便于日后 rebase）：

```text
<如意客户端仓库>/
  relay/
    server/        # ← apps/server
    protocol/      # ← packages/protocol
    plugin/        # ← packages/plugin（可选）
  pnpm-workspace.yaml
```

**构建链**：`pnpm install` → `pnpm --filter @dsh-remote/protocol build` → `pnpm --filter @dsh-remote/server build` → `node dist/main.js`（Node 22）。镜像里 `DSH_SERVER_DATA_FILE` 默认 `/data/state.json`，自托管时记得挂持久卷。

**收益**：

- 可以在同一仓库里做多账号改造（§16.5），不用维护独立 fork。
- 中继版本与客户端发版节奏对齐，避免"插件 0.6.x 配服务端 0.5.x"的错配。
- 未来若要内嵌到如意发布包或私有部署流程，源码在手最省事。

**代价与注意**：

- 仓库语言栈变混合（Electron/Node + TypeScript 服务端），需要 `pnpm-workspace` 管理两套依赖。
- 上游仍在演进（WebRTC、Remote Web），集成后**每次同步上游都要手工合并**；建议保留 `upstream` 远程并定期 `git fetch upstream` 看差异。
- 许可证是 MIT，保留版权声明即可商用。
- 这是"把中继代码放进自己的代码库"，**不是修改如意安装包**——如意本体仍是闭源分发，Host 插件仍以插件形式加载。

## 19. 中继多账号登录实施方案（2026-11-07 制定，待决策）

> 本节把 §14（二开可行性）、§16（三条路线与成本）、§17（阶段计划）收敛成一份可执行口径。
> **状态更新（2026-11-07）：用户已要求先给方案、随后实施并测试多账号。** 本轮在独立的 `/Users/binny/workspace-sdd/dsh-remote-upstream` 做本地服务端实现与隔离测试，不修改公网实例、不并入手机仓库、不改上游许可证。选定单实例多账号、同一公网地址覆盖同网/跨网；客户端本期一次一个账号，配置供给账号，跨账号共享暂不开放。以下早期设计如与实际实现冲突，以本轮实施记录为准；真实手机/公网 NAT/TURN 验收另行进行。

### 19.1 目标与边界

| 项 | 内容 |
|---|---|
| 目标 | 一人一账号：登录后只看到自己的设备；跨账号不可见、不可连、不可吊销 |
| 判定标准 | A 账号的手机列设备时看不到 B 的 Host；强行连接被服务端拒绝并留日志 |
| 本期不做 | 组织/角色、跨账号协作（多人连同一台机器）、审计面板、接 IAM |
| 硬前置 | **无**。走本地账号表即可，不依赖 IAM（IAM 路线仍卡在 §15.2） |

### 19.2 路线收敛

**当前决策：用户已选 B（单实例多账号），不先运行 A，也不采用 C。** 下表保留早期备选路线与估算，不能当成当前排期。

| 阶段 | 路线 | 代码改动 | 周期 | 目的 |
|---|---|---|---|---|
| 本周 | A 一人一实例 | 0 | 30 分钟运维 | 验证「一人一机」真实用法，暴露协作需求 |
| 之后 | B 改多账号 | 服务端中等，客户端视 C1/C2 而定 | MVP 3–5 人日 + 约 1 周回归 | 一套服务支持 N 个账号 |
| 不采用 | C 子域分流 | 仅网关 | — | 仅当人数 10–50 且不愿 fork 时再评估 |

### 19.3 服务端设计（B）

#### 19.3.1 数据模型：state.json v1 → v2

现状（§14.2）：`{version:1, account, salt, verifier, devices{}, tokens{}}`，`account` 是顶层单值，`devices` 是扁平表、没有 owner 字段。

v2：

```json
{
  "version": 2,
  "accounts": {
    "<accountId>": { "login": "alice", "salt": "...", "verifier": "...",
                     "createdAt": "2026-11-07T06:00:00Z", "disabled": false }
  },
  "devices": { "<deviceId>": { "...": "...", "accountId": "<accountId>" } },
  "tokens":  { "<tokenHash>": { "accountId": "<accountId>", "deviceId": "<deviceId>", "expiresAt": 0 } }
}
```

- 实施修订：内部租户键 `accountId = sha256(login)` 使用完整哈希；对外 `membershipId = account:<hash(account).slice(0,16)>` 保持旧值兼容。短显示标识不作为唯一授权依据。
- 迁移规则：v1 的 `{account, salt, verifier}` → `accounts[accountId]`；`devices` 每条补 `accountId`；`tokens` 同理。**只加字段，不改既有字段语义**。
- 读盘兼容：保留 v1 读取分支一个发布周期；v2 落盘后不再写回 v1。

#### 19.3.2 会话与令牌

| 环节 | 现状（§14.2） | v2 |
|---|---|---|
| login 产物 | 内存 Map，value 只有 `expiresAt` | value 改 `{accountId, expiresAt}` |
| 会话校验 | `accountAuth()` 返回 void | 返回 `accountId`，所有调用点跟改签名 |
| profile | 返回常量 | 返回当前账号信息 |
| refresh | 原版已经校验 token 对应的 deviceId，并非无归属校验 | 新增 token → device → accountId 一致性校验；刷新走设备令牌，不要求浏览器账号 session |

#### 19.3.3 接口契约（只加不改，禁动线格式，见 §14.5）

| 接口 | 变更 | 兼容性 |
|---|---|---|
| `POST /api/v1/auth/login` | 请求不变；响应 `profile` 增加 `accountId`（可空字段） | 旧客户端忽略新字段 |
| `GET /api/v1/devices` | 按会话 `accountId` 过滤 | 单账号数据下结果不变 |
| `DELETE /api/v1/devices/:id` | 仅允许删本账号设备 | 单账号下不变 |
| `connect.incoming` | 建连前校验 host 与 client 的 `ownerAccount` 相等，不等则 `close(reason=cross-account)` | 单账号下恒等 |
| `register-with-code` | **一期不改**（现仅允许 `role=host`，见 §15.5 ⑤） | 手机绑定码留到 M1（§15.4） |

#### 19.3.4 账号供给（三选一）

| 方式 | 做法 | 运维 | 适用 |
|---|---|---|---|
| **① 环境变量账号表（本轮实现）** | `DSH_SERVER_ACCOUNTS_JSON` 为 `{account,password,disabled?}` 对象数组；不能与旧 `DSH_SERVER_ACCOUNT/PASSWORD` 同时配置，未提供 JSON 时兼容旧配置。密码由部署密钥注入，禁止提交仓库或打印 | 配置变更后重启生效（不是热加载） | 本期无注册 UI；容量待压测 |
| ② 邀请码注册 | 管理端发一次性码，账号自助设密码 | 需要一个小后台 | 10 人以上 |
| ③ IAM | 见 §15，卡在 introspect | — | 待 IAM 改造 |

一期用 ①，**客户端完全不用改**（仍是账号 + 密码登录）。

### 19.4 客户端影响：一个必须提前拍板的限制

**现状（已核对源码，不是推测）**：

- 凭据作用域只到服务器、不含账号：`_scope = sha256(serverUrl.origin)[:24]`，键为
  `dsh_remote.v1.<scope>.{identity,credentials,pins}`
  （`packages/dsh_remote/lib/src/account/remote_account.dart:272`、`:320-322`）。
- App 层是单实例：`relayServerProvider` / `relayBackendProvider` 各一个
  （`app/lib/state/hosts_state.dart:376-383`）。

**范围**：同一服务器下一台手机本期一次只保留一组登录态。源码 `remote_account.dart:547-563` 的默认 `logout(revokeDevice: true)` 会尝试吊销旧设备并删除本地身份，下一次登录生成新身份；不是任意把旧身份转给新账号。若保留旧身份再跨账号注册，应由服务端拒绝所有权转移。

| 选项 | 做法 | 工作量 | 代价 |
|---|---|---|---|
| **C1 一 App 一账号（一期推荐）** | 不改客户端，文档与 UI 明确「换账号需登出」 | 0 | 不能同时看两个账号的设备 |
| C2 真多账号 | ①scope 加 accountId；或 ②App 维护多个 backend 实例 + 账号切换器 | 1–2 人日 | scope 变更会让老用户「看起来被登出」，必须写键迁移（旧键 → 新键，仅当只有一个账号时自动复制） |

结论：**先 C1**；等真出现「一个人有两个账号」的场景再做 C2。

### 19.5 迁移、兜底与回滚

| 项 | 内容 |
|---|---|
| 迁移前备份 | `docker cp <container>:/data/state.json ./state.v1.<时间戳>.json`；再打卷快照 `docker run --rm -v relay-data:/d alpine tar czf - -C /d .` |
| 演练 | 迁移脚本先在副本上 `--dry-run`，输出 `accounts / devices / tokens` 三项计数对比 |
| **兜底**（迁移失败但服务要保持可用） | 起旧镜像 + 旧 `state.json`，退回单账号；人工登记受影响设备 |
| **回滚**（上线后验证不通过） | 镜像 tag 回退到迁移前版本 + 恢复卷快照；触发条件：启动 5 分钟内 schema 校验失败、设备数不一致、任意跨账号连接被放行 |
| 数据不丢的判据 | 迁移前后 `devices` 条数、每台设备的 `membershipId`、未过期 token 数三者一致 |

### 19.6 验收用例（必须自动化，缺一不发布）

1. A 登录后 `GET /devices` 只返回 A 的设备，不含 B 的任何 id。
2. A 用 device token 去连 B 的 host → 被拒，服务端留下 `cross-account` 拒绝日志。
3. 吊销 A 的设备 X 后，X 下一次请求 401，已建立的连接被断。
4. v1 → v2 迁移后：设备数、`membershipId`、token 有效期三项与迁移前一致。
5. 同账号两台设备并发连接 → 允许；不同账号 → 拒绝。
6. A 的 refresh token 不能换出 B 的 access token（越权刷新用例）。
7. 账号置 `disabled: true` 后，该账号所有 token 立即失效。

### 19.7 排期（每步可独立验收）

| 阶段 | 内容 | 验收 | 工作量 | 阻塞 |
|---|---|---|---|---|
| P0 | 迁移脚本 + v2 schema + v1 兼容读 | dry-run 计数一致；旧数据能启动 | 0.5 人日 | 无 |
| P1 | 账号表 + 登录返回 accountId + 会话带身份 | 两账号分别登录，`profile.accountId` 正确 | 1 人日 | 无 |
| P2 | 设备/令牌按账号过滤 + 吊销隔离 | 用例 1、3、7 通过 | 1 人日 | P1 |
| P3 | 跨账号连接校验 | 用例 2、5、6 通过 | 1 人日 | P2 |
| P4 | 灰度：先给自己开第二个账号 | 真机：两台设备互不可见 | 0.5 人日 | P3 |
| P5 | 邀请码注册（可选） | 可自助开户 | 1–2 人日 | P4 |

P0–P4 合计约 4 人日，与 §16.5 的「3–5 人日」一致。

### 19.8 可实现性分类

| 事项 | 状态 | 依据 | 兜底 | 回滚 |
|---|---|---|---|---|
| state.json v2 + 迁移 | 可实现项 | schema 集中在 `store.ts`，v1 字段少 | 保留 v1 读分支 | 卷快照恢复 |
| 账号表（环境变量） | 可实现项 | 现登录就是两次字符串比较 | 退回单账号 env | 恢复旧 compose |
| 会话带 accountId | 可实现项 | 内存 Map 结构简单 | 临时单账号跑通再改 | 恢复 `expiresAt` 单值 |
| 设备/令牌按账号过滤 | 可实现项（安全必做） | 所有认证链路必须绑定设备及所属租户 | 隔离不完整则不开启多账号 | 回退旧镜像与旧备份，禁止忽略所有权字段 |
| 跨账号连接校验 | 可实现项（**安全必做**） | `gateway.ts` 仅一处 `authorization:'account'` | 无兜底——多账号上线前必须做 | 回退单账号 |
| 客户端 C1（一 App 一账号） | 可实现项 | 现状即如此，无改动 | — | — |
| 客户端 C2（scope 加账号） | 当前暂不实现项 | 需改 secret_store 键并做迁移 | C1 | 保留旧键读取 |
| 中继自验 IAM token | 技术不可实现项（现状） | §15.2：HS256 无 JWKS、无 introspect | 账号表 ① | — |
| 跨账号协作（多人连同一台机器） | 待确认项 | 产品是否允许未定 | 维持「仅同账号可连」 | 加白名单前保持拒绝 |

### 19.9 风险

| 风险 | 影响 | 应对 |
|---|---|---|
| 迁移丢设备凭据 | 全员重新登录 | 卷快照 + dry-run + 三项计数校验（§19.5） |
| 漏做跨账号校验 | A 的手机可连 B 的电脑 | P3 列为发布阻塞项，配用例 2 |
| 客户端 scope 变更 | 老用户被登出 | 一期不做 C2；做则必须写键迁移 |
| 与上游长期分叉 | 无法 cherry-pick 安全修复 | 改动收敛在 4 个落点，不动 `packages/protocol` |
| TURN 凭据跨账号 | 可能拿到他人的 TURN 配额 | 现有 `username=<时间戳>:<deviceId>` 已带设备，改为按账号签发即可 |
| 单账号兼容期过长 | 两套代码路径并存 | 兼容期定为一个发布周期，到期删 v1 分支 |
| 许可证范围核验 | 分发时需保留有效授权与第三方声明 | 已核对基线 `20d274a5951d8dcce244f245a8347c601d71048f`：根 `package.json:24` 明确声明 MIT，`packages/plugin/LICENSE` 有 MIT 正文，`apps/server` 等子目录没有独立 LICENSE。先前“整个仓库没有授权”和“可自行补作者 LICENSE”两种说法均不严谨；不替作者添加授权，正式分发前核验打包范围与依赖声明 |

### 19.10 待决策（按阻塞顺序）

1. 一期直接上 B，还是先按 §17.1 用 A 跑一周？
2. 客户端选 C1（一 App 一账号）还是 C2（真多账号）？
3. 账号供给用 ① 环境变量表，还是 ② 邀请码？
4. 是否允许「多人连同一台机器」？（决定块 4 的校验粒度是「同账号」还是「同账号或白名单」）

### 19.11 可商用的中继替代与复刻路径（2026-11-07 补充）

> **核验更正**：根 `package.json` 有 MIT 声明，插件目录有 MIT 正文。下面是早期未充分核验时的备选讨论，并非“无授权”的定论。复刻的工期、许可范围均需独立评估；不能仅凭不复制服务端代码便宣称 clean-room 或商用无风险。本轮按用户明确授权先做本地多账号实现与测试，不启动复刻。保留下列历史对比供追溯：

| 路径 | 做法 | 成本 | 商用合规 | 代价 |
|---|---|---|---|---|
| ① 找作者补 LICENSE | 去上游开 issue 请求挂 MIT/Apache | 5 分钟 | 拿到即彻底解决 | 依赖作者意愿 |
| ② clean-room 复刻薄中继 | 协议从 dsh-Go 自己的 Dart 客户端（`packages/dsh_remote`）反推，服务端全新写 | 约 1 周人日 | 高（不抄上游 server 代码） | 要自己维护中继 |
| ③ 换栈 dsh-tether | 弃用 ds-harness-remote，改 iroh（MIT） | 大，等于重做远程链路 | 高 | 放弃如意现有远程 + §19 白做 |

**为什么复刻中继比想象中便宜**：中继只承担「账号、设备表、连接信令、字节转发」，**不含加密**——Noise IK 是端到端的，中继只转发密文。所以复刻的是那层薄壳，不是加密协议。

**复刻的额外收益**：多账号可以从第一行代码就设计进去，省掉「先单账号 fork、再改多账号」的二次返工，反而比路线 B 的 fork 更省。

**建议**：先走 ①（成本几乎为零）；作者 7 天内无回应或拒绝，再走 ②。③ 只在决定彻底离开 ds-harness-remote 生态时才考虑。

## 20. TODO：保留 iOS 核心功能后整理公开 fork（2026-11-07，暂缓）

> 状态：**暂缓，待当前其他功能完成后再启动**。本节仅记录后续实施方案与待确认事项；目前不改 iOS 代码、不清理字样、不提交、不推送。目标仓库由用户指定为 `git@github.com:cotton1216/dsh-Go.git`，目前不是本地已配置的 remote；现有 `dshapp` 指向 `cotton1216/dsh-app.git`，不可误推。

### 20.1 目标、范围与边界

- 保留当前 `ios-ruyi-handoff` 分支上的 iOS 核心功能及必要的远程连接能力，面向自己的 `dsh-Go` fork 整理可公开的代码分支。
- 清理公开内容中的“如意”“先行通”等敏感字样、个人绝对路径、内部仓库地址及不适合公开的截图/交接记录；但不把真实依赖路径、协议字段、插件标识当作文案做全局替换。
- 仅整理公开 fork 的源码与提交；**不在此任务中**改动生产服务、迁移账号数据、改应用包标识/签名或发布 App。另行进行中的多账号等功能保持原状。
- 仓库 `ASSETS.md` 要求衍生作品对外发布时替换受保留权利保护的名称和美术素材；此事项与“清理字样”不同，正式发布前须另行确认授权或替换范围。

### 20.2 现状证据及关键取舍

| 事项 | 现状证据 | 后续处理 | 状态 |
|---|---|---|---|
| iOS 功能 | 当前分支相对 `main` 有 12 个提交、87 个变更文件，包含 iOS 工程、连接能力和相关测试 | 从已核验的 fork 基线创建隔离分支，选择性移入必要代码，保留当前工作区未提交修改 | 可实现项；fork 基线仍待远程核验 |
| 显示文案 | `app/lib/dev/desktop_attach_preview.dart` 有“如意 · 同一后端” | 如保留演示入口，改为用户确认的中性名称；并检查中英文文案来源与生成流程 | 可实现项；替代名称待确认 |
| 桌面配对路径 | 上述演示入口和 `app/tool/desktop_attach_probe.dart` 依赖 `.xianxingtong/phone-pairing/host.sock`；前者还写有个人绝对路径 | 若仍连接现有桌面 Host，把本机路径改为参数/环境配置并验证兼容；若不需要此演示能力，公开分支不带入仅供演示的入口/探针 | 待确认：是否保留连接现有 Host；由用户决定、实施者验证 |
| 文档与图片 | `docs/ios-ruyi-handoff-2026-11-07.md`、`docs/remote-connection-plan.md` 含交接与环境细节；`docs/assets/ios-ruyi/03-ruyi-desktop-sessions.png` 画面中有相关名称 | 逐项判断公开必要性；优先不纳入内部交接文档、截图和未跟踪补丁，不能只改文件名。**本方案文档本身亦不可未经审查直接推到公开 fork** | 可实现项；具体公开清单待确认 |
| Git 历史 | 当前分支既有提交已经包含相关文案和记录 | 不直接推当前分支，也不以末尾“清理提交”替代历史清理；从干净基线形成新的公开提交，检查可达历史后再推 | 可实现项；不得以强推覆盖现有分支 |
| 独立产品发布 | 包标识、签名、中继默认地址与品牌素材并非“去字样”即可解决 | 本轮不改，正式独立发布另立方案并核验授权、安装更新兼容与服务依赖 | 当前暂不实现项；兜底：仅保留开发分支，不作为正式 App 发布 |
| 保留原提交哈希同时删除该提交中的字样 | Git 提交哈希与内容绑定 | 无法两者兼得；兜底：新建干净公开历史，不复用包含敏感内容的旧提交 | 技术不可实现项（保留原哈希这一限定下） |

### 20.3 待启动时的执行与验收顺序（不是当前行动）

1. **前置核验**：确认 `cotton1216/dsh-Go.git` fork 的基线、远程权限及是否已有目标分支；盘点当前其他功能的合并状态，避免漏带或覆盖。确认公开范围、替代文案和是否要连现有桌面 Host。
2. **隔离整理**：在独立工作分支/工作树中，从 fork 可公开基线选择性移入 iOS 核心实现与必要测试；不要直接推 `ios-ruyi-handoff` 的历史，也不要暂存 `.workbuddy/`、未跟踪 `.patch`、本机凭据与内部交接资料。
3. **兼容处理**：优先改公开可见文案；仅在确认依赖和替代路径后，处理私有 socket 测试入口。保持接口/协议字段、既有包标识与签名不变；若需要变更，另行评审接口契约、数据、安装兼容及回滚。
4. **安全与质量验收**：按语义检查目标词、内部地址、个人路径、凭据及图片画面；检查**拟推送分支的可达提交历史**，而非只检查最终文件。按变更范围运行 Flutter/Dart 分析和测试、运行时相关测试及本地化检查；核对品牌素材使用边界。
5. **推送门槛**：仅在用户确认公开清单和分支后，配置指向准确 fork 地址的独立 remote，逐路径暂存、复核 diff、提交并推指定新分支；不推 `origin`/`dshapp`、不强推、不覆盖默认分支。推送前再次征得用户明确同意。

### 20.4 影响评估、兜底与回滚

- **模块/上下游**：目标是 iOS 客户端和公开仓库内容；若桌面 Host 仍通过现有 socket 连接，路径参数化可能影响模拟器探针及双端会话，必须实测。中继与多账号功能不在本次变更范围。
- **数据结构/一致性/事务**：本方案不迁移生产数据，不更改数据库结构或事务边界；公开分支的代码选择是否触及账号、凭据存储，待实际 diff 复核。
- **兼容性/性能/并发/安全**：不更改协议或包 ID 以降低兼容风险；性能、并发影响待形成实际 diff 后以测试判定；公开信息泄露与历史残留是主要安全风险，推送前逐文件、逐图、逐提交核查。
- **兜底方案**：若 Host 兼容、授权或安全审查未通过，停止推送，保留本地私有分支继续开发；仅以不含内部资料的基础代码供内部验证。此为业务继续推进方式，**不是回滚**。
- **回滚方案**：回滚对象为新建公开工作分支及尚未公开的准备提交；验证失败时停止推送并回到整理前基线，原 `ios-ruyi-handoff` 和现有未提交工作保持不变。若内容已经公开，单纯删除文件或提交不能撤销第三方已获取的数据，须另行评估撤回仓库、轮换受影响凭据及历史处理，故以**推送前阻断**为首要条件。

### 20.5 决策闭环

| 字段 | 当前记录 |
|---|---|
| 已确认结论 | 用户同意“保留 iOS 核心功能、剔除敏感字眼”的方向；**明确要求现在不做，只记录待办** |
| 待用户确认事项 | 启动时确认公开分支/文件清单、替代显示名、是否保留现有桌面 Host 连接、正式推送时机和目标分支 |
| 已接受风险 | 当前暂缓，敏感文案仍在现有分支；不得在清理前将该分支直接推向公开 fork |
| 延期事项 | 公开 fork 整理、兼容验证、安全复核、Git 推送；待当前其他功能完成后重启 |
| 后续负责人 | 用户决定启动及公开边界；实施者负责仓库整理与验证；发布/授权责任人待指定 |
| 计划完成日期 | 待用户确定当前其他功能完成时间后再排期 |
| 状态流转 | 暂缓 → 待用户决策（启动与边界）→ 已达成共识 → 实现中 → 验证中 → 已完成 |

## 21. 单实例多账号：本地实施记录（2026-11-07，本地测试通过、真机待验）

> 用户已明确选择路线二，并要求方案、实施、测试。**当前状态：服务端多账号已在本地完成实现并通过全部自动化测试（Node 67/67、Dart 联测通过），但尚未在真机/公网验收，未部署、未迁移生产数据。** 未改公网容器、真实账号、如意已运行 Host；未提交、推送、发版或合并到手机仓库。§20 公开 fork 暂缓事项保持不动。

### 21.1 决策与变更归属

- 目标：一个中继实例、同一个服务器地址，多用户分别登录，只能发现和连接自己账号的设备。继续保留 LAN/P2P 信令与 Relay 兜底；两种实际网络场景尚未验收。
- 本地开发目录：`/Users/binny/workspace-sdd/dsh-remote-upstream`；上游基线 Commit `20d274a5951d8dcce244f245a8347c601d71048f`。
- 类型：新增多账号能力，复用并修改上游服务端；实施与静态复核：WorkBuddy；原代码来源：`liguobao/ds-harness-remote` 项目，具体文件提交责任人未做 blame，不虚构个人归属。
- 变更日期：2026-11-07；本次 Commit ID：**未提交**。复用理由：保持现有手机与 Host 协议兼容，用户已授权先打通多账号；不将修改版宣称为全新原创插件。
- 一期账号供给采用 `DSH_SERVER_ACCOUNTS_JSON`；App 一次登录一个账号；跨账号共享、自助注册、IAM、原生多账号切换均暂不做。

### 21.2 已写入的代码（尚待运行测试）

| 文件（服务端目录下） | 实现内容 |
|---|---|
| `apps/server/src/store.ts` | 账号配置校验；scrypt 密码验证；完整哈希租户 ID；v1→v2 迁移；账号/设备/令牌归属校验；账号改密、移除或禁用时清理该账号令牌；持久化先成功再更新内存与断开连接 |
| `apps/server/src/server.ts` | 登录 session 带账号；设备注册、详情、在线状态、改名、列表按账号授权；保留既有登录响应与设备令牌刷新协议 |
| `apps/server/src/gateway.ts` | 建立连接前和后续信令/转发、TURN 授权检查账号归属；未完成持久化前不替换正常在线连接；不修改 Noise 算法 |
| `apps/server/src/main.ts` | 新增 JSON 多账号配置入口，与旧单账号环境变量互斥；未提供 JSON 时兼容原配置 |
| `apps/server/tests/multi-account.test.ts` | 新增十个测试用例：配置、列表/详情/改名隔离、分页、设备 ID 夺取阻断、刷新及禁用、跨账号 WebSocket 阻断与同账号 Noise 往返、LAN/P2P 信令、迁移与备份 |
| `apps/server/tests/refresh-recovery.test.ts` | 适配 v2 fixture 的 accountId；损坏 token→device 归属改为断言启动即拒绝且不修改原文件，未删除原刷新恢复测试 |

手机仓库另新增 `packages/dsh_remote/test/multi_account_selfhost_test.dart`，通过现有 Dart API 验证双账号登录、发现设备、刷新、默认退出后切换账号。仅允许 loopback HTTP，账号密码由测试环境变量传入；默认不设置 `RELAY_TEST_BASE` 时明确跳过，不计为通过。

### 21.3 实际接口、存储与兼容边界

- 配置格式：JSON 对象数组，每项字段为 `account`、`password`、可选 `disabled`。密码 12–1024 字符，账号 trim 后唯一。与旧 `DSH_SERVER_ACCOUNT/PASSWORD` 同时配置则拒绝启动，不悄悄选择其中一个。配置密码不得提交或输出到日志。
- 配置增删、改密及禁用在**重启后生效**；本轮未提供动态管理 API，不能声称热禁用。设备自我吊销继续沿用 `/api/v1/devices/self`，存储成功后通知网关断开。
- 内部 `accountId` 使用完整 SHA-256；对外 membershipId 保持旧短格式，仅作兼容标识，不作唯一授权依据。v2 令牌仍保留原 `kind/deviceId/expires/used/recovery`，新增 owner；不存在的 owner 或归属不一致直接拒绝加载。
- 设备列表：`limit` 默认 50、上限 100；按 deviceId 字典序稳定排序；签名 cursor 绑定账号及角色。按租户/角色索引二分定位取页，不再在请求时读取全部租户后内存分页。**兼容缺口**：复核 `server_api.dart:440-472` 与 `remote_account.dart:625-650` 后确认现有 Dart `listHosts` 只请求一页、忽略 nextCursor；账号超过 50 台 Host 时只显示前 50 台。先前认为已循环翻页不正确。本轮未修改客户端业务代码，后续必须补客户端分页读取和测试，不能宣称全量兼容；Web 管理页等调用者也须复核。
- v1 首次迁移先保存 `.v1.bak`（0600、不覆盖）；已有备份内容一致允许重试，不一致拒绝迁移。临时文件独占创建、fsync 后 rename，持久化失败不提交内存状态。
- 历史方案中“只补设备隔离、令牌后置”及“忽略 accountId 回滚”不安全，已撤销；授权链路必须一起验收。

### 21.4 测试证据（2026-11-07 16:40 本地实测通过）

| 验证项 | 结果 |
|---|---|
| 依赖安装 | 用户在自己的 Terminal 执行筛选安装，12.8 秒完成（pnpm store 已缓存，仅补链接）；`vitest`/`tsc`/`tsx`/`zod` 就位 |
| 构建与类型检查 | `protocol`、`webrtc`、`crypto`、`client-core` 依次 `tsc` 通过；`apps/server` 产出 `dist/main.js`；`tsc --noEmit` 0 错误 |
| Dart 客户端回归 | `remote_client_test.dart` 31/31 通过（`00:09 +31: All tests passed!`） |
| Node 全量回归 | `vitest run`：3 文件 / 67 项全通过（`server.test.ts` 53、`refresh-recovery.test.ts` 5、`multi-account.test.ts` 9） |
| 新增多账号用例 | 9/9 通过：双账号列表/详情/改名隔离、签名游标分页、设备 ID 夺取阻断、刷新与禁用、跨账号连接在 Host 收到 incoming 前被拒、同账号 Noise IK 密文往返、LAN/P2P 信令转发、v1 迁移与备份幂等 |
| Dart→新中继真实联测 | **通过**。以 `DSH_SERVER_ACCOUNTS_JSON` 起双账号 loopback 中继（独立临时数据目录、随机密码），`dart test test/multi_account_selfhost_test.dart` 输出 `All tests passed!`：真实 `RemoteAccount` 登录、各自只见自家 Host、刷新轮换、默认登出后再登录另一账号成功 |
| >50 台 Host 分页 | **已修复**：`server_api.dart` 的 `listHosts` 改为跟随 `nextCursor` 循环（每页 `limit=100`、最多 100 页、重复游标即报错），兼容无 `nextCursor` 的老服务端；新增 `test/list_hosts_pagination_test.dart` 3 项用例，客户端回归 31/31、`dart analyze` 无问题 |
| 真机 Wi-Fi 直连、蜂窝网络跨 NAT、TURN、生产迁移 | 均未执行 |

安装过程：Agent 沙箱内安装时被网络代理按请求拒绝（`ERR_PNPM_CODEBUDDY_BROKER_DENY`），改由用户在自己的 Terminal 执行同一命令即成功；未换源、未改锁文件、未降级依赖。为跑 `server.test.ts`，在 `packages/plugin`、`packages/client-core` 的 `node_modules/@dsh-remote/` 下补了指向 workspace 包的软链（仅 `node_modules`，不入 git）。

本地联测注意：该环境对 localhost 也会走代理（直连 `curl` 返回 502），因此健康检查用 `--noproxy '*'`，Dart 运行前清除 `HTTP(S)_PROXY`/`ALL_PROXY` 并设 `NO_PROXY=127.0.0.1,localhost`。这是本机代理配置，不是服务端缺陷。

### 21.5 影响、风险、兜底与回滚

- 模块：仅服务端认证/存储/网关及测试；未改客户端业务逻辑、Host 插件或加密协议。多账号不等于全新的自有 Host 插件。
- 数据：v2 会改变数据文件，旧服务端不可直接读取 v2；本轮只准备迁移逻辑，未打开任何生产 state.json。
- 性能：按租户索引分页已实现，但 JSON 全文件写入、同步 scrypt、原有全局 token/会话/连接上限仍存在。未压测，无 QPS/人数承诺；这不是横向扩展的数据库服务。
- 剩余风险：固定 `.tmp` 若遇进程崩溃残留，会安全拒绝后续写入，需人工核对后处理；父目录掉电持久性、实时吊销实际直连数据面的行为、其他客户端分页和多账号错误提示仍待验证。已知对恶意猜中 deviceId 的所有存在性侧信道未作绝对保证。
- 兜底：测试/授权/迁移验收任一未通过，继续使用现有单账号生产服务，不开放新多账号配置。
- 回滚：将来上线失败时先停新服务，恢复经过校验的旧卷快照及旧镜像；不能把旧二进制直接指向 v2。灰度期间产生的新设备/令牌不会自动回迁，需提前安排停写窗口。本轮无生产变更无需生产回滚。

### 21.6 接续顺序与决策闭环

1. ~~处理依赖安装~~ 已由用户在本机终端完成（12.8 秒）。
2. ~~protocol 构建、类型检查、Node 全量回归~~ 已完成：67/67 通过。
3. ~~loopback 双账号 + Dart 联测~~ 已完成：`All tests passed!`，含登录隔离、刷新、登出切换。
4. 待办：补客户端 `listHosts` 翻页（>50 台 Host）并加用例；补持久化失败注入、即时吊销的实际连接断开用例。
5. 待办：申请公网灰度，真机验证 Wi-Fi 直连与 4G 跨网；未经单独确认不部署、不迁移生产数据。

已确认：单实例多账号方向与本地实施测试授权。未确认/未验收：生产发布、商用分发范围、真机 Wi-Fi/4G、并发容量、公开仓库合并方式。风险未替用户接受。实施/测试责任：WorkBuddy；环境放行、上线批准：用户或指定管理员。状态：**实现已完成 → 本地自动化验证通过 → 公网并行实例已部署 → 待开放端口与真机验收**。

### 21.7 公网并行实例验收记录（2026-11-07 16:50，进行中）

用户选择「并行新实例」，不动现有单账号服务与如意连接。

| 项 | 状态 |
|---|---|
| 镜像构建 | 本地 `docker buildx --platform linux/amd64 -f apps/server/Dockerfile`，标签 `dsh-relay-multi:0.1.0`，264 MB |
| 传输 | `docker save \| gzip \| ssh 'gunzip \| docker load'` 42 秒完成；服务器已载入同名镜像 |
| 容器 | `dsh-relay-multi`，`127.0.0.1:18081→8080`，卷 `dsh-relay-multi-data:/data`，`--restart unless-stopped`，日志显示 `listening on port 8080` |
| 账号配置 | `/root/dsh-relay-multi/accounts.json`（0600，元素为 `account/password` 的**数组**，不是 `{accounts:[]}`）；本机备份 `~/dsh-relay/multi-accounts.env`（0600） |
| Nginx | 新增 `/etc/nginx/sites-enabled/zz-dsh-remote-multi.conf`：`listen 8443 ssl`，复用同一张 IP 证书，反代 `18081`，含 WebSocket 升级与 3600s 超时；`nginx -t` 通过、`reload` 成功；**未改 443 default_server、未动 80/ACME** |
| 原有实例 | 未受影响：`https://118.196.18.181/health` 仍 200，`dsh-relay-server-1` 持续 healthy |
| 本机回环验证 | `https://127.0.0.1:8443/health` → 200 |
| 账号隔离（公网实例实测） | A 登录/注册设备正常；A 的 client 只见自己账号的 Host，B 的 client 见 0 台；B 查 A 的 Host 与在线状态 → **404**；A 重命名 B 的设备 → **404** |
| 公网访问 | 已放行并验证：`https://118.196.18.181:8443/health` → 200，`ssl_verify_result=0`（证书有效至 2026-11-13）；`https://118.196.18.181/health` 仍 200 |
| 真实客户端跨公网 | `dart run bin/remote_probe.dart --server https://118.196.18.181:8443`：账号 A `signed in: binny` 并列出 4 台自己名下 Host；账号 B `signed in: acceptance-b` 后**一台未列出**。临时 state 文件已删除 |
| 真机 Wi-Fi / 4G | 未开始（需真机 App 与在线 Host） |
| 端到端（账号 A，2026-11-07 17:19） | Host 已上线（`role=host`、plugin 0.6.3、能力 lan/p2p/relay）。`remote_probe` 登录后 **639 ms 连通**，`session/list` 返回 10 个会话、`modelCatalog` 正常、`watch` 快照 cursor=19，路径为 **relay**（headless 探针未启用 WebRTC，故不走 LAN/P2P） |
| 隔离（账号 B 主动越权） | B 登录 → `hello.ack` → 发 `connect.request` 指向 A 的 Host → **`error MEMBERSHIP_REQUIRED`**，Host 侧未收到 `connect.incoming`；B 的 host 列表为空 |
| 代码归属 | 已 fork：`cotton1216/ds-harness-remote`，分支 `feat/multi-account`（提交 `13304f7`，基于上游 `38eee5d`）；本地 `origin` 指向 fork、`upstream` 指向上游原仓库。rebase 后重跑测试仍 67/67 |

回滚（任一步失败）：`docker rm -f dsh-relay-multi` → `docker volume rm dsh-relay-multi-data` → 删除 `zz-dsh-remote-multi.conf` 并 `nginx -t && systemctl reload nginx`。以上均不触碰 443 现有服务与其卷 `dsh-relay_relay-data`。

验收继续所需：
1. ~~云控制台放行 TCP 8443~~ 已完成（用户放行，外网 200）。
2. Host 侧（如意）新增一个服务器条目 `https://118.196.18.181:8443` + 账号 A，**保留原 443 配置不动**，验收后可直接切回。
3. 手机 App「自建服务器 · 邮箱登录」填同一地址 + 账号 A，确认能看到该 Host。
4. 逐场景取证：同网看网络标签是否 LAN/P2P；关 Wi-Fi 用 4G 复测；账号 B 登录确认列表为空。

### 21.8 默认中继地址的配置方式（2026-11-07）

**App（dsh-Go）** 改成单一来源 + 构建期可覆盖，不再有多处写死域名：

| 位置 | 行为 |
|---|---|
| `app/lib/remote/relay/relay_defaults.dart`（新增） | `defaultRelayServer = String.fromEnvironment('DSH_DEFAULT_RELAY', defaultValue: 'https://dsh.r2049.cn')`；附 `defaultRelayHost`、`relayHostOf()` |
| `app/lib/state/hosts_state.dart` | 删除本地常量，改为 `export` 上面的定义，调用方无需改导入 |
| `app/lib/ui/remote/relay_login_sheet.dart` | 「自建服务器」表单预填该默认地址（有已保存地址时优先用保存值），用户只填账号密码 |
| `app/lib/remote/relay/relay_backend.dart` | `serverLabel` 由 URL 解析得出，不再写死 `dsh.r2049.cn` |
| `app/lib/ui/remote/remote_screen.dart` | 控制台副标题、额度卡判据改为按 host 比较，自建中继不显示托管额度 |

构建为自有中继：

```bash
flutter build apk --dart-define=DSH_DEFAULT_RELAY=https://118.196.18.181:8443
```

不传该参数时行为与之前完全一致（默认 `dsh.r2049.cn`）。

**插件（fork 的 A 仓库）**：`packages/plugin/src/config.ts` 的 `DEFAULT_REMOTE_SERVER_URL` 支持 `DSH_REMOTE_DEFAULT_SERVER` 环境变量覆盖。**注意**：如意当前运行的是 npm 上发布的 `ds-harness-remote@0.6.3`，改我们 fork 的源码不会影响它；要生效需改用本地构建的插件。插件 Web 侧（`client/*`）在浏览器里读不到环境变量，仍以配置项 `serverUrl` 为准。

**为什么不做成硬编码出厂默认**：8443 证书是 6 天短证书且需自动续期、IP + 非标端口在换机/关端口后会让所有客户端失效。当前做法是「默认可覆盖 + 表单预填」，既能省掉输入，又不把不稳定的地址写死进发行包。


## 22. IAM（如意账号）接入中继：实现与验证（2026-11-07）

### 22.1 一句话结论

**中继可以用 IAM 账号登录了，手机端不需要改任何代码。** 用户在手机或桌面填「IAM 邮箱 + IAM 密码」，中继转由 IAM 认证，账号归属变成 `iam:<user.id>`；同一 IAM 用户在桌面注册的电脑与手机看到的电脑是同一批。

### 22.2 推翻旧结论的关键证据

§15.2 曾判定「IAM 无法被外部验证」，根因是探测路径错了：真实 API 在 `/api/v1/*`，当时探的是 `/backend-api/auth/*`（全 404）。

| 探测 | 结果 | 含义 |
|---|---|---|
| `GET /api/v1/user/profile` 无 token | `401 {"code":"UNAUTHORIZED"}` | 端点存在且强制鉴权 |
| 同上，假 token | `401 {"code":"INVALID_TOKEN"}` | 真的在校验 token |
| 同上，真实 token | `200 data.{id,username,email}` = `9 / 许彬彬 / …` | **可外部验证身份** |
| `POST /api/v1/auth/login {email,password}` 空 body | `400` 且报 `LoginRequest.Email/Password required` | 密码登录接口存在 |
| 同上，错误口令 | `401 {"reason":"INVALID_CREDENTIALS"}` | 真实校验口令 |
| `/.well-known/jwks.json`、`introspect`、OIDC discovery | 仍不存在 | 不需要：回源问 `/user/profile` 即可 |

因此 P0 外部阻塞解除，不必要求 IAM 改 RS256 或新增接口。

### 22.3 方案：中继做 IAM 适配层（客户端零改动）

```
手机/桌面  ──{email,password}──►  中继  ──POST /api/v1/auth/login──►  IAM
                （现有登录表单）        │◄── access_token + user.id ───┘
                                       │  owner = iam:<user.id>
                                       └─► 签发中继 device token（与旧逻辑一致）

桌面（已登 IAM）──{IAM access_token}──►  中继 POST /api/v1/auth/iam
                                       └──GET /api/v1/user/profile──► IAM
```

两种入口，产出同一个 owner：

| 入口 | 谁用 | 客户端改动 |
|---|---|---|
| `POST /api/v1/auth/login {email,password}` | 手机、桌面的现有登录表单 | **无** |
| `POST /api/v1/auth/iam {token}` | 已持有 IAM token 的桌面（免二次输密码） | 需插件支持（可选，见 22.6） |

### 22.4 改动清单（fork 仓库 `feat/multi-account`）

| 文件 | 改动 |
|---|---|
| `apps/server/src/iam.ts`（新增） | IAM 客户端：`parseIamConfig` / `iamLogin` / `iamProfile`；错误分 `AUTH_INVALID` 与 `UNAVAILABLE` |
| `apps/server/src/store.ts` | 账号记录加 `kind: local｜iam` 与 `displayName`；新增 `ensureIamAccount()` 与 `displayNameOf()`；IAM 账号无口令（随机 verifier），`verifyLogin` 显式拒绝 |
| `apps/server/src/server.ts` | 登录分支走 IAM；新增 `/api/v1/auth/iam`；`/auth/me` 返回 displayName |
| `apps/server/src/main.ts` | 读取 `DSH_IAM_BASE` / `DSH_IAM_TIMEOUT_MS`；纯 IAM 部署允许不配本地账号 |

新增环境变量：

| 变量 | 说明 |
|---|---|
| `DSH_IAM_BASE` | IAM 部署地址（含反代前缀），如 `https://ai.thchengtay.com/aiserver`；不设则行为与之前完全一致 |
| `DSH_IAM_TIMEOUT_MS` | 回源超时，1000–30000，默认 10000 |
| `DSH_ALLOW_DEVICE_REBIND` | 设为 `1` 时允许同一台设备换账号（**仅当设备公钥一致**）。默认关闭；用于把已有设备从本地账号迁到 IAM |

### 22.5 安全设计（几个刻意的选择）

| 决策 | 原因 |
|---|---|
| owner 只取 IAM 的 `user.id`，不取客户端传来的邮箱或用户名 | 邮箱大小写/改名都不影响归属，服务端无法被诱导 |
| IAM 账号 verifier 是随机值，且 `verifyLogin` 显式拒绝 `kind === 'iam'` | 双重保证外部账号不能被口令登录取代 |
| IAM 返回 401 → 中继 401；IAM 5xx/超时/404 → 中继 **503 `IAM_UNAVAILABLE`** | 不把「IAM 挂了」误报成「密码错」，运维能区分；503 标记 retryable |
| 错误响应不回显 IAM 的 message/reason | 避免把 IAM 内部错误码透给客户端 |
| 本地账号保留为回落（IAM 失败再试本地） | IAM 故障时运维仍有入口；无本地账号时则纯 IAM 失败 |
| IAM 账号的启用状态不随本地账号配置重置 | 否则每次重启都会把已登录用户踢下线 |
| 关闭 `DSH_IAM_BASE` 后，已存在的 IAM 账号与其设备立即不可用 | 迁移/回滚可预期 |

### 22.6 桌面端要不要改插件？——**不必需**

现有插件 `ds-harness-remote` 的登录表单发的就是 `POST /api/v1/auth/login {email,password}`，**把 IAM 邮箱和密码填进去即可**，中继会转由 IAM 认证。设备身份按 `serverUrl` 分目录存放，所以新增一个 8443 服务器条目会得到全新的 deviceId，不会与旧的 `binny` 账号冲突。

可选的体验优化（需要改插件并让它从本地路径加载）：插件读 `ctx.aiServerSession.current()` 拿到如意已登录的 IAM token，直接调 `/api/v1/auth/iam`，省掉再输一次密码。这一步属于「更好用」而非「才能用」，因此本轮未改插件、未替换如意正在使用的 npm 插件。

> **本条已于 2026-11-09 落地，结论不再成立**：`dsh-remote-upstream` 提交 `0703de1`（`feat(plugin): Host 支持用 IAM 会话自动注册与续期`）实现了 `authorizeHostWithIamToken` —— `packages/plugin/src/server-api.ts` 提供 token 交换（`redirect: manual`，已有设备凭据时返回 `AUTHORIZATION_EXISTS` 不覆盖），`packages/plugin/src/service.ts` 对外暴露该方法并在授权后 `resume` 控制连接。随包插件 `@xianxingtong/ruyi-ai-remote@0.1.2` 的包装层在会话就绪且本地无凭据时自动调用它，实测中继侧 `server-credentials.json` 自动重建、`lastSeen` 同秒更新。**现在桌面端登录后无需再手填 IAM 密码。**

### 22.7 验证记录

| 验证项 | 结果 |
|---|---|
| 服务端类型检查 | `tsc --noEmit` 0 错误 |
| 新增 IAM 用例 | `tests/iam.test.ts` **18/18 通过**（含双 IAM 用户隔离、错误口令、IAM 宕机 503、token 交换同 owner、重启保持、关闭 IAM 后失效、配置解析） |
| 服务端全量回归 | **85/85 通过**（原 67 + 新 18），无回退 |
| **真实 IAM 端到端** | 用本机如意已登录的 IAM token 打本地中继：会话账号 `许彬彬`、设备 owner `iam:9`、同身份二次登录看到同一台 Host、伪造 token `401` |
| 手机端代码 | 本节实施时**未改**（复用现有邮箱登录表单）；**后续 `6600c39` 已补齐**：系统浏览器 OIDC 登录 + `dshgo://auth/callback` 回跳，实现见 `app/lib/remote/relay/iam_oidc_flow.dart`、`app/lib/remote/relay/iam_oidc_client.dart`、`app/lib/ui/remote/iam_link_host.dart`、`app/lib/ui/remote/iam_login_page.dart` |

### 22.8 还没做/边界

- 真机 UI 点击登录未验证（协议层已通）。
- 未做 IAM token 的服务端缓存：每次登录回源一次 `/api/v1/auth/login`，token 交换再回源一次 `/user/profile`；IAM 抖动会直接表现为登录变慢或 503。
- 未做 IAM 用户信息变更同步（改名后需重新登录才会更新 displayName）。
- 未做按 IAM 角色/租户的授权细分，目前所有 IAM 用户平权。

### 22.9 从本地账号迁到 IAM（一次性动作）

设备身份 `deviceId` 是客户端生成的，一旦注册就绑定在某个 owner 上。把如意从 `binny` 换成 IAM 账号时，同一台设备会用同一个 `deviceId` 重新注册，默认会被 404 拒绝（跨账号防夺取）。

两种处理：

1. **开 `DSH_ALLOW_DEVICE_REBIND=1`（推荐，本次已开）**：设备重新注册时若 `identityKey` 与库中记录一致，允许 owner 变更；旧账号的索引同步重建，立即看不到这台设备。公钥不一致仍按 404 处理，不会变成"谁都能抢设备"。
2. **不动服务端，改客户端身份**：删掉该服务器下的本地设备身份（相当于重装），得到全新 `deviceId` 后重新注册。

迁移后的表现：如意里就该服务器重新登录一次 IAM 邮箱+密码 → 设备自动改属 `iam:<id>` → 手机用同一 IAM 账号登录即可看到它。

**注意**：`DSH_ALLOW_DEVICE_REBIND` 是迁移期开关，迁移完成后建议关掉，回到"设备永不换账号"的严格状态。

## 23. Host 设备名的自定义能力（2026-11-10 核实源码，待实现）

### 23.1 问题

手机端设备列表、`@设备名` 调用、中继后台看板，显示的都是 Host 的 `descriptor.name`。当前这个名字**只能从系统主机名兜底**，实际后果是：

- 装了 `.14` 分发包的同事，Host 名字都是各自的 `hostname()`；
- macOS 默认主机名常是 `MacBook-Pro`、`MacBook-Air` 这类重复值，几个人之间**在手机列表里分不清谁是谁**；
- 客户端 UI **没有任何改名入口**（已核实：`packages/plugin/src/client.ts` 只有读取 `device.name`，无 rename 控件，locale 里也没有相关文案）。

### 23.2 名字从哪来（已核实）

优先级链在 `packages/plugin/src/config.ts:219`：

```ts
deviceName: parsed.deviceName ?? env.DSH_REMOTE_DEVICE_NAME ?? hostname()
```

| 优先级 | 来源 | 说明 |
|---|---|---|
| 1 | `config.deviceName` | 长度 1–80，`z.string().trim().min(1).max(80)`（`config.ts:175`） |
| 2 | `DSH_REMOTE_DEVICE_NAME` 环境变量 | 适合批量分发时按机器注入 |
| 3 | `hostname()` | 当前生效的兜底，因为 `identity.mjs` 里 remote 行没配 `deviceName` |

改配置后**会自动生效**，`identity-store.ts:125`：

```ts
if (record.name !== deviceName) {
  record = { ...record, name: deviceName }
  await atomicJsonWrite(devicePath, record, 0o600)
}
```

每次 `loadOrCreate` 比对当前配置名，不一致就重写 `device.json`。**`deviceId` 与密钥不变，不影响已有配对与授权。**

### 23.3 中继侧名字怎么更新（两条路）

中继把名字存在 `devices[deviceId].descriptor.name`（`store.ts:355` 整条 descriptor 覆盖写入）。

| 路径 | 机制 | 现状 |
|---|---|---|
| A. 重新注册时带上 | `register()` 用新 descriptor 全覆盖 | 自动，下次重连即更新 |
| B. 改名接口 | `POST /api/v1/devices/{deviceId}/name`，body `{ "name": "..." }` | **服务端已实现**（`server.ts:515`），**客户端未调用** |

接口自带越权保护：`store.getOwned(deviceId, session.accountId)` —— 只能改自己账号下的设备。

### 23.4 能力边界（关键，别误解）

名字存在**设备记录**里，不在「账号-设备」关系里。所以：

| 场景 | 支持 | 原因 |
|---|---|---|
| 同账号多台 Host 各自不同名 | ✅ | 每台 `deviceId` 不同，各有自己的 name |
| 不同账号下各自 Host 不同名 | ✅ | 账号本身是隔离维度，互不干扰 |
| **一台设备在两个账号下用两个名字** | ❌ | 一个 `deviceId` 只有一条记录、一个 `name` 字段 |
| 一台机器改密码/换登录方式后名字保持 | ✅ | 名字跟设备走，不跟登录方式走 |

**「A 账号里叫 X、B 账号里叫 Y」当前做不到**，这是数据模型的硬边界，不是没做 UI 的问题。

### 23.5 分阶段方案

#### 阶段一：零改动（立刻可用，本轮建议先这么办）

按人/按机器改**系统主机名**，或设环境变量。适合「机器本来就按人分」的小团队。

| 做法 | 操作 | 代价 |
|---|---|---|
| 改系统主机名 | macOS：系统设置 → 通用 → 共享 → 本地主机名 | 影响本机其它用 hostname 的程序 |
| 环境变量 | `export DSH_REMOTE_DEVICE_NAME="许彬彬的MacBook"` | 每次启动需有，建议写 `~/.zshrc` 或 launchd |
| 写入分发配置 | 在各自 profile 的 remote 行加 `deviceName` | 每台机器单独维护，不能共用一份包 |

#### 阶段二：客户端加改名入口（推荐下一步做，工作量小）

服务端接口现成，只需在客户端设备列表加一个「重命名」按钮 → 调 `POST /api/v1/devices/{deviceId}/name`。

需要动的文件：

| 文件 | 改动 |
|---|---|
| `packages/plugin/src/client.ts` | 设备列表（约 L555 附近）增加改名入口，调 rename 接口 |
| `packages/plugin/src/client-runtime.ts` | 若经 `control()` 通道转发，需加一个控制命令 |
| `packages/plugin/src/client-locale.ts` | 补 `renameDevice` / `renameHint` 等中英文案 |

注意：`vendor/upstream` 是固定输入（`manifest.json` 锁字节），**不能改 vendor**，所有改动走包装层 `src/`。

#### 阶段三：一设备多账号各自命名（不建议，除非明确需要）

要把 `name` 从 `devices[deviceId].descriptor` 迁移到「账号-设备关联」层（如 `accountDeviceNames[accountId][deviceId]`）。涉及：

- `packages/protocol`：descriptor 结构与校验
- `apps/server/src/store.ts`：存储结构与 `state.json` 迁移
- `apps/server/src/server.ts`：rename 接口语义
- 客户端展示层：按当前账号取名字

这是结构性改动，**除非业务明确要「一人多账号、每个账号对同一台机器用不同备注」，否则不做**。

### 23.6 待确认

- [ ] 目标用户规模：几台机器？是同一批人长期用还是流动？
- [ ] 是否需要「一人多账号不同备注」——决定阶段三是否立项
- [ ] 阶段二是否本轮做（约 1 个客户端改动 + 文案 + 测试）
- [ ] 若走阶段一，是否统一约定命名规则（如「姓名-机器型号」），避免再次重名

### 23.7 相关代码位置（省得再找）

| 位置 | 内容 |
|---|---|
| `packages/plugin/src/config.ts:175,219` | `deviceName` 校验与优先级链 |
| `packages/plugin/src/identity-store.ts:90-136` | `loadOrCreate` / `readIdentity`，改名写回 `device.json` |
| `packages/plugin/src/client-runtime.ts:189,247` | 运行时加载身份、status 暴露 `deviceName` |
| `packages/protocol/src/index.ts:911-919` | `hostDeviceDescriptorSchema`，`name` 字段校验 |
| `apps/server/src/store.ts:344-370` | `register()` 整条 descriptor 覆盖 |
| `apps/server/src/store.ts:443-446` | `rename()` |
| `apps/server/src/server.ts:515-522` | `POST /api/v1/devices/{id}/name` 路由与越权校验 |
| `ai-server-desktop/clients/distributions/ai-server/identity.mjs` | 分发配置里 remote 行，目前**无** `deviceName` |
