import 'ai_companion_repo.dart';
import 'support_repo.dart';

/// A warmed support conversation (details + messages + cases).
class SupportSnapshot {
  SupportSnapshot({
    required this.merchant,
    required this.hiddenAt,
    required this.messages,
    required this.cases,
  });
  final Merchant merchant;
  final DateTime? hiddenAt;
  final List<SupportMessage> messages;
  final List<SupportCase> cases;
}

/// Pre-loads the AI Companion chat and each business support chat in the
/// background when the chat list opens, so tapping them shows messages at
/// once; the open screens then refresh quietly from the network.
class ChatCache {
  ChatCache._();
  static final instance = ChatCache._();

  AiCompanion? companion;
  List<AiMessage>? companionMessages;
  final Map<String, SupportSnapshot> _support = {}; // key: lowercased username

  bool _warming = false;

  SupportSnapshot? supportByUsername(String username) =>
      _support[username.toLowerCase()];

  /// Loads everything once in the background. Safe to call on every chat-list
  /// refresh: it skips if a warm is already running.
  Future<void> warm() async {
    if (_warming) return;
    _warming = true;
    try {
      await _warmCompanion();
      await _warmSupport();
    } catch (_) {
    } finally {
      _warming = false;
    }
  }

  Future<void> _warmCompanion() async {
    try {
      final c = await AiCompanionRepo.instance.companion();
      if (c == null) return;
      companion = c;
      companionMessages = await AiCompanionRepo.instance.messages(c.id);
    } catch (_) {}
  }

  Future<void> _warmSupport() async {
    try {
      final repo = SupportRepo.instance;
      final threads = await repo.myThreads();
      final seen = <String>{};
      for (final t in threads) {
        if (t.username.isEmpty) continue;
        final m = await repo.merchant(t.username);
        if (m == null) continue;
        final hidden = await repo.hiddenAt(m.id);
        final msgs = await repo.messages(m.id, since: hidden);
        final cases = await repo.cases(m.id);
        final key = m.username.toLowerCase();
        _support[key] = SupportSnapshot(
          merchant: m,
          hiddenAt: hidden,
          messages: msgs,
          cases: cases,
        );
        seen.add(key);
      }
      // Drop conversations that are no longer in the list.
      _support.removeWhere((k, _) => !seen.contains(k));
    } catch (_) {}
  }

  void clear() {
    companion = null;
    companionMessages = null;
    _support.clear();
  }
}
