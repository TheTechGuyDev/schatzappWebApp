import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:web/web.dart' as web;

import '../../data/live/chat_repo.dart';
import '../../platform/web_files.dart';
import '../../theme/app_theme.dart';
import 'chat_dialogs.dart';

const _mySpaceBg = Color(0xFFEEE3FA);
const _purple = AppColors.primary; // #935CCC

/// The notepad logo on a light purple circle, used everywhere for My Space.
Widget mySpaceAvatar(double size) => Container(
  width: size,
  height: size,
  decoration: const BoxDecoration(color: _mySpaceBg, shape: BoxShape.circle),
  padding: EdgeInsets.all(size * 0.18),
  child: Image.asset('assets/images/my_space.png', fit: BoxFit.contain),
);

/// Opens the dedicated My Space profile page (as a centered dialog).
Future<void> openMySpaceProfile(
  BuildContext context, {
  required String conversationId,
  VoidCallback? onChatTheme,
  Future<void> Function()? onClearChat,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => Dialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440, maxHeight: 720),
        child: _MySpaceProfile(
          conversationId: conversationId,
          onChatTheme: onChatTheme,
          onClearChat: onClearChat,
        ),
      ),
    ),
  );
}

class _MySpaceProfile extends StatefulWidget {
  const _MySpaceProfile({
    required this.conversationId,
    this.onChatTheme,
    this.onClearChat,
  });

  final String conversationId;
  final VoidCallback? onChatTheme;
  final Future<void> Function()? onClearChat;

  @override
  State<_MySpaceProfile> createState() => _MySpaceProfileState();
}

class _MySpaceProfileState extends State<_MySpaceProfile> {
  final _repo = ChatRepo.instance;
  SupabaseClient get _sb => Supabase.instance.client;

  int _media = 0, _links = 0, _files = 0;
  bool _locked = false;
  RealtimeChannel? _channel;

