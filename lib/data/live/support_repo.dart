import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

class Merchant {
  Merchant({
    required this.id,
    required this.name,
    required this.username,
    required this.logoUrl,
    required this.verified,
    required this.category,
    this.description,
    this.lastAt,
  });
  final String id;
  final String name;
  final String username;
  final String? logoUrl;
  final bool verified;
  final String category;
  final String? description;
  final DateTime? lastAt;

  static Merchant fromRow(Map<String, dynamic> r) => Merchant(
    id: '${r['id']}',
    name: '${r['name'] ?? ''}',
    username: '${r['username'] ?? ''}',
    logoUrl: r['logo_url'] as String?,
    verified: r['verified'] == true,
    category: '${r['category'] ?? ''}',
    description: r['description'] as String?,
    lastAt: DateTime.tryParse('${r['last_at'] ?? ''}')?.toLocal(),
  );
}

/// One business support conversation as it appears in the chat list.
class SupportThread {
  SupportThread({
    required this.merchantId,
    required this.name,
    required this.username,
    required this.logoUrl,
    required this.verified,
    required this.lastBody,
    required this.lastSender,
    required this.lastAt,
    required this.openStatus,
  });
  final String merchantId;
  final String name;
  final String username;
  final String? logoUrl;
  final bool verified;
  final String? lastBody;
  final String? lastSender;
  final DateTime? lastAt;
  final String? openStatus;

  static SupportThread fromRow(Map<String, dynamic> r) => SupportThread(
    merchantId: '${r['merchant_id']}',
    name: '${r['name'] ?? ''}',
    username: '${r['username'] ?? ''}',
    logoUrl: r['logo_url'] as String?,
    verified: r['verified'] == true,
    lastBody: r['last_body'] as String?,
    lastSender: r['last_sender'] as String?,
    lastAt: DateTime.tryParse('${r['last_at'] ?? ''}')?.toLocal(),
    openStatus: r['open_status'] as String?,
  );
}

class SupportMessage {
  SupportMessage({
    required this.id,
    required this.caseId,
    required this.sender,
    required this.agentName,
    required this.body,
    required this.createdAt,
    this.filePath,
    this.fileName,
    this.fileMime,
    this.fileBlocked,
  });
  final String id;
  final String caseId;
  final String sender; // customer | ai | agent | system
  final String? agentName;
  final String body;
  final DateTime createdAt;
  final String? filePath;
  final String? fileName;
  final String? fileMime;
  final String? fileBlocked; // reason text when a file was blocked

  bool get isBlocked => (fileBlocked ?? '').isNotEmpty;
  bool get hasFile => !isBlocked && (filePath ?? '').isNotEmpty;
  bool get isImage => (fileMime ?? '').startsWith('image/');

  static SupportMessage fromRow(Map<String, dynamic> r) => SupportMessage(
    id: '${r['id']}',
    caseId: '${r['case_id'] ?? ''}',
    sender: '${r['sender'] ?? 'ai'}',
    agentName: r['agent_name'] as String?,
    body: '${r['body'] ?? ''}',
    createdAt:
        DateTime.tryParse('${r['created_at']}')?.toLocal() ?? DateTime.now(),
    filePath: r['file_path'] as String?,
    fileName: r['file_name'] as String?,
    fileMime: r['file_mime'] as String?,
    fileBlocked: r['file_blocked'] as String?,
  );
}

class SupportCase {
  SupportCase({required this.id, required this.caseNo, required this.status});
  final String id;
  final String caseNo;
  final String status; // waiting | answering | pending | ai | resolved ...

  static SupportCase fromRow(Map<String, dynamic> r) => SupportCase(
    id: '${r['id']}',
    caseNo: '${r['case_no'] ?? ''}',
    status: '${r['status'] ?? ''}',
  );
}

/// Business (SchatzPay) support: customers chat with any business's support.
/// All tables, RPCs and the edge function already exist.
class SupportRepo {
  SupportRepo._();
  static final instance = SupportRepo._();
  SupabaseClient get _sb => Supabase.instance.client;
  String? get uid => _sb.auth.currentUser?.id;

  static const _filesBucket = 'support-files';

  Future<List<Merchant>> search(String q) async {
    try {
      final res = await _sb.rpc('sp_support_search', params: {'p_q': q});
      return [for (final r in (res as List)) Merchant.fromRow(r)];
    } catch (_) {
      return const [];
    }
  }

  Future<List<Merchant>> myMerchants() async {
    try {
      final res = await _sb.rpc('sp_support_my_merchants');
      return [for (final r in (res as List)) Merchant.fromRow(r)];
    } catch (_) {
      return const [];
    }
  }

  /// Support conversations for the chat list.
  Future<List<SupportThread>> myThreads() async {
    try {
      final res = await _sb.rpc('sp_support_my_threads');
      return [for (final r in (res as List)) SupportThread.fromRow(r)];
    } catch (_) {
      return const [];
    }
  }

  Future<Merchant?> merchant(String username) async {
    try {
      final res = await _sb.rpc('sp_support_merchant', params: {
        'p_username': username,
      });
      final row = res is List ? (res.isEmpty ? null : res.first) : res;
      if (row == null) return null;
      return Merchant.fromRow(Map<String, dynamic>.from(row as Map));
    } catch (_) {
      return null;
    }
  }

