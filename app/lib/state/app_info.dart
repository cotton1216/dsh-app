import '../l10n/l10n.dart';

/// Build-time app metadata.
///
/// There is no package_info plugin in the dependency set, so the version is a
/// constant kept in sync with `pubspec.yaml` (`version: 1.0.2+1`). Release builds can
/// override it: `flutter build apk --dart-define=DSH_APP_VERSION=1.2.0+7`.
abstract final class AppInfo {
  static const version = String.fromEnvironment('DSH_APP_VERSION', defaultValue: '1.0.2+1');

  /// "1.0.0 (1)" for display.
  static String get displayVersion {
    final parts = version.split('+');
    return parts.length == 2 ? '${parts[0]} (${parts[1]})' : version;
  }

  /// 手机上的应用名：桌面图标、多任务、通知、系统设置、许可页。
  /// 与 `AndroidManifest.xml` 的 `android:label`、iOS 的 `CFBundleDisplayName` 保持一致。
  static const name = '如意 AI';

  /// The in-app wordmark: the drawer's lockup, the welcome page and the brand mark's
  /// spoken label.
  static const wordmark = '如意 AI';

  /// Required wording: the app is built on DSH but is not an official DeepSeek product.
  /// Shown on the About and licence pages.
  static String get disclaimer => appL10n.stateAppDisclaimer;

  /// The line under the brand mark (welcome page, 关于 dsh-go).
  static String get slogan => appL10n.appSlogan;

  /// The original DSH Go author and their personal profiles, not project pages.
  static const author = 'ccch1mneyyy';
  static const authorBilibiliName = 'ccchimneyyy';
  static const authorBilibiliUrl = 'https://b23.tv/9WBns6Y';
  static const authorXHandle = '@cccch1mneyyyy';
  static const authorXUrl = 'https://x.com/cccch1mneyyyy';
  static const authorGithubUrl = 'https://github.com/ccch1mneyyy';

  static const deepseekPlatform = 'https://platform.deepseek.com/api_keys';

  /// 企业 IAM 站点根（如意客户端自己的登录页所在）。自建部署可用
  /// `--dart-define=DSH_IAM_ISSUER=...` 覆盖，不要把地址写死在某处。
  static const iamIssuer = String.fromEnvironment(
    'DSH_IAM_ISSUER',
    defaultValue: 'https://ai.thchengtay.com/aiserver',
  );

  /// IAM 标准 OIDC 的 issuer。注意它与 [iamIssuer] 不是同一套：
  /// `/aiserver` 只服务如意桌面端自己的登录页，`/iam` 才是文档里的 OIDC。
  static const iamOidcIssuer = String.fromEnvironment(
    'DSH_IAM_OIDC_ISSUER',
    defaultValue: 'https://ai.thchengtay.com/iam',
  );

  /// OIDC 客户端 ID（IAM 管理员 2026-11-08 注册）。这是公开标识，不是密钥；
  /// `client_secret` 只存在于中继服务器环境变量中，绝不进 App。
  /// 自建 / 另一套 IAM 可用 `--dart-define=DSH_IAM_OIDC_CLIENT_ID=...` 覆盖。
  static const iamOidcClientId = String.fromEnvironment(
    'DSH_IAM_OIDC_CLIENT_ID',
    defaultValue: 'dsh-remote-mobile',
  );
}
