import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  /// iOS 13+ 的自定义 scheme 回跳首先到这里（Info.plist 配了
  /// UIApplicationSceneManifest）。AppDelegate 的 application(_:open:options:)
  /// 是回落；两条路径在 DshLinksChannel 里按 URL 去重。
  override func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    // 窗口里的 FlutterViewController 才是跑 Dart 的 UI 引擎，通道优先绑它。
    let window = (scene as? UIWindowScene)?.windows.first
    DshLinksChannel.shared.attach(hostWindow: window)
  }

  override func scene(
    _ scene: UIScene,
    openURLContexts URLContexts: Set<UIOpenURLContext>
  ) {
    NSLog("DshLinks/ios: scene openURLContexts count=\(URLContexts.count)")
    for context in URLContexts {
      DshLinksChannel.shared.handle(context.url)
    }
    super.scene(scene, openURLContexts: URLContexts)
  }
}
