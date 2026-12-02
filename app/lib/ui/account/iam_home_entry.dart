import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../remote/iam/iam_login_controller.dart';
import '../../state/engine_control.dart';
import '../common/brief_notice.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

/// 首页空状态顶部的一条如意账号入口。登录会走与 Harness 一致的两段
/// IAM 授权：先登录中继并注册设备，再用第二次授权换模型并注入当前引擎。
class IamHomeEntry extends ConsumerWidget {
  const IamHomeEntry({super.key});

  Future<void> _signIn(BuildContext context, WidgetRef ref) async {
    final current = ref.read(iamLoginProvider);
    if (current.busy) return;
    try {
      await EngineControl.ensureStarted(ProviderScope.containerOf(context, listen: false));
    } catch (_) {
      // 引擎起不来时，写模型那一步会给出提示。
    }
    await ref.read(iamLoginProvider.notifier).signIn(modelsOnly: current.relaySignedIn);
    if (!context.mounted) return;
    final state = ref.read(iamLoginProvider);
    if (state.signedIn) {
      showBriefNotice(context, context.l10n.iamDone(state.accountName ?? '', state.modelCount));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final state = ref.watch(iamLoginProvider);
    if (state.signedIn) return const SizedBox.shrink();
    final status = state.statusText;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.42),
          borderRadius: AppShape.radiusLg,
          border: Border.all(color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5)),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
          child: Row(
            children: [
              Icon(AppIcons.account, size: 22, color: theme.colorScheme.onSurfaceVariant),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l10n.iamSignInTitle, style: theme.textTheme.titleSmall),
                    const SizedBox(height: 2),
                    Text(
                      status ?? l10n.iamHomeHint,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: state.error != null ? colors.danger : colors.textTertiary,
                      ),
                    ),
                    if (state.error != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        state.error!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(color: colors.danger),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              state.busy
                  ? const SizedBox.square(
                      dimension: 24,
                      child: Padding(
                        padding: EdgeInsets.all(3),
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : TextButton(
                      onPressed: () => _signIn(context, ref),
                      child: Text(state.relaySignedIn ? l10n.iamHomeRetry : l10n.iamHomeSignIn),
                    ),
            ],
          ),
        ),
      ),
    );
  }
}
