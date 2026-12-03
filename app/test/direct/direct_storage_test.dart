import 'dart:io';

import 'package:dsh_app/direct/direct_message.dart';
import 'package:dsh_app/direct/direct_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late DirectChatStore store;
  setUp(() => store = DirectChatStore(sqlite3.openInMemory()));
  tearDown(() => store.dispose());

  test('创建会话后可列出，空库为空', () {
    expect(store.listConversations(), isEmpty);
    store.createConversation(title: 'first');
    final list = store.listConversations();
    expect(list, hasLength(1));
    expect(list.first.title, 'first');
  });

  test('插入消息后按时间升序列出，角色正确', () {
    final c = store.createConversation();
    store.insertMessage(c.id, DirectRole.user, 'hi');
    store.insertMessage(c.id, DirectRole.assistant, 'hello');
    final msgs = store.listMessages(c.id);
    expect(msgs, hasLength(2));
    expect(msgs[0].role, DirectRole.user);
    expect(msgs[0].text, 'hi');
    expect(msgs[1].role, DirectRole.assistant);
    expect(msgs[1].text, 'hello');
  });

  test('appendMessageText 追加流式文本', () {
    final c = store.createConversation();
    final id = store.insertMessage(c.id, DirectRole.assistant, '');
    store.appendMessageText(id, 'a');
    store.appendMessageText(id, 'b');
    expect(store.listMessages(c.id).last.text, 'ab');
  });

  test('finalizeMessage 写入 error，toMessage 带出', () {
    final c = store.createConversation();
    final id = store.insertMessage(c.id, DirectRole.assistant, 'partial');
    store.finalizeMessage(id, error: 'boom');
    final msg = store.listMessages(c.id).last;
    expect(msg.error, 'boom');
    expect(msg.toMessage().error, 'boom');
  });

  test('对话内图片可写入、追加并读出', () {
    final c = store.createConversation();
    final id = store.insertMessage(c.id, DirectRole.assistant, 'look');
    store.updateMessageImages(id, const ['data:image/png;base64,AAA']);
    expect(store.listMessages(c.id).last.images, ['data:image/png;base64,AAA']);
    store.updateMessageImages(id, const ['data:image/png;base64,AAA', 'https://img.example.com/b.png']);
    expect(store.listMessages(c.id).last.images, hasLength(2));
    store.updateMessageText(id, 'look!');
    expect(store.listMessages(c.id).last.text, 'look!');
  });

  test('删除会话级联删除消息', () {
    final c = store.createConversation();
    store.insertMessage(c.id, DirectRole.user, 'x');
    store.deleteConversation(c.id);
    expect(store.listConversations(), isEmpty);
    expect(store.listMessages(c.id), isEmpty);
  });

  test('重开同一文件保留 schema 与数据（幂等）', () async {
    final dir = await Directory.systemTemp.createTemp('direct_test');
    final path = '${dir.path}/chat.sqlite';
    final s1 = DirectChatStore(sqlite3.open(path));
    s1.createConversation(title: 'persisted');
    s1.dispose();
    final s2 = DirectChatStore(sqlite3.open(path));
    expect(s2.listConversations(), hasLength(1));
    expect(s2.listConversations().first.title, 'persisted');
    s2.dispose();
    dir.deleteSync(recursive: true);
  });
}