  @override
  void initState() {
    super.initState();
    _loadCounts();
    _loadLock();
    // Live counts: refresh when messages change in this conversation.
    _channel = _sb
        .channel('myspace-counts-${widget.conversationId}')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'messages',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'conversation_id',
            value: widget.conversationId,
          ),
          callback: (_) => _loadCounts(),
        )
        .subscribe();
  }

  @override
  void dispose() {
    _channel?.unsubscribe();
    super.dispose();
  }

  Future<void> _loadCounts() async {
    try {
      final rows = await _sb
          .from('messages')
          .select('message_type, content')
          .eq('conversation_id', widget.conversationId);
      var media = 0, links = 0, files = 0;
      final link = RegExp(r'https?://', caseSensitive: false);
      for (final r in rows as List) {
        final t = '${r['message_type'] ?? ''}';
        final c = '${r['content'] ?? ''}';
        if (t == 'image' || t == 'image_group' || t == 'video') {
          media++;
        } else if (t == 'document') {
          files++;
        } else if (link.hasMatch(c)) {
          links++;
        }
      }
      if (mounted) {
        setState(() {
          _media = media;
          _links = links;
          _files = files;
        });
      }
    } catch (_) {}
  }

  Future<void> _loadLock() async {
    final locked = await _repo.isMyPrivateLock(widget.conversationId);
    if (mounted) setState(() => _locked = locked);
  }

  void _toast(String m) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        backgroundColor: _purple,
        content: Text(m, style: const TextStyle(color: Colors.white)),
      ),
    );

  Future<bool> _passwordGate() async {
    if (!await _repo.appPasswordSet()) return false;
    if (!mounted) return false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => PasswordGateDialog(verify: _repo.verifyAppPassword),
    );
    return ok == true;
  }

  Future<void> _toggleLock() async {
    if (!await _repo.appPasswordSet()) {
      _toast('Set an App Password in Settings to lock chats');
      return;
    }
    if (!await _passwordGate()) return;
    try {
      await _repo.setPrivateLock(widget.conversationId, !_locked);
      await _repo.refresh();
      if (!mounted) return;
      setState(() => _locked = !_locked);
      _toast(
        _locked
            ? 'My Space is locked'
            : 'My Space is unlocked and back in your chats',
      );
    } catch (_) {
      _toast('Could not change the lock');
    }
  }

  Future<void> _clear() async {
    final job = widget.onClearChat;
    if (job != null) {
      await job();
    } else {
      await _repo.clearChat(widget.conversationId);
    }
    if (mounted) _toast('Chat cleared');
  }

  Future<void> _export() async {
    try {
      final rows = await _sb
          .from('messages')
          .select('content, message_type, created_at')
          .eq('conversation_id', widget.conversationId)
          .order('created_at', ascending: true);
      final b = StringBuffer('My Space\n\n');
      for (final r in rows as List) {
        final at = '${r['created_at'] ?? ''}';
        final t = '${r['message_type'] ?? 'text'}';
        final c = '${r['content'] ?? ''}';
        b.writeln('[$at] ${c.isNotEmpty ? c : '($t)'}');
      }
      final bytes = Uint8List.fromList(utf8.encode(b.toString()));
      final blob = bytesToBlob(bytes, 'text/plain');
      final url = web.URL.createObjectURL(blob);
      final a = web.document.createElement('a') as web.HTMLAnchorElement
        ..href = url
        ..download = 'my-space.txt';
      a.click();
      web.URL.revokeObjectURL(url);
    } catch (_) {
      if (mounted) _toast('Could not export the chat');
    }
  }

  Future<void> _menu(Offset pos) async {
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(pos.dx, pos.dy, 16, 0),
      color: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      items: [
        PopupMenuItem(
          value: 'lock',
          child: Row(
            children: [
              Icon(
                _locked ? Icons.lock_open_outlined : Icons.lock_outline,
                color: _purple,
                size: 22,
              ),
              const SizedBox(width: 12),
              Text(_locked ? 'Unlock chat' : 'Lock chat'),
            ],
          ),
        ),
        const PopupMenuItem(
          value: 'clear',
          child: Row(
            children: [
              Icon(Icons.cleaning_services_outlined,
                  color: Color(0xFFE05C6E), size: 20),
              SizedBox(width: 12),
              Text('Clear chat', style: TextStyle(color: Color(0xFFE05C6E))),
            ],
          ),
        ),
        const PopupMenuItem(
          value: 'export',
          child: Row(
            children: [
              Icon(Icons.ios_share, color: _purple, size: 22),
              SizedBox(width: 12),
              Text('Export chat'),
            ],
          ),
        ),
      ],
    );
    switch (choice) {
      case 'lock':
        await _toggleLock();
      case 'clear':
        await _clear();
      case 'export':
        await _export();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Top bar with close and "...".
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
          child: Row(
            children: [
              IconButton(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close, color: AppColors.heading),
              ),
              const Spacer(),
              Builder(
                builder: (bctx) => IconButton(
                  tooltip: 'More',
                  onPressed: () {
                    final box = bctx.findRenderObject() as RenderBox;
                    _menu(box.localToGlobal(Offset(0, box.size.height)));
                  },
                  icon: const Icon(Icons.more_horiz, color: AppColors.heading),
                ),
              ),
            ],
          ),
        ),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(22, 4, 22, 22),
            child: Column(
              children: [
                mySpaceAvatar(96),
                const SizedBox(height: 14),
                const Text(
                  ChatRepo.mySpaceName,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: AppColors.heading,
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Your personal space for saved items.',
                  style: TextStyle(fontSize: 13, color: AppColors.meta),
                ),
                const SizedBox(height: 20),
                _row(
                  Icons.perm_media_outlined,
                  'Media, Links and Files',
                  '$_media Media, $_links Links, $_files Files',
                  () => _toast('Shared media is on the phone for now'),
                ),
                _row(
                  Icons.star_border_rounded,
                  'Important',
                  'View important chats',
                  () => _toast('Important is on the phone for now'),
                ),
                _row(
                  Icons.cleaning_services_outlined,
                  'Clear Chat',
                  'Delete all messages in this chat',
                  _clear,
                  color: const Color(0xFFE05C6E),
                ),
                _row(
                  Icons.palette_outlined,
                  'Chat theme',
                  'Pick your preference',
                  () {
                    Navigator.pop(context);
                    widget.onChatTheme?.call();
                  },
                ),
                const SizedBox(height: 18),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF3EEFA),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 26,
                        height: 26,
                        decoration: const BoxDecoration(
                          color: AppColors.online,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.lock,
                          size: 15,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Text(
                          'Messages are private and secure',
                          style: TextStyle(fontSize: 13, color: AppColors.body),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _row(
    IconData icon,
    String title,
    String subtitle,
    VoidCallback onTap, {
    Color? color,
  }) {
    final c = color ?? AppColors.heading;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 4),
        child: Row(
          children: [
            Icon(icon, size: 24, color: color ?? _purple),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: c,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: const TextStyle(fontSize: 13, color: AppColors.meta),
                  ),
                ],
              ),
            ),
            const Icon(
              Icons.chevron_right_rounded,
              color: AppColors.meta,
              size: 22,
            ),
          ],
        ),
      ),
    );
  }
}
