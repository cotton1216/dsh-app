import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../remote/iam/iam_login_controller.dart';
import '../../state/engine_control.dart';
import '../../state/onboarding_state.dart';

/// 如意账号登录动作：引导页的卡片和启动门共用一条路径。
///
/// 模型目录要写进引擎，所以先把本机引擎拉起来；引擎起不来时交给登录流程
/// 自己报错（授权本身不需要引擎，拿到目录后引擎连上会自动补写）。
Future<IamLoginState> startRuyiSignIn(WidgetRef ref, {bool onboarding = false}) async {
  final current = ref.read(iamLoginProvider);
  if (current.busy) return current;
  try {
    await EngineControl.ensureStarted(ref.container);
  } catch (_) {
    // 引擎起不来时，写模型那一步会给出提示。
  }
  await ref.read(iamLoginProvider.notifier).signIn(modelsOnly: current.relaySignedIn);
  final state = ref.read(iamLoginProvider);
  if (state.signedIn && onboarding) {
    await ref.read(onboardingPrefsProvider.notifier).setKeySkipped(false);
  }
  return state;
}
