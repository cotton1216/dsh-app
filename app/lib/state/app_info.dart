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

  /// The app's name as the phone shows it: launcher, Recents, notifications, system
  /// settings, the licence page. Matches `android:label` in AndroidManifest.xml.
  static const name = 'DSH Go';

  /// The in-app wordmark: the drawer's lockup, the welcome page and the brand mark's
  /// spoken label.
  static const wordmark = 'DSH';

  /// Required wording: the app is built on DSH but is not an official DeepSeek product.
  /// Shown where legal text lives (the licence page).
  static String get disclaimer => appL10n.stateAppDisclaimer;

  /// The line under the brand mark (welcome page, 关于 dsh-go).
  static String get slogan => appL10n.appSlogan;

  static const deepseekPlatform = 'https://platform.deepseek.com/api_keys';
  static const remoteConsole = 'https://dsh.r2049.cn/app';

  /// 企业 IAM 站点根（登录授权页所在）。自建部署可用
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

  /// OIDC 客户端 ID，由 IAM 管理员注册后通过 `--dart-define` 传入。
  /// 为空表示这套构建还没有可用的 OIDC 客户端，界面上不显示登录入口。
  static const iamOidcClientId = String.fromEnvironment('DSH_IAM_OIDC_CLIENT_ID');

  /// DSH Remote's upstream, credited under the DSH Remote card as its GitHub
  /// handle and name.
  static const remoteProject = 'liguobao/ds-harness-remote';
  static const remoteProjectUrl = 'https://github.com/$remoteProject';
}
