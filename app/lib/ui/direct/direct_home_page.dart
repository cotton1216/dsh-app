// 直连模式首页：不依赖任何 DSH 引擎。展示当前模型供应商与会话列表，进入聊天或模型配置。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../direct/direct_chat.dart';
import '../../direct/direct_models.dart';
import '../../direct/direct_ruyi_account.dart';
import '../../direct/direct_voice_settings.dart';
import '../../l10n/l10n.dart';
import '../common/empty_view.dart';
import '../theme/app_icons.dart';
import 'direct_call_page.dart';
import 'direct_chat_page.dart';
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

  Future<void> _confirmDelete(BuildContext context, WidgetRef ref, DirectConversation conv) async {
    final l10n = context.l10n;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.directDelete),
        content: Text(conv.title.isEmpty ? l10n.directUntitled : conv.title, maxLines: 2, overflow: TextOverflow.ellipsis),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.directCancel)),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(l10n.directDelete)),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(directConversationsProvider.notifier).remove(conv.id);
    if (ref.read(directActiveConversationIdProvider) == conv.id) {
      ref.read(directActiveConversationIdProvider.notifier).set(null);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    // 老安装：语音目录补齐进语音配置（只补空项）。
    ref.watch(ruyiVoiceBootstrapProvider);
    final state = ref.watch(directProvidersProvider);
    final active = ref.watch(directActiveProviderProvider);
    final conversations = ref.watch(directConversationsProvider);
    final voiceSettings = ref.watch(directRealtimeSettingsProvider);
    // 全双工要网关地址；只有语音模型时如实说「走话轮回落」，不是没配。
    String voiceNote() => voiceSettings.configured
        ? l10n.directVoiceConfigured
        : voiceSettings.ttsConfigured
        ? l10n.directVoiceModelReady
        : l10n.directVoiceNotConfigured;
    final dateFmt = DateFormat('M/d HH:mm');

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.modeDirect),
        actions: [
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
                const SizedBox(height: 8),
                Card(
                  child: ListTile(
                    leading: Icon(voiceSettings.configured ? Icons.phone_in_talk : Icons.phone_disabled_outlined),
                    title: Text(l10n.directVoiceStartCall),
                    subtitle: Text(
                      voiceNote(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: voiceSettings.configured
                        ? () => Navigator.push(context, MaterialPageRoute(builder: (_) => const DirectCallPage()))
                        : () => Navigator.push(context, MaterialPageRoute(builder: (_) => const DirectVoiceSettingsPage())),
                  ),
                ),
                const SizedBox(height: 8),
                Card(
                  child: ListTile(
                    leading: Icon(voiceSettings.configured ? Icons.record_voice_over : Icons.record_voice_over_outlined),
                    title: Text(l10n.directVoiceRealtime),
                    subtitle: Text(voiceNote(), maxLines: 1, overflow: TextOverflow.ellipsis),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const DirectVoiceSettingsPage())),
                  ),
                ),
                if (conversations.isNotEmpty) ...[
                  const SizedBox(height: 24),
                  Text(l10n.directConversations, style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: 4),
                  for (final c in conversations)
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.chat_bubble_outline),
                        title: Text(c.title.isEmpty ? l10n.directUntitled : c.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text(dateFmt.format(c.updatedAt)),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () => _confirmDelete(context, ref, c),
                        ),
                        onTap: () => _openConversation(context, ref, c.id),
                        onLongPress: () => _confirmDelete(context, ref, c),
                      ),
                    ),
                ],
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
