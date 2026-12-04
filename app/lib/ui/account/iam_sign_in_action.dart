import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../remote/iam/iam_login_controller.dart';
import '../../state/engine_control.dart';
import '../../state/onboarding_state.dart';

/// 如意账号登录动作：引导页的卡片和启动门共用一条路径。
///
/// 模型目录要写进引擎，所以先把本机引擎拉起来；引擎起不来时交给登录流程
/// 自己报错（授权本身不需要引擎，拿到目录后引擎连上会自动补写）。
Future<IamLoginState> startRuyiSignIn(WidgetRef ref, {bool onboarding = false}) async {
  // 登录成功的那一刻启动门会立刻换页，引导页/登录卡片随之 dispose；此后再碰
  // `ref` 会抛 "Using \"ref\" when a widget is about to or has been unmounted
  // is unsafe"。这里先把容器存下来，await 之后只用容器读写 provider。
  final container = ref.container;
  final current = container.read(iamLoginProvider);
  if (current.busy) return current;
  try {
    await EngineControl.ensureStarted(container);
  } catch (_) {
    // 引擎起不来时，写模型那一步会给出提示。
  }
  await container.read(iamLoginProvider.notifier).signIn(modelsOnly: current.relaySignedIn);
  final state = container.read(iamLoginProvider);
  if (state.signedIn && onboarding) {
    await container.read(onboardingPrefsProvider.notifier).setKeySkipped(false);
  }
  return state;
}
