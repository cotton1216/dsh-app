import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  /// iOS 13+ 的自定义 scheme 回跳首先到这里（Info.plist 配了
  /// UIApplicationSceneManifest）。AppDelegate 的 application(_:open:options:)
  /// 是回落；两条路径在 DshLinksChannel 里按 URL 去重。
  override func scene(
    _ scene: UIScene,
    openURLContexts URLContexts: Set<UIOpenURLContext>
  ) {
    for context in URLContexts {
      DshLinksChannel.shared.handle(context.url)
    }
    super.scene(scene, openURLContexts: URLContexts)
  }
}
