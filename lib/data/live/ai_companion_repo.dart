import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

/// One AI Companion (created on the phone; read-only on web).
class AiCompanion {
  AiCompanion({
    required this.id,
    required this.userId,
    required this.name,
    required this.kind,
    required this.ageRange,
    required this.region,
    required this.traits,
  });

  final String id;
  final String userId;
  final String name;
  final String kind; // boyfriend | girlfriend | male_friend | female_friend
  final String ageRange;
  final String region;
  final List<String> traits;

  bool get isPartner => kind == 'boyfriend' || kind == 'girlfriend';

  String get typeLabel => switch (kind) {
    'boyfriend' => 'AI Boyfriend',
    'girlfriend' => 'AI Girlfriend',
    'male_friend' => 'AI Male Best Friend',
    'female_friend' => 'AI Female Best Friend',
    _ => 'AI Companion',
  };

  static AiCompanion fromRow(Map<String, dynamic> r) => AiCompanion(
    id: '${r['id']}',
    userId: '${r['user_id']}',
    name: (r['name'] as String?)?.trim().isNotEmpty == true
        ? r['name'] as String
        : 'Companion',
    kind: '${r['kind'] ?? 'girlfriend'}',
    ageRange: '${r['age_range'] ?? ''}',
    region: '${r['region'] ?? ''}',
    traits: [for (final t in (r['traits'] as List? ?? const [])) '$t'],
  );
}

/// One AI Companion message.
class AiMessage {
  AiMessage({
    required this.id,
    required this.role,
    required this.content,
    required this.imagePath,
    required this.createdAt,
    this.pending = false,
    this.failed = false,
  });

  final String id;
  final String role; // user | assistant
  final String content;
  final String? imagePath;
  final DateTime createdAt;
  bool pending;
  bool failed;

  bool get mine => role == 'user';

  static AiMessage fromRow(Map<String, dynamic> r) => AiMessage(
    id: '${r['id']}',
    role: '${r['role'] ?? 'assistant'}',
    content: '${r['content'] ?? ''}',
    imagePath: r['image_path'] as String?,
    createdAt:
        DateTime.tryParse('${r['created_at']}')?.toLocal() ?? DateTime.now(),
  );
}

/// Data layer for the AI Companion chat on web. The companion, plan and all
/// setup live on the phone; the web only reads and continues the chat. The
/// database (tables, bucket, edge function) is already live and unchanged.
class AiCompanionRepo {
  AiCompanionRepo._();
  static final instance = AiCompanionRepo._();

  SupabaseClient get _sb => Supabase.instance.client;
  String? get uid => _sb.auth.currentUser?.id;

  final Map<String, String> _signed = {};

  Future<AiCompanion?> companion() async {
    final me = uid;
    if (me == null) return null;
    try {
      final row = await _sb
          .from('ai_companions')
          .select()
          .eq('user_id', me)
          .maybeSingle();
      return row == null ? null : AiCompanion.fromRow(row);
    } catch (_) {
      return null;
    }
  }

  /// Plan is active when the ai_companion subscription has not expired.
  Future<bool> planActive() async {
    final me = uid;
    if (me == null) return false;
    try {
      final row = await _sb
          .from('user_subscriptions')
          .select('expires_at')
          .eq('user_id', me)
          .eq('plan_id', 'ai_companion')
          .maybeSingle();
      final exp = DateTime.tryParse('${row?['expires_at']}');
      return exp != null && exp.isAfter(DateTime.now());
    } catch (_) {
      return false;
    }
  }

  Future<List<AiMessage>> messages(String companionId, {int limit = 200}) async {
    try {
      final rows = await _sb
          .from('ai_companion_messages')
          .select()
          .eq('companion_id', companionId)
          .order('created_at', ascending: false)
          .limit(limit);
      final list = [for (final r in rows as List) AiMessage.fromRow(r)];
      return list.reversed.toList();
    } catch (_) {
      return const [];
    }
  }

  /// Inserts my user message. The server fills role/plan checks; never set
  /// reply_to from the web.
  Future<AiMessage> sendUserMessage(
    String companionId, {
    required String content,
    String? imagePath,
  }) async {
    final payload = <String, dynamic>{
      'companion_id': companionId,
      'user_id': uid,
      'role': 'user',
      'content': content,
    };
    if (imagePath != null) payload['image_path'] = imagePath;
    final row = await _sb
        .from('ai_companion_messages')
        .insert(payload)
        .select()
        .single();
    return AiMessage.fromRow(row);
  }

  /// Asks the edge function for the AI reply. Safe to retry with the same id.
  Future<({bool ok, AiMessage? reply, String? error})> requestReply(
    String messageId,
  ) async {
    try {
      final res = await _sb.functions.invoke(
        'ai-companion',
        body: {'action': 'chat', 'message_id': messageId},
      );
      final data = res.data as Map?;
      if (data != null && data['success'] == true && data['reply'] != null) {
        return (
          ok: true,
          reply: AiMessage.fromRow(
            Map<String, dynamic>.from(data['reply'] as Map),
          ),
          error: null,
        );
      }
      return (
        ok: false,
        reply: null,
        error: '${data?['message'] ?? 'Could not get a reply. Try again.'}',
      );
    } catch (_) {
      return (ok: false, reply: null, error: 'Could not get a reply. Try again.');
    }
  }

  /// Uploads an image to the private ai-companion bucket, returns its path.
  Future<String> uploadImage(Uint8List bytes, String ext, String mime) async {
    final path = '$uid/${DateTime.now().millisecondsSinceEpoch}.$ext';
    await _sb.storage
        .from('ai-companion')
        .uploadBinary(
          path,
          bytes,
          fileOptions: FileOptions(upsert: true, contentType: mime),
        );
    return path;
  }

  /// A signed URL for a private image, cached per path (6 hours).
  Future<String?> signedUrl(String path) async {
    final cached = _signed[path];
    if (cached != null) return cached;
    try {
      final url = await _sb.storage
          .from('ai-companion')
          .createSignedUrl(path, 60 * 60 * 6);
      _signed[path] = url;
      return url;
    } catch (_) {
      return null;
    }
  }

  /// Deletes all messages for this companion and their images.
  Future<void> clearChat(String companionId) async {
    try {
      final rows = await _sb
          .from('ai_companion_messages')
          .select('image_path')
          .eq('companion_id', companionId);
      final paths = <String>[];
      for (final r in rows as List) {
        final p = r['image_path'] as String?;
        if (p != null) paths.add(p);
      }
      if (paths.isNotEmpty) {
        try {
          await _sb.storage.from('ai-companion').remove(paths);
        } catch (_) {}
      }
      await _sb
          .from('ai_companion_messages')
          .delete()
          .eq('companion_id', companionId);
    } catch (_) {}
  }

  RealtimeChannel messagesChannel(
    String companionId, {
    required void Function(AiMessage) onInsert,
    required void Function(String id) onDelete,
  }) {
    return _sb
        .channel('ai-companion-msgs-$companionId')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'ai_companion_messages',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'companion_id',
            value: companionId,
          ),
          callback: (p) => onInsert(AiMessage.fromRow(p.newRecord)),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.delete,
          schema: 'public',
          table: 'ai_companion_messages',
          callback: (p) {
            final id = p.oldRecord['id'];
            if (id != null) onDelete('$id');
          },
        )
        .subscribe();
  }

  RealtimeChannel companionChannel(
    String userId, {
    required void Function() onChange,
  }) {
    return _sb
        .channel('ai-companion-row-$userId')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'ai_companions',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'user_id',
            value: userId,
          ),
          callback: (_) => onChange(),
        )
        .subscribe();
  }
}
