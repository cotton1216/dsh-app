// 直连模式的消息与会话数据模型，UI 状态层与存储层共用，避免循环依赖。

enum DirectRole { user, assistant }

class DirectMessage {
  const DirectMessage({
    required this.role,
    required this.text,
    this.images = const [],
    this.pending = false,
    this.error,
  });

  final DirectRole role;
  final String text;

  /// 对话内生成的图片（data URL 或 http(s) URL），按生成顺序展示。
  final List<String> images;
  final bool pending;
  final String? error;

  DirectMessage copyWith({String? text, List<String>? images, bool? pending, String? error, bool clearError = false}) => DirectMessage(
        role: role,
        text: text ?? this.text,
        images: images ?? this.images,
        pending: pending ?? this.pending,
        error: clearError ? null : (error ?? this.error),
      );
}

/// 会话摘要（列表用）。
class DirectConversation {
  const DirectConversation({required this.id, required this.title, required this.updatedAt});
  final String id;
  final String title;
  final DateTime updatedAt;

  DirectConversation copyWith({String? title, DateTime? updatedAt}) => DirectConversation(
        id: id,
        title: title ?? this.title,
        updatedAt: updatedAt ?? this.updatedAt,
      );
}

/// 数据库中的消息行。
class DirectStoredMessage {
  const DirectStoredMessage({
    required this.id,
    required this.conversationId,
    required this.role,
    required this.text,
    required this.createdAt,
    this.images = const [],
    this.error,
  });
  final int id;
  final String conversationId;
  final DirectRole role;
  final String text;
  final List<String> images;
  final DateTime createdAt;
  final String? error;

  DirectMessage toMessage() => DirectMessage(role: role, text: text, images: images, error: error);
}
