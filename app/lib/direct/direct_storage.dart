// 直连模式的本地持久化：独立 sqlite 库，与引擎会话历史完全隔离。
// 路径：<application support>/direct/chat.sqlite。

import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

import 'direct_message.dart';

class DirectChatStore {
  DirectChatStore(this.db) {
    // SQLite 默认关闭外键，需每个连接显式开启，ON DELETE CASCADE 才会生效。
    db.execute('PRAGMA foreign_keys = ON;');
    _ensureSchema();
  }

  final Database db;

  void _ensureSchema() {
    db.execute('''
      CREATE TABLE IF NOT EXISTS conversations (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS messages (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        conversation_id TEXT NOT NULL,
        role TEXT NOT NULL,
        text TEXT NOT NULL,
        images TEXT,
        error TEXT,
        created_at INTEGER NOT NULL,
        FOREIGN KEY(conversation_id) REFERENCES conversations(id) ON DELETE CASCADE
      );
    ''');
    db.execute('CREATE INDEX IF NOT EXISTS idx_messages_conv ON messages(conversation_id, created_at);');
    // 旧库升级：对话内图片列后加，缺失时补上。
    final columns = db.select('PRAGMA table_info(messages)');
    if (!columns.any((c) => c['name'] == 'images')) {
      db.execute('ALTER TABLE messages ADD COLUMN images TEXT');
    }
  }

  List<DirectConversation> listConversations() {
    final rows = db.select('SELECT id, title, updated_at FROM conversations ORDER BY updated_at DESC');
    return [
      for (final r in rows)
        DirectConversation(
          id: r['id'] as String,
          title: r['title'] as String,
          updatedAt: DateTime.fromMillisecondsSinceEpoch(r['updated_at'] as int),
        ),
    ];
  }

  DirectConversation createConversation({String title = ''}) {
    final id = 'c_${DateTime.now().microsecondsSinceEpoch}';
    final now = DateTime.now().millisecondsSinceEpoch;
    db.execute('INSERT INTO conversations(id, title, created_at, updated_at) VALUES (?, ?, ?, ?)', [id, title, now, now]);
    return DirectConversation(id: id, title: title, updatedAt: DateTime.fromMillisecondsSinceEpoch(now));
  }

  void touchConversation(String id) {
    db.execute('UPDATE conversations SET updated_at = ? WHERE id = ?', [DateTime.now().millisecondsSinceEpoch, id]);
  }

  void renameConversation(String id, String title) {
    db.execute('UPDATE conversations SET title = ?, updated_at = ? WHERE id = ?', [title, DateTime.now().millisecondsSinceEpoch, id]);
  }

  void deleteConversation(String id) {
    db.execute('DELETE FROM conversations WHERE id = ?', [id]);
  }

  List<DirectStoredMessage> listMessages(String conversationId) {
    final rows = db.select(
      'SELECT id, conversation_id, role, text, images, error, created_at FROM messages WHERE conversation_id = ? ORDER BY created_at ASC, id ASC',
      [conversationId],
    );
    return [
      for (final r in rows)
        DirectStoredMessage(
          id: r['id'] as int,
          conversationId: r['conversation_id'] as String,
          role: DirectRole.values.byName(r['role'] as String),
          text: r['text'] as String,
          images: _decodeImages(r['images']),
          error: r['error'] as String?,
          createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at'] as int),
        ),
    ];
  }

  static List<String> _decodeImages(Object? raw) {
    if (raw is! String || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      return decoded is List ? decoded.whereType<String>().toList() : const [];
    } on Object {
      return const [];
    }
  }

  /// 插入一条消息，返回其 rowid。assistant 的流式占位也先走这里（text 可为空）。
  int insertMessage(String conversationId, DirectRole role, String text, {String? error, List<String> images = const []}) {
    final now = DateTime.now().millisecondsSinceEpoch;
    db.execute(
      'INSERT INTO messages(conversation_id, role, text, images, error, created_at) VALUES (?, ?, ?, ?, ?, ?)',
      [conversationId, role.name, text, images.isEmpty ? null : jsonEncode(images), error, now],
    );
    return db.lastInsertRowId;
  }

  /// 流式生成时追加文本到指定消息。
  void appendMessageText(int id, String chunk) {
    db.execute('UPDATE messages SET text = text || ? WHERE id = ?', [chunk, id]);
  }

  /// 流结束后用处理过的完整文本覆盖（例如剥掉生图指令标记）。
  void updateMessageText(int id, String text) {
    db.execute('UPDATE messages SET text = ? WHERE id = ?', [text, id]);
  }

  /// 对话内生成图片后写入该消息。
  void updateMessageImages(int id, List<String> images) {
    db.execute('UPDATE messages SET images = ? WHERE id = ?', [images.isEmpty ? null : jsonEncode(images), id]);
  }

  void finalizeMessage(int id, {String? error}) {
    db.execute('UPDATE messages SET error = ? WHERE id = ?', [error, id]);
  }

  void dispose() => db.close();
}

final directChatStoreProvider = FutureProvider<DirectChatStore>((ref) async {
  final support = await getApplicationSupportDirectory();
  final dir = Directory('${support.path}/direct');
  await dir.create(recursive: true);
  final store = DirectChatStore(sqlite3.open('${dir.path}/chat.sqlite'));
  ref.onDispose(store.dispose);
  return store;
});
