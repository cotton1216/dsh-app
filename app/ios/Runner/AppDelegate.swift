import Flutter
import UIKit

/// iOS 侧的 `dsh/links` 通道，与 Android `links/LinksPlugin.kt` 同契约：
///
/// - Dart 的 `AppLinks` 起来后调一次 `ready`；之前攒下的深链（冷启动）按
///   到达顺序以 `link` 调用推过去，每条只投一次。
/// - 之后到达的 `dshgo://` 直接推给 Dart。`https` App Links 未启用，不接。
/// - `dshgo://auth/callback` 是企业 IAM OIDC 的回跳；分享码、论坛、页面
///   跳转也走同一个 scheme，由 Dart 的 LinkRouter 分流，这里不做业务判断。
///
/// 只处理自定义 scheme，**不碰** `client_secret`、令牌或任何账号口令。
final class DshLinksChannel: NSObject {
  static let shared = DshLinksChannel()

  private var channel: FlutterMethodChannel?
  private var ready = false
  private var pending: [[String: Any]] = []
  private var lastURL: String?
  private var lastDelivered: Date?

  /// 隐式引擎就绪后拿到 messenger（工程用 UIScene，注册在这里而不是 init）。
  func attach(registry: FlutterPluginRegistry) {
    let registrar = registry.registrar(forPlugin: "DshLinksChannel")
    NSLog("DshLinks/ios: attach called registrar=\(registrar != nil)")
    guard channel == nil, let registrar = registrar else { return }
    bind(messenger: registrar.messenger(), source: "pluginRegistry")
  }

  private var boundSource: String?

  /// 兜底：插件注册表的 messenger 可能不属于正在跑 Dart 的引擎（实测消息送不到
  /// Dart、`ready` 永远收不到）。窗口里那个 FlutterViewController 的 messenger
  /// 一定是 UI 引擎的，一旦拿到就用它覆盖注册表的绑定。
  func attach(hostWindow window: UIWindow?) {
    guard boundSource != "flutterViewController",
          let controller = window?.rootViewController as? FlutterViewController else { return }
    NSLog("DshLinks/ios: attach from rootViewController (was \(boundSource ?? "nil"))")
    bind(messenger: controller.binaryMessenger, source: "flutterViewController")
  }

  private func bind(messenger: FlutterBinaryMessenger, source: String) {
    let channel = FlutterMethodChannel(name: "dsh/links", binaryMessenger: messenger)
    self.channel = channel
    self.boundSource = source
    NSLog("DshLinks/ios: channel bound via \(source)")
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return }
      NSLog("DshLinks/ios: method=\(call.method)")
      switch call.method {
      case "ready":
        self.ready = true
        result(true)
        let held = self.pending
        self.pending.removeAll()
        NSLog("DshLinks/ios: ready, flushing \(held.count) pending")
        for event in held { channel.invokeMethod("link", arguments: event) }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  /// AppDelegate 与 SceneDelegate 都可能被系统调用；按 URL + 时间窗去重，
  /// 避免同一条回跳被投递两次（Dart 侧会把第二次当成重复回调）。
  func handle(_ url: URL) {
    guard url.scheme?.lowercased() == "dshgo" else {
      NSLog("DshLinks/ios: ignore scheme=\(url.scheme ?? "nil")")
      return
    }
    let text = url.absoluteString
    let now = Date()
    if text == lastURL, let last = lastDelivered, now.timeIntervalSince(last) < 2 {
      NSLog("DshLinks/ios: duplicate within 2s, dropped")
      return
    }
    lastURL = text
    lastDelivered = now

    let event: [String: Any] = ["uri": text]
    if ready, let channel = channel {
      NSLog("DshLinks/ios: deliver to dart")
      channel.invokeMethod("link", arguments: event)
    } else {
      NSLog("DshLinks/ios: buffered (ready=\(ready) channel=\(channel != nil))")
      pending.append(event)
    }
  }
}

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // 深链冷启动：通道还没建，先攒着。
    if let url = launchOptions?[.url] as? URL {
      DshLinksChannel.shared.handle(url)
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  /// 系统浏览器用 `dshgo://auth/callback` 把 IAM 结果送回来。
  /// 使用 UIScene 时，SceneDelegate 没实现 openURLContexts 就会回落到这里。
  override func application(
    _ app: UIApplication,
    open url: URL,
    options: [UIApplication.OpenURLOptionsKey: Any] = [:]
  ) -> Bool {
    let ours = url.scheme?.lowercased() == "dshgo"
    if ours { DshLinksChannel.shared.handle(url) }
    return ours || super.application(app, open: url, options: options)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    DshLinksChannel.shared.attach(registry: engineBridge.pluginRegistry)
  }
}
