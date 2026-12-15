import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'dart:math';

import '../../data/live/ai_companion_repo.dart';
import '../../data/live/chat_cache.dart';
import '../../data/live/sync_hub.dart';
import '../../platform/web_files.dart';
import '../../theme/app_theme.dart';
import 'companion_avatar.dart';
import 'companion_profile_panel.dart';
import 'companion_theme.dart';

const _purple = AppColors.primary;

/// AI Companion chat on web: show and continue the companion chat started on
/// the phone, kept in sync. No setup, plans or payments on web.
class AiCompanionPage extends StatefulWidget {
  const AiCompanionPage({super.key});
  static const routePath = '/ai-companion';

  @override
  State<AiCompanionPage> createState() => _AiCompanionPageState();
}

class _AiCompanionPageState extends State<AiCompanionPage> {
  final _repo = AiCompanionRepo.instance;
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _inputFocus = FocusNode();

  bool _loading = true;
  bool _planActive = true;
  bool _typing = false;
  AiCompanion? _c;
  final List<AiMessage> _messages = [];
  final Set<String> _ids = {};

  PickedFile? _pendingImage;
  bool _awaitingReply = false;
  final _rnd = Random();
  RealtimeChannel? _msgCh;
  RealtimeChannel? _rowCh;
  RealtimeChannel? _planCh;
  Timer? _planTimer;

