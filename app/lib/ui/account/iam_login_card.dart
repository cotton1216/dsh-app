import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../remote/iam/iam_login_controller.dart';
import '../../state/engine_control.dart';
import '../../state/onboarding_state.dart';
import '../common/brief_notice.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

/// 如意账号（IAM）登录入口：统一身份授权后自动导入账号内的模型，不需要
/// 手工粘贴 Key。引导页和「模型与账号」页共用这一张卡片。
class IamLoginCard extends ConsumerStatefulWidget {
  const IamLoginCard({super.key, this.onboarding = false, this.onSignedIn});

  /// 首次引导：登录成功也算“已经有模型可用”，不再卡在 Key 这一步。
  final bool onboarding;

  /// 登录完成后的回调；不传时卡片自己弹一条结果提示。
  final ValueChanged<IamLoginState>? onSignedIn;

  @override
  ConsumerState<IamLoginCard> createState() => _IamLoginCardState();
}

class _IamLoginCardState extends ConsumerState<IamLoginCard> {
  Future<void> _signIn() async {
    if (ref.read(iamLoginProvider).busy) return;
    FocusScope.of(context).unfocus();
    // 模型要写进引擎：先把本机引擎拉起来（已连着远程主机时是空操作）。
    try {
      await EngineControl.ensureStarted(ProviderScope.containerOf(context, listen: false));
    } catch (_) {
      // 引擎起不来时写模型那一步会给出提示。
    }
    await ref.read(iamLoginProvider.notifier).signIn();
    final state = ref.read(iamLoginProvider);
    if (!mounted || !state.signedIn) return;
    if (widget.onboarding) {
      await ref.read(onboardingPrefsProvider.notifier).setKeySkipped(false);
      if (!mounted) return;
    }
    if (widget.onSignedIn case final done?) {
      done(state);
    } else {
      showBriefNotice(context, context.l10n.iamDone(state.accountName ?? '', state.modelCount));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final state = ref.watch(iamLoginProvider);
    final status = state.statusText;
    final error = state.error;
    return GlassSurface(
      tier: GlassTier.card,
      borderRadius: AppShape.radiusLg,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(AppIcons.account, size: 22, color: theme.colorScheme.onSurfaceVariant),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l10n.iamSignInTitle, style: theme.textTheme.titleSmall),
                    const SizedBox(height: 3),
                    Text(
                      l10n.iamSignInHint,
                      style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          FilledButton.tonalIcon(
            onPressed: state.busy ? null : _signIn,
            icon: state.busy
                ? SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2, color: theme.colorScheme.onSurfaceVariant),
                  )
                : const Icon(AppIcons.account, size: 18),
            label: Text(state.signedIn ? l10n.iamSignedIn : l10n.iamSignInButton),
          ),
          if (status != null) ...[
            const SizedBox(height: 8),
            Text(
              status,
              style: theme.textTheme.bodySmall?.copyWith(
                color: state.signedIn ? colors.success : colors.textTertiary,
              ),
            ),
          ],
          if (error != null) ...[
            const SizedBox(height: 8),
            Text(error, style: theme.textTheme.bodySmall?.copyWith(color: colors.danger)),
          ],
        ],
      ),
    );
  }
}
