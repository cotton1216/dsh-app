// Chat（直连）的左侧抽屉：新对话、语音入口、历史对话都在这里，
// 直连页本身只留账号与「开始聊天」。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../direct/direct_chat.dart';
import '../../direct/direct_models.dart';
import '../../direct/direct_voice_settings.dart';
import '../../l10n/l10n.dart';
import '../remote/remote_screen.dart';
import '../theme/app_icons.dart';

class DirectDrawer extends ConsumerWidget {
  const DirectDrawer({
    super.key,
    required this.onNewChat,
    required this.onOpenConversation,
    required this.onOpenCall,
    required this.onOpenVoice,
  });

  final VoidCallback onNewChat;
  final ValueChanged<String> onOpenConversation;

  /// 发起语音通话（没配置时由调用方改成去配置）。
  final VoidCallback onOpenCall;

  /// 语音设置。
  final VoidCallback onOpenVoice;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final provider = ref.watch(directActiveProviderProvider);
    final conversations = ref.watch(directConversationsProvider);
    final voiceSettings = ref.watch(directRealtimeSettingsProvider);
    final callReady = voiceSettings.configured;

    void close() => Navigator.of(context).pop();

    return Drawer(
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.symmetric(vertical: 8),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 16, 10),
              child: Row(
                children: [
                  Text(l10n.modeDirect, style: theme.textTheme.titleLarge),
                  const Spacer(),
                  if (provider != null)
                    Flexible(
                      child: Text(
                        provider.displayName.isEmpty ? provider.baseUrl : provider.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelMedium,
                      ),
                    ),
                ],
              ),
            ),
            ListTile(
              leading: const Icon(AppIcons.chat),
              title: Text(l10n.directNewChat),
              onTap: () {
                close();
                onNewChat();
              },
            ),
            ListTile(
              leading: Icon(callReady ? Icons.phone_in_talk : Icons.phone_disabled_outlined),
              title: Text(l10n.directVoiceStartCall),
              subtitle: Text(
                callReady
                    ? l10n.directVoiceConfigured
                    : voiceSettings.ttsConfigured
                    ? l10n.directVoiceModelReady
                    : l10n.directVoiceNotConfigured,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () {
                close();
                onOpenCall();
              },
            ),
            ListTile(
              leading: const Icon(AppIcons.computer),
              title: Text(l10n.commonRemoteHost),
              subtitle: Text(l10n.localEnvRemoteDetail, maxLines: 1, overflow: TextOverflow.ellipsis),
              onTap: () {
                close();
                Navigator.push(context, MaterialPageRoute(builder: (_) => const RemoteScreen()));
              },
            ),
            ListTile(
              leading: const Icon(AppIcons.readAloud),
              title: Text(l10n.directVoiceSettingsEntry),
              subtitle: Text(l10n.directRealtimeEntryHint, maxLines: 1, overflow: TextOverflow.ellipsis),
              onTap: () {
                close();
                onOpenVoice();
              },
            ),
            const Divider(height: 24),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
              child: Text(l10n.directConversations, style: theme.textTheme.titleSmall),
            ),
            if (conversations.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                child: Text(l10n.directConversationsEmpty, style: theme.textTheme.bodySmall),
              )
            else
              for (final c in conversations)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.chat_bubble_outline, size: 20),
                  title: Text(
                    c.title.isEmpty ? l10n.directUntitled : c.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () {
                    close();
                    onOpenConversation(c.id);
                  },
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline, size: 18),
                    onPressed: () => ref.read(directConversationsProvider.notifier).remove(c.id),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}