  @override
  void initState() {
    super.initState();
    _boot();
    // Re-check the plan every 30s and on tab focus.
    _planTimer = Timer.periodic(const Duration(seconds: 30), (_) => _recheckPlan());
    SyncHub.instance.register(_resync);
    final uid = _repo.uid;
    if (uid != null) {
      _rowCh = _repo.companionChannel(uid, onChange: _reloadCompanion);
      // Plan renew/expire on the phone updates the composer live.
      _planCh = Supabase.instance.client
          .channel('web-ai-plan-$uid')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'user_subscriptions',
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'user_id',
              value: uid,
            ),
            callback: (_) => _recheckPlan(),
          )
          .subscribe();
    }
  }

  Future<void> _resync() async {
    await _recheckPlan();
    final c = _c;
    if (c == null) return;
    final msgs = await _repo.messages(c.id);
    if (!mounted) return;
    setState(() {
      for (final m in msgs) {
        if (!_ids.contains(m.id)) {
          _ids.add(m.id);
          _messages.add(m);
        }
      }
      _messages.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    });
  }

  @override
  void dispose() {
    SyncHub.instance.unregister(_resync);
    _msgCh?.unsubscribe();
    _rowCh?.unsubscribe();
    _planCh?.unsubscribe();
    _planTimer?.cancel();
    _input.dispose();
    _scroll.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  Future<void> _boot() async {
    // Show the pre-loaded chat at once, then refresh quietly below.
    final cache = ChatCache.instance;
    if (cache.companion != null && cache.companionMessages != null) {
      _c = cache.companion;
      _messages
        ..clear()
        ..addAll(cache.companionMessages!);
      _ids
        ..clear()
        ..addAll(cache.companionMessages!.map((m) => m.id));
      if (mounted) setState(() => _loading = false);
      _scrollToBottom();
    }
    final c = await _repo.companion();
    final plan = await _repo.planActive();
    if (!mounted) return;
    setState(() {
      _c = c;
      _planActive = plan;
    });
    if (c != null) {
      final msgs = await _repo.messages(c.id);
      if (!mounted) return;
      setState(() {
        _messages
          ..clear()
          ..addAll(msgs);
        _ids
          ..clear()
          ..addAll(msgs.map((m) => m.id));
        _loading = false;
      });
      _msgCh = _repo.messagesChannel(
        c.id,
        onInsert: _onRealtimeInsert,
        onDelete: _onRealtimeDelete,
      );
      _scrollToBottom();
    } else {
      setState(() => _loading = false);
    }
  }

  Future<void> _reloadCompanion() async {
    final c = await _repo.companion();
    if (!mounted) return;
    if (c == null) {
      // Deleted on the phone.
      setState(() {
        _c = null;
        _messages.clear();
        _ids.clear();
      });
      return;
    }
    final hadNone = _c == null;
    setState(() => _c = c);
    if (hadNone) _boot();
  }

  Future<void> _recheckPlan() async {
    final plan = await _repo.planActive();
    if (mounted && plan != _planActive) setState(() => _planActive = plan);
  }

  void _onRealtimeInsert(AiMessage m) {
    if (_ids.contains(m.id)) return;
    // Hold a realtime reply until the typing time is over (no double show).
    if (m.role == 'assistant' && _awaitingReply) return;
    setState(() {
      _ids.add(m.id);
      _messages.add(m);
      if (m.role == 'assistant') _typing = false;
      _messages.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    });
    _scrollToBottom();
  }

  void _onRealtimeDelete(String id) {
    if (!_ids.contains(id)) return;
    setState(() {
      _ids.remove(id);
      _messages.removeWhere((m) => m.id == id);
    });
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  void _toast(String m) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        backgroundColor: _purple,
        content: Text(m, style: const TextStyle(color: Colors.white)),
      ),
    );

  Future<void> _pickImage() async {
    final picked = await pickFiles(accept: 'image/*');
    if (picked.isEmpty) return;
    final f = picked.first;
    if (f.bytes.length > 10 * 1024 * 1024) {
      _toast('That image is too large (max 10 MB)');
      return;
    }
    setState(() => _pendingImage = f);
  }

  Future<void> _send() async {
    final c = _c;
    if (c == null || !_planActive) return;
    final text = _input.text.trim();
    final img = _pendingImage;
    if (text.isEmpty && img == null) return;

    String? imagePath;
    try {
      if (img != null) {
        final ext = img.mime.contains('png')
            ? 'png'
            : img.mime.contains('webp')
            ? 'webp'
            : img.mime.contains('gif')
            ? 'gif'
            : img.mime.contains('heic')
            ? 'heic'
            : 'jpg';
        imagePath = await _repo.uploadImage(img.bytes, ext, img.mime);
      }
    } catch (_) {
      _toast('Could not upload the image. Try again.');
      return;
    }

    _input.clear();
    setState(() => _pendingImage = null);

    AiMessage sent;
    try {
      sent = await _repo.sendUserMessage(
        c.id,
        content: text,
        imagePath: imagePath,
      );
    } catch (_) {
      _toast('Could not send your message. Try again.');
      return;
    }
    if (!_ids.contains(sent.id)) {
      setState(() {
        _ids.add(sent.id);
        _messages.add(sent);
      });
    }
    _scrollToBottom();
    await _replyFlow(sent.id);
  }

  /// Human-like reply: pre-pause, animated dots, then hold the dots for a time
  /// based on the reply length before showing it.
  Future<void> _replyFlow(String messageId) async {
    _awaitingReply = true;
    await Future.delayed(Duration(milliseconds: 700 + _rnd.nextInt(900)));
    if (!mounted) {
      _awaitingReply = false;
      return;
    }
    setState(() => _typing = true);
    final shownAt = DateTime.now();
    final res = await _repo.requestReply(messageId);
    if (!mounted) {
      _awaitingReply = false;
      return;
    }
    if (!res.ok || res.reply == null) {
      setState(() {
        _typing = false;
        _awaitingReply = false;
        final i = _messages.indexWhere((m) => m.id == messageId);
        if (i != -1) _messages[i].failed = true;
      });
      if (res.error != null) _toast(res.error!);
      return;
    }
    final reply = res.reply!;
    final target =
        (900 + reply.content.length * 38 + _rnd.nextInt(600)).clamp(1200, 7000);
    final elapsed = DateTime.now().difference(shownAt).inMilliseconds;
    final hold = target - elapsed;
    if (hold > 0) await Future.delayed(Duration(milliseconds: hold));
    if (!mounted) {
      _awaitingReply = false;
      return;
    }
    _awaitingReply = false;
    setState(() => _typing = false);
    _onRealtimeInsert(reply);
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_c == null) return const _EmptyCompanion();
    final c = _c!;
    final theme = themeFor(c.chatTheme);
    return Column(
      children: [
        _header(c),
        const Divider(height: 1),
        Expanded(
          child: Stack(
            fit: StackFit.expand,
            children: [
              Positioned.fill(
                child: Image.network(
                  theme.wallpaper,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) =>
                      Container(color: AppColors.conversationBg),
                ),
              ),
              _messageList(theme),
            ],
          ),
        ),
        if (_planActive) _composer() else _planEndedBar(),
      ],
    );
  }

  Widget _header(AiCompanion c) => Container(
    height: 66,
    padding: const EdgeInsets.symmetric(horizontal: 16),
    color: AppColors.panelBg,
    child: Row(
      children: [
        GestureDetector(
          onTap: () => _openProfile(c),
          child: CompanionAvatar(companion: c, size: 42),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: GestureDetector(
            onTap: () => _openProfile(c),
            behavior: HitTestBehavior.opaque,
            child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      c.name,
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.heading,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  _aiTag(),
                ],
              ),
              Text(
                _typing ? 'typing…' : c.typeLabel,
                style: TextStyle(
                  fontSize: 12.5,
                  color: _typing ? _purple : AppColors.meta,
                ),
              ),
            ],
            ),
          ),
        ),
        PopupMenuButton<String>(
          icon: const Icon(Icons.more_horiz, color: AppColors.body),
          color: Colors.white,
          onSelected: (v) {
            if (v == 'info') _openProfile(c);
            if (v == 'clear') _confirmClear(c);
          },
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'info', child: Text('Companion info')),
            PopupMenuItem(value: 'clear', child: Text('Clear chat')),
          ],
        ),
      ],
    ),
  );

  Widget _messageList(CompanionTheme theme) {
    if (_messages.isEmpty && !_typing) {
      return Center(
        child: Text(
          'Say hi to ${_c!.name}',
          style: const TextStyle(color: AppColors.meta),
        ),
      );
    }
    return ListView.builder(
      controller: _scroll,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      itemCount: _messages.length + (_typing ? 1 : 0),
      itemBuilder: (_, i) {
        if (i == _messages.length) return _typingBubble(theme);
        final m = _messages[i];
        final prev = i > 0 ? _messages[i - 1] : null;
        final sep = _daySeparator(prev?.createdAt, m.createdAt);
        return Column(
          children: [
            if (sep != null) _dayChip(sep),
            _bubble(m, theme),
          ],
        );
      },
    );
  }

  Widget _bubble(AiMessage m, CompanionTheme theme) {
    final mine = m.mine;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: GestureDetector(
        onTap: m.failed ? () => _retry(m) : null,
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.fromLTRB(12, 9, 12, 7),
          constraints: const BoxConstraints(maxWidth: 440),
          decoration: BoxDecoration(
            color: mine ? theme.mine : theme.their,
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(14),
              topRight: const Radius.circular(14),
              bottomLeft: Radius.circular(mine ? 14 : 4),
              bottomRight: Radius.circular(mine ? 4 : 14),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (m.imagePath != null) _image(m.imagePath!),
              if (m.content.isNotEmpty)
                SelectableText(
                  m.content,
                  style: TextStyle(
                    fontSize: 14,
                    color: mine ? Colors.white : AppColors.body,
                  ),
                ),
              const SizedBox(height: 3),
              Text(
                m.failed
                    ? 'No reply. Click to retry'
                    : TimeOfDay.fromDateTime(m.createdAt).format(context),
                style: TextStyle(
                  fontSize: 10.5,
                  color: m.failed
                      ? (mine ? Colors.white : AppColors.missed)
                      : (mine ? Colors.white70 : AppColors.meta),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _retry(AiMessage m) async {
    setState(() => m.failed = false);
    await _replyFlow(m.id);
  }

  Widget _image(String path) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: FutureBuilder<String?>(
      future: _repo.signedUrl(path),
      builder: (_, snap) {
        final url = snap.data;
        if (url == null) {
          return const SizedBox(
            width: 220,
            height: 160,
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          );
        }
        return GestureDetector(
          onTap: () => _lightbox(url),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Image.network(url, width: 280, fit: BoxFit.cover),
          ),
        );
      },
    ),
  );

  void _lightbox(String url) => showDialog<void>(
    context: context,
    builder: (_) => Dialog(
      backgroundColor: Colors.transparent,
      child: InteractiveViewer(child: Image.network(url)),
    ),
  );

  Widget _typingBubble(CompanionTheme theme) => Align(
    alignment: Alignment.centerLeft,
    child: Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: theme.their,
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(14),
          topRight: Radius.circular(14),
          bottomLeft: Radius.circular(4),
          bottomRight: Radius.circular(14),
        ),
      ),
      child: const _TypingDots(),
    ),
  );

  Widget _composer() => Container(
    padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
    color: AppColors.panelBg,
    child: Column(
      children: [
        if (_pendingImage != null)
          Align(
            alignment: Alignment.centerLeft,
            child: Stack(
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 18, bottom: 6),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.memory(
                      _pendingImage!.bytes,
                      width: 72,
                      height: 72,
                      fit: BoxFit.cover,
                    ),
                  ),
                ),
                Positioned(
                  right: 0,
                  child: GestureDetector(
                    onTap: () => setState(() => _pendingImage = null),
                    child: const CircleAvatar(
                      radius: 11,
                      backgroundColor: Colors.black54,
                      child: Icon(Icons.close, size: 14, color: Colors.white),
                    ),
                  ),
                ),
              ],
            ),
          ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            IconButton(
              tooltip: 'Add image',
              onPressed: _pickImage,
              icon: const Icon(Icons.image_outlined, color: AppColors.meta),
            ),
            Expanded(
              child: Focus(
                onKeyEvent: (node, e) {
                  if (e is KeyDownEvent &&
                      e.logicalKey == LogicalKeyboardKey.enter &&
                      !HardwareKeyboard.instance.isShiftPressed) {
                    _send();
                    return KeyEventResult.handled;
                  }
                  return KeyEventResult.ignored;
                },
                child: TextField(
                  controller: _input,
                  focusNode: _inputFocus,
                  maxLines: 5,
                  minLines: 1,
                  maxLength: 2000,
                  buildCounter:
                      (_, {required currentLength, required isFocused, maxLength}) =>
                          null,
                  decoration: InputDecoration(
                    hintText: 'Type a message',
                    filled: true,
                    fillColor: AppColors.conversationBg,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(22),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            CircleAvatar(
              radius: 22,
              backgroundColor: _purple,
              child: IconButton(
                tooltip: 'Send',
                onPressed: _send,
                icon: const Icon(Icons.send_rounded, color: Colors.white, size: 20),
              ),
            ),
          ],
        ),
      ],
    ),
  );

  Widget _planEndedBar() => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(16),
    color: const Color(0xFFF3EEFA),
    child: Text(
      '👑 Your AI Companion plan has ended. Renew it in the SchatzApp mobile app.',
      textAlign: TextAlign.center,
      style: TextStyle(fontSize: 13.5, color: AppColors.body),
    ),
  );

  Future<void> _confirmClear(AiCompanion c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Clear chat'),
        content: Text('Delete all messages with ${c.name}? This cannot be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Clear', style: TextStyle(color: AppColors.missed)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _repo.clearChat(c.id);
    if (!mounted) return;
    setState(() {
      _messages.clear();
      _ids.clear();
    });
  }

  Future<void> _openProfile(AiCompanion c) async {
    await showCompanionProfile(
      context,
      companion: c,
      planActive: _planActive,
      onCleared: () {
        if (!mounted) return;
        setState(() {
          _messages.clear();
          _ids.clear();
        });
      },
    );
  }

  String? _daySeparator(DateTime? prev, DateTime cur) {
    if (prev != null &&
        prev.year == cur.year &&
        prev.month == cur.month &&
        prev.day == cur.day) {
      return null;
    }
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final d = DateTime(cur.year, cur.month, cur.day);
    final diff = today.difference(d).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Yesterday';
    return '${cur.day}/${cur.month}/${cur.year}';
  }

  Widget _dayChip(String label) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(
        color: AppColors.lavenderSoft,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        label,
        style: const TextStyle(fontSize: 11.5, color: AppColors.meta),
      ),
    ),
  );

  Widget _aiTag() => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
    decoration: BoxDecoration(
      color: _purple.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(5),
    ),
    child: const Text(
      'AI',
      style: TextStyle(
        fontSize: 10,
        fontWeight: FontWeight.w700,
        color: _purple,
      ),
    ),
  );

}

class _EmptyCompanion extends StatelessWidget {
  const _EmptyCompanion();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.auto_awesome, size: 54, color: _purple),
            const SizedBox(height: 16),
            const Text(
              'Set up your AI Companion on your phone',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: AppColors.heading,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Open SchatzApp on your phone, go to Chats → ⋯ → AI Companion. '
              'Your chat will appear here.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13.5, color: AppColors.meta),
            ),
          ],
        ),
      ),
    );
  }
}

/// Three dots bouncing one after another.
class _TypingDots extends StatefulWidget {
  const _TypingDots();

  @override
  State<_TypingDots> createState() => _TypingDotsState();
}

class _TypingDotsState extends State<_TypingDots>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (_, _) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: List.generate(3, (i) {
            final t = (_c.value - i * 0.18) % 1.0;
            final lift = t < 0.3 ? (1 - (t / 0.3 - 0.5).abs() * 2) : 0.0;
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2.5),
              child: Transform.translate(
                offset: Offset(0, -4 * lift),
                child: Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: AppColors.meta.withValues(alpha: 0.4 + 0.6 * lift),
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            );
          }),
        );
      },
    );
  }
}
