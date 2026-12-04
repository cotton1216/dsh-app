import 'package:dsh_app/remote/iam/iam_login_controller.dart';
import 'package:dsh_app/ui/account/ruyi_login_page.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'support.dart';

/// 登录门只在按钮被点后才碰网络与引擎，渲染时给一个空状态的假控制器。
class _IdleIam extends IamLoginController {
  @override
  IamLoginState build() => const IamLoginState();

  @override
  Future<void> signIn({bool modelsOnly = false}) async {}
}

List<Override> _overrides() => [iamLoginProvider.overrideWith(_IdleIam.new)];

void main() {
  goldenBoth(
    'ruyi_login',
    () => RuyiLoginPage(onDone: () {}, onSkip: () {}),
    overrides: _overrides,
  );
}
