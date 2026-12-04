// 直连模式首页：不依赖任何 DSH 引擎。展示当前模型供应商与会话列表，进入聊天或模型配置。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../direct/direct_chat.dart';
import '../../direct/direct_models.dart';
import '../../direct/direct_ruyi_account.dart';
import '../../direct/direct_voice_settings.dart';
import '../../l10n/l10n.dart';
import '../common/empty_view.dart';
import '../theme/app_icons.dart';
import 'direct_call_page.dart';
import 'direct_chat_page.dart';
import 'direct_drawer.dart';
import 'direct_model_settings_page.dart';
import 'direct_voice_settings_page.dart';

class DirectHomePage extends ConsumerWidget {
  const DirectHomePage({super.key});

  Future<void> _startNewChat(BuildContext context, WidgetRef ref) async {
    final conv = await ref.read(directConversationsProvider.notifier).create();
    ref.read(directActiveConversationIdProvider.notifier).set(conv.id);
    ref.read(directChatProvider.notifier).clear();
    if (!context.mounted) return;
    Navigator.push(context, MaterialPageRoute(builder: (_) => const DirectChatPage()));
  }

  void _openConversation(BuildContext context, WidgetRef ref, String convId) {
    ref.read(directActiveConversationIdProvider.notifier).set(convId);
    Navigator.push(context, MaterialPageRoute(builder: (_) => const DirectChatPage()));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    // 老安装：语音目录补齐进语音配置（只补空项）。
    ref.watch(ruyiVoiceBootstrapProvider);
    final state = ref.watch(directProvidersProvider);
    final active = ref.watch(directActiveProviderProvider);
    final voiceSettings = ref.watch(directRealtimeSettingsProvider);

    void openCall() {
      if (voiceSettings.configured) {
        Navigator.push(context, MaterialPageRoute(builder: (_) => const DirectCallPage()));
      } else {
        Navigator.push(context, MaterialPageRoute(builder: (_) => const DirectVoiceSettingsPage()));
      }
    }

    void openVoice() => Navigator.push(context, MaterialPageRoute(builder: (_) => const DirectVoiceSettingsPage()));

    return Scaffold(
      drawer: DirectDrawer(
        onNewChat: () => _startNewChat(context, ref),
        onOpenConversation: (id) => _openConversation(context, ref, id),
        onOpenCall: openCall,
        onOpenVoice: openVoice,
      ),
      appBar: AppBar(
        // 有抽屉时 AppBar 会自己加一个抽屉按钮；这里只要一个：左边返回、
        // 右边菜单，别让两个汉堡并排。
        automaticallyImplyLeading: false,
        leading: Navigator.of(context).canPop() ? const BackButton() : null,
        title: Text(l10n.modeDirect),
        actions: [
          Builder(
            builder: (context) => IconButton(
              icon: const Icon(Icons.menu),
              tooltip: l10n.directConversations,
              onPressed: () => Scaffold.of(context).openDrawer(),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            tooltip: l10n.directModelSettings,
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const DirectModelSettingsPage())),
          ),
        ],
      ),
      floatingActionButton: active == null
          ? null
          : FloatingActionButton.extended(
              onPressed: () => _startNewChat(context, ref),
              icon: const Icon(Icons.add),
              label: Text(l10n.directNewChat),
            ),
      body: active == null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  EmptyView(icon: AppIcons.cloud, title: l10n.directNoProvider, message: l10n.directNoProviderHint),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const DirectModelSettingsPage())),
                    icon: const Icon(Icons.add),
                    label: Text(l10n.directConfigureModel),
                  ),
                ],
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Card(
                  child: ListTile(
                    leading: Icon(Icons.check_circle_outline),
                    title: Text(active.displayName.isEmpty ? active.baseUrl : active.displayName, style: Theme.of(context).textTheme.titleSmall),
                    subtitle: Text('${l10n.directModel}: ${ref.watch(directSelectedModelProvider) ?? active.models.first}'),
                    trailing: TextButton(
                      onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const DirectModelSettingsPage())),
                      child: Text(l10n.directModelSettings),
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                Center(
                  child: FilledButton.icon(
                    onPressed: () => _startNewChat(context, ref),
                    icon: const Icon(Icons.chat_bubble_outline),
                    label: Text(l10n.directStartChat),
                  ),
                ),
                if (state.providers.length > 1) ...[
                  const SizedBox(height: 16),
                  for (final p in state.providers.where((p) => p.id != active.id))
                    ListTile(
                      leading: Icon(AppIcons.cloud),
                      title: Text(p.displayName.isEmpty ? p.baseUrl : p.displayName),
                      trailing: TextButton(onPressed: () => ref.read(directProvidersProvider.notifier).setActive(p.id), child: Text(l10n.directActivate)),
                    ),
                ],
              ],
            ),
    );
  }
}
