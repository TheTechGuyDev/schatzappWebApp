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

class SupportMessage {
  SupportMessage({
    required this.id,
    required this.caseId,
    required this.sender,
    required this.agentName,
    required this.body,
    required this.createdAt,
  });
  final String id;
  final String caseId;
  final String sender; // customer | ai | agent | system
  final String? agentName;
  final String body;
  final DateTime createdAt;

  static SupportMessage fromRow(Map<String, dynamic> r) => SupportMessage(
    id: '${r['id']}',
    caseId: '${r['case_id'] ?? ''}',
    sender: '${r['sender'] ?? 'ai'}',
    agentName: r['agent_name'] as String?,
    body: '${r['body'] ?? ''}',
    createdAt:
        DateTime.tryParse('${r['created_at']}')?.toLocal() ?? DateTime.now(),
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

  Future<List<SupportMessage>> messages(String merchantId) async {
    final me = uid;
    if (me == null) return const [];
    try {
      final rows = await _sb
          .from('support_messages')
          .select('id, case_id, sender, agent_name, body, created_at')
          .eq('merchant_id', merchantId)
          .eq('customer_id', me)
          .order('created_at');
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
          .order('created_at');
      return [for (final r in rows as List) SupportCase.fromRow(r)];
    } catch (_) {
      return const [];
    }
  }

  /// Sends a message. Returns {case_id, status, ai_should_reply} or an error.
  Future<({String? caseId, String? status, bool aiReply, String? error})> send(
    String merchantUsername,
    String body,
  ) async {
    try {
      final res = await _sb.rpc('sp_support_send', params: {
        'p_merchant': merchantUsername,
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
}