  /// When this thread was last hidden by the user, or null.
  Future<DateTime?> hiddenAt(String merchantId) async {
    try {
      final res =
          await _sb.rpc('sp_support_hidden_at', params: {'p_merchant': merchantId});
      final v = res is List ? (res.isEmpty ? null : res.first) : res;
      if (v == null) return null;
      return DateTime.tryParse('$v')?.toLocal();
    } catch (_) {
      return null;
    }
  }

  Future<void> hideThread(String merchantId) async {
    try {
      await _sb.rpc('sp_support_hide_thread', params: {'p_merchant': merchantId});
    } catch (_) {}
  }

  Future<List<SupportMessage>> messages(String merchantId,
      {DateTime? since}) async {
    final me = uid;
    if (me == null) return const [];
    try {
      var q = _sb
          .from('support_messages')
          .select(
            'id, case_id, sender, agent_name, body, created_at, '
            'file_path, file_name, file_mime, file_blocked',
          )
          .eq('merchant_id', merchantId)
          .eq('customer_id', me);
      if (since != null) {
        q = q.gt('created_at', since.toUtc().toIso8601String());
      }
      final rows = await q.order('created_at', ascending: true);
      return [for (final r in rows as List) SupportMessage.fromRow(r)];
    } catch (_) {
      return const [];
    }
  }

  Future<List<SupportCase>> cases(String merchantId) async {
    final me = uid;
    if (me == null) return const [];
    try {
      final rows = await _sb
          .from('support_cases')
          .select('id, case_no, status, created_at')
          .eq('merchant_id', merchantId)
          .eq('customer_id', me)
          .order('created_at', ascending: true);
      return [for (final r in rows as List) SupportCase.fromRow(r)];
    } catch (_) {
      return const [];
    }
  }

  /// Sends a message. Returns {case_id, status, ai_should_reply} or an error.
  Future<({String? caseId, String? status, bool aiReply, String? error})> send(
    String merchantId,
    String body,
  ) async {
    try {
      final res = await _sb.rpc('sp_support_send', params: {
        'p_merchant': merchantId,
        'p_body': body,
      });
      final row = res is List ? (res.isEmpty ? null : res.first) : res;
      final m = row is Map ? row : const {};
      return (
        caseId: m['case_id']?.toString(),
        status: m['status']?.toString(),
        aiReply: m['ai_should_reply'] == true,
        error: null,
      );
    } on PostgrestException catch (e) {
      return (caseId: null, status: null, aiReply: false, error: e.message);
    } catch (_) {
      return (
        caseId: null,
        status: null,
        aiReply: false,
        error: 'Could not send. Try again.',
      );
    }
  }

  /// Uploads a file to the private support bucket, then records the message.
  Future<String?> sendFile({
    required String caseId,
    required Uint8List bytes,
    required String fileName,
    required String mime,
  }) async {
    try {
      final safe = fileName.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
      final path = '$caseId/${DateTime.now().millisecondsSinceEpoch}_$safe';
      await _sb.storage.from(_filesBucket).uploadBinary(
            path,
            bytes,
            fileOptions: FileOptions(contentType: mime, upsert: false),
          );
      // The file goes through a safety check in the edge function, which
      // records the message (and may block photos). Uses the user's session.
      final res = await _sb.functions.invoke(
        'schatzpay/support/send-file',
        body: {
          'case_id': caseId,
          'path': path,
          'name': fileName,
          'mime': mime,
          'size': bytes.length,
        },
      );
      final data = res.data;
      final map = data is Map ? data : const {};
      if (map['success'] == true) return null;
      return (map['message'] as String?) ?? 'Could not send the file. Try again.';
    } on FunctionException catch (e) {
      final d = e.details;
      final msg = d is Map ? d['message'] as String? : null;
      return msg ?? 'Could not send the file. Try again.';
    } catch (_) {
      return 'Could not send the file. Try again.';
    }
  }

  Future<String?> signedFileUrl(String path) async {
    try {
      return await _sb.storage.from(_filesBucket).createSignedUrl(path, 600);
    } catch (_) {
      return null;
    }
  }

  Future<void> aiReply(String caseId) async {
    try {
      await _sb.functions.invoke(
        'schatzpay/support/ai-reply',
        body: {'case_id': caseId},
      );
    } catch (_) {}
  }

  Future<void> requestHuman(String caseId) async {
    try {
      await _sb.rpc('sp_support_request_human', params: {'p_case': caseId});
    } catch (_) {}
  }

  RealtimeChannel channel(String merchantId, {required void Function() onChange}) {
    final me = uid;
    return _sb
        .channel('web-support-$merchantId')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'support_messages',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'customer_id',
            value: me ?? '',
          ),
          callback: (_) => onChange(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'support_cases',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'customer_id',
            value: me ?? '',
          ),
          callback: (_) => onChange(),
        )
        .subscribe();
  }

  /// A lightweight channel for the chat list (support threads only).
  RealtimeChannel threadsChannel({required void Function() onChange}) {
    final me = uid;
    return _sb
        .channel('web-support-threads')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'support_messages',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'customer_id',
            value: me ?? '',
          ),
          callback: (_) => onChange(),
        )
        .subscribe();
  }
}
