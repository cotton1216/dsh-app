// Chat 首页的左侧抽屉：上半是新对话 / 语音通话，中间是聊天历史，
// 底部固定「远程主机」和「设置」两个入口（不随历史滚动）。
// 和旧 DirectDrawer 的区别：历史是主体，单独占满剩余高度。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../direct/direct_chat.dart';
import '../../direct/direct_models.dart';
import '../../direct/direct_voice_settings.dart';
import '../../l10n/l10n.dart';
import '../remote/remote_screen.dart';
import '../shell/brand_mark.dart';
import '../theme/app_icons.dart';
import 'direct_settings_page.dart';

/// 列表里的时间：当天写到分钟，跨天写月/日。
String _when(DateTime t) {
  final now = DateTime.now();
  final sameDay = t.year == now.year && t.month == now.month && t.day == now.day;
  if (sameDay) return '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  return '${t.month}/${t.day}';
}

class ChatHistoryDrawer extends ConsumerWidget {
  const ChatHistoryDrawer({
    super.key,
    required this.onNewChat,
    required this.onOpenConversation,
    required this.onOpenCall,
  });

  final VoidCallback onNewChat;
  final ValueChanged<String> onOpenConversation;
  final VoidCallback onOpenCall;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final provider = ref.watch(directActiveProviderProvider);
    // 空会话（未发过消息）不列在历史里。
    final conversations = [
      for (final c in ref.watch(directConversationsProvider))
        if (c.title.trim().isNotEmpty) c,
    ];
    final voice = ref.watch(directRealtimeSettingsProvider);

    void close() => Navigator.of(context).pop();

    return Drawer(
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: Row(
                children: [
                  const BrandMark(size: 24),
                  const SizedBox(width: 10),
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
              leading: Icon(voice.configured ? Icons.phone_in_talk : Icons.phone_disabled_outlined),
              title: Text(l10n.directVoiceStartCall),
              onTap: () {
                close();
                onOpenCall();
              },
            ),
            const Divider(height: 16),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 6),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text(l10n.directConversations, style: theme.textTheme.titleSmall),
              ),
            ),
            // 历史列表吃掉剩余高度，底部按钮才不会被挤走。
            Expanded(
              child: conversations.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                      child: Text(l10n.directConversationsEmpty, style: theme.textTheme.bodySmall),
                    )
                  : ListView.builder(
                      padding: EdgeInsets.zero,
                      itemCount: conversations.length,
                      itemBuilder: (context, i) {
                        final c = conversations[i];
                        return ListTile(
                          dense: true,
                          leading: const Icon(Icons.chat_bubble_outline, size: 20),
                          title: Text(
                            c.title.isEmpty ? l10n.directUntitled : c.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(_when(c.updatedAt), style: theme.textTheme.labelSmall),
                              IconButton(
                                icon: const Icon(Icons.delete_outline, size: 18),
                                onPressed: () => ref.read(directConversationsProvider.notifier).remove(c.id),
                              ),
                            ],
                          ),
                          onTap: () {
                            close();
                            onOpenConversation(c.id);
                          },
                        );
                      },
                    ),
            ),
            const Divider(height: 1),
            // 和 dsh 抽屉的底部一致：主机入口靠左一条，设置是行尾的圆钮。
            ListTile(
              leading: CircleAvatar(
                radius: 16,
                backgroundColor: theme.colorScheme.primaryContainer,
                child: Icon(AppIcons.computer, size: 18, color: theme.colorScheme.onPrimaryContainer),
              ),
              title: Text(l10n.commonRemoteHost),
              subtitle: Text(l10n.localEnvRemoteDetail, maxLines: 1, overflow: TextOverflow.ellipsis),
              onTap: () {
                close();
                Navigator.push(context, MaterialPageRoute(builder: (_) => const RemoteScreen()));
              },
              trailing: IconButton(
                tooltip: l10n.directSettingsTitle,
                icon: const Icon(Icons.settings_outlined),
                onPressed: () {
                  close();
                  Navigator.push(context, MaterialPageRoute(builder: (_) => const DirectSettingsPage()));
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
