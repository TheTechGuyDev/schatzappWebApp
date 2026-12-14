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
    required this.chatTheme,
    required this.avatarPath,
    this.nameChanges = 0,
  });

  final String id;
  final String userId;
  final String name;
  final String kind; // boyfriend | girlfriend | male_friend | female_friend
  final String ageRange;
  final String region;
  final List<String> traits;
  final String chatTheme; // theme1..theme5 (default theme5)
  final String? avatarPath;

  /// How many times the name has been changed (the name can change once).
  final int nameChanges;
  bool get canRename => nameChanges == 0;

  bool get isPartner => kind == 'boyfriend' || kind == 'girlfriend';
  bool get isBestFriend => kind == 'male_friend' || kind == 'female_friend';
  String get gender =>
      (kind == 'boyfriend' || kind == 'male_friend') ? 'male' : 'female';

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
    chatTheme: (r['chat_theme'] as String?)?.isNotEmpty == true
        ? r['chat_theme'] as String
        : 'theme5',
    avatarPath: r['avatar_path'] as String?,
    nameChanges: (r['name_changes'] as num?)?.toInt() ?? 0,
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
  String? _myRegion;

  /// The user's own region (for best-friend pair pictures), cached.
  Future<String?> myRegion() async {
    if (_myRegion != null) return _myRegion;
    try {
      final res = await _sb.rpc('my_plan_eligibility');
      final data = res is Map ? res : (res is List && res.isNotEmpty ? res.first : null);
      final r = data is Map ? data['region'] as String? : null;
      if (r != null && r.isNotEmpty) _myRegion = r.toLowerCase();
    } catch (_) {}
    return _myRegion;
  }

  String _ageKey(String age) => age == '46+' ? '46plus' : age;

  /// Ordered list of picture URLs to try for a companion (own picture first,
  /// then the default avatars, pair picture before single for best friends).
  Future<List<String>> avatarCandidates(AiCompanion c) async {
    final out = <String>[];
    if (c.avatarPath != null) {
      final s = await signedUrl(c.avatarPath!);
      if (s != null) out.add(s);
    }
    final bucket = _sb.storage.from('ai-companion-avatars');
    final gender = c.gender;
    final age = _ageKey(c.ageRange);
    final region = c.region.toLowerCase();
    if (c.isBestFriend) {
      final mine = (await myRegion()) ?? region;
      final pair = [mine, region]..sort();
      out.add(bucket.getPublicUrl('pair/${gender}_${pair[0]}_${pair[1]}_$age.jpg'));
    }
    out.add(bucket.getPublicUrl('single/${gender}_${region}_$age.jpg'));
    return out;
  }

  Future<String> uploadAvatar(Uint8List jpeg) async {
    final path = '$uid/avatar_${DateTime.now().millisecondsSinceEpoch}.jpg';
    await _sb.storage
        .from('ai-companion')
        .uploadBinary(
          path,
          jpeg,
          fileOptions: const FileOptions(upsert: true, contentType: 'image/jpeg'),
        );
    return path;
  }

  /// Updates the companion row (needs an active plan). Returns an error
  /// message, or null on success.
  Future<String?> updateCompanion(String id, Map<String, dynamic> patch) async {
    try {
      await _sb.from('ai_companions').update(patch).eq('id', id);
      return null;
    } on PostgrestException catch (e) {
      final code = e.code ?? '';
      if (code.startsWith('42') || e.message.toLowerCase().contains('policy')) {
        return 'Renew your AI Companion plan to make changes.';
      }
      return e.message;
    } catch (_) {
      return 'Could not save. Try again.';
    }
  }

  /// Renames the companion. The name can be changed only once, so this also
  /// marks name_changes as used.
  Future<String?> renameCompanion(String id, String name) async {
    final me = uid;
    if (me == null) return 'Please sign in again.';
    try {
      await _sb
          .from('ai_companions')
          .update({'name': name, 'name_changes': 1})
          .eq('id', id)
          .eq('user_id', me);
      return null;
    } on PostgrestException catch (e) {
      final code = e.code ?? '';
      if (code.startsWith('42') || e.message.toLowerCase().contains('policy')) {
        return 'Renew your AI Companion plan to make changes.';
      }
      return e.message;
    } catch (_) {
      return 'Could not rename. Try again.';
    }
  }

  Future<void> removeStoragePaths(List<String> paths) async {
    if (paths.isEmpty) return;
    try {
      await _sb.storage.from('ai-companion').remove(paths);
    } catch (_) {}
  }

  /// Deletes the companion (messages, images, own picture, then the row).
  Future<void> deleteCompanion(AiCompanion c) async {
    await clearChat(c.id);
    if (c.avatarPath != null) await removeStoragePaths([c.avatarPath!]);
    try {
      await _sb.from('ai_companions').delete().eq('id', c.id);
    } catch (_) {}
  }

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

  /// When the AI Companion plan expires (for the "Active until …" line).
  Future<DateTime?> planExpiry() async {
    final me = uid;
    if (me == null) return null;
    try {
      final row = await _sb
          .from('user_subscriptions')
          .select('expires_at')
          .eq('user_id', me)
          .eq('plan_id', 'ai_companion')
          .maybeSingle();
      return DateTime.tryParse('${row?['expires_at']}');
    } catch (_) {
      return null;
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
