import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:web/web.dart' as web;

import '../../data/live/chat_cache.dart';
import '../../data/live/support_repo.dart';
import '../../platform/web_files.dart';
import '../../theme/app_theme.dart';

const _purple = AppColors.primary;

/// Purple text turns white in dark mode (icons and buttons stay purple).
Color accentText(BuildContext c) =>
    Theme.of(c).brightness == Brightness.dark ? Colors.white : _purple;

/// Business support: search a business and chat with its support.
class BusinessSupportPage extends StatefulWidget {
  const BusinessSupportPage({super.key, this.initialUsername});
  static const routePath = '/business-support';
  final String? initialUsername;

  @override
  State<BusinessSupportPage> createState() => _BusinessSupportPageState();
}

class _BusinessSupportPageState extends State<BusinessSupportPage> {
  final _repo = SupportRepo.instance;
  final _search = TextEditingController();
  Timer? _debounce;
  bool _loading = true;
  List<Merchant> _results = const [];
  List<Merchant> _mine = const [];
  String? _openUsername;

  @override
  void initState() {
    super.initState();
    _openUsername = widget.initialUsername;
    _loadMine();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _loadMine() async {
    final m = await _repo.myMerchants();
    if (mounted) {
      setState(() {
        _mine = m;
        _loading = false;
      });
    }
  }

  void _onQuery(String q) {
    _debounce?.cancel();
    if (q.trim().length < 2) {
      setState(() => _results = const []);
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 350), () async {
      final r = await _repo.search(q.trim());
      if (mounted) setState(() => _results = r);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_openUsername != null) {
      return SupportChatView(
        username: _openUsername!,
        onBack: () => setState(() => _openUsername = null),
      );
    }
    final searching = _search.text.trim().length >= 2;
    final list = searching ? _results : _mine;
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
          alignment: Alignment.centerLeft,
          child: const Text(
            'Business support',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: TextField(
            controller: _search,
            onChanged: _onQuery,
            decoration: InputDecoration(
              hintText: 'Search a business username or name',
              prefixIcon: const Icon(Icons.search),
              filled: true,
              fillColor: AppColors.conversationBg,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide.none,
              ),
            ),
          ),
        ),
        if (!searching)
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 16, 20, 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Your support chats',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
              ),
            ),
          ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : list.isEmpty
              ? Center(
                  child: Text(
                    searching ? 'No businesses found.' : 'No support chats yet.',
                    style: const TextStyle(color: AppColors.meta),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  itemCount: list.length,
                  itemBuilder: (_, i) => _merchantTile(list[i]),
                ),
        ),
      ],
    );
  }

  Widget _merchantTile(Merchant m) => ListTile(
    leading: merchantLogo(m, 44),
    title: Row(
      children: [
        Flexible(
          child: Text(
            m.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
        if (m.verified) ...[
          const SizedBox(width: 4),
          const Icon(Icons.verified, size: 15, color: _purple),
        ],
      ],
    ),
    subtitle: Text('@${m.username}'),
    trailing: TextButton(
      onPressed: () => setState(() => _openUsername = m.username),
      style: TextButton.styleFrom(foregroundColor: accentText(context)),
      child: const Text('Contact Support'),
    ),
    onTap: () => setState(() => _openUsername = m.username),
  );
}

/// A merchant logo, or the first letter on a purple circle.
Widget merchantLogo(Merchant m, double size) {
  if ((m.logoUrl ?? '').isNotEmpty) {
    return ClipOval(
      child: Image.network(
        m.logoUrl!,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => _letter(m, size),
      ),
    );
  }
  return _letter(m, size);
}

Widget _letter(Merchant m, double size) => Container(
  width: size,
  height: size,
  decoration: const BoxDecoration(color: _purple, shape: BoxShape.circle),
  alignment: Alignment.center,
  child: Text(
    m.name.isNotEmpty ? m.name[0].toUpperCase() : '?',
    style: TextStyle(
      color: Colors.white,
      fontSize: size * 0.42,
      fontWeight: FontWeight.w700,
    ),
  ),
);

/// The support chat with one business. Used in the page and the /support link.
class SupportChatView extends StatefulWidget {
  const SupportChatView({super.key, required this.username, this.onBack});
  final String username;
  final VoidCallback? onBack;

  @override
  State<SupportChatView> createState() => _SupportChatViewState();
}

class _SupportChatViewState extends State<SupportChatView> {
  final _repo = SupportRepo.instance;
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _rnd = Random();

  bool _loading = true;
  bool _typing = false;
  bool _uploading = false;
  Merchant? _m;
  DateTime? _hiddenAt;
  List<SupportMessage> _messages = const [];
  List<SupportCase> _cases = const [];
  RealtimeChannel? _ch;
  String? _error;

  @override
  void initState() {
    super.initState();
    _boot();
  }

  @override
  void dispose() {
    _ch?.unsubscribe();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _boot() async {
    // Show the pre-loaded snapshot at once, then refresh quietly.
    final cached = ChatCache.instance.supportByUsername(widget.username);
    if (cached != null) {
      _m = cached.merchant;
      _hiddenAt = cached.hiddenAt;
      _messages = cached.messages;
      _cases = cached.cases;
      if (mounted) setState(() => _loading = false);
      _scrollToBottom();
      _ch = _repo.channel(_m!.id, onChange: _reload);
      await _reload();
      return;
    }
    final m = await _repo.merchant(widget.username);
    if (!mounted) return;
    if (m == null) {
      setState(() {
        _loading = false;
        _error = 'This business was not found.';
      });
      return;
    }
    _hiddenAt = await _repo.hiddenAt(m.id);
    if (!mounted) return;
    setState(() => _m = m);
    await _reload();
    if (!mounted) return;
    setState(() => _loading = false);
    _ch = _repo.channel(m.id, onChange: _reload);
    _scrollToBottom();
  }

  Future<void> _reload() async {
    final m = _m;
    if (m == null) return;
    final msgs = await _repo.messages(m.id, since: _hiddenAt);
    final cases = await _repo.cases(m.id);
    if (!mounted) return;
    setState(() {
      _messages = msgs;
      _cases = cases;
    });
    _scrollToBottom();
  }

  SupportCase? get _openCase =>
      _cases.where((c) => c.status != 'resolved').isNotEmpty
      ? _cases.lastWhere((c) => c.status != 'resolved')
      : (_cases.isEmpty ? null : _cases.last);

  String _statusLine() {
    final s = _openCase?.status ?? '';
    return switch (s) {
      'waiting' => 'Waiting for an agent',
      'answering' => 'Agent connected',
      'pending' => 'Case open',
      _ => 'Customer Support',
    };
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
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

  Future<void> _send(String body) async {
    final m = _m;
    if (m == null || body.trim().isEmpty) return;
    _input.clear();
    final res = await _repo.send(m.id, body.trim());
    if (!mounted) return;
    if (res.error != null) {
      _toast(res.error!);
      return;
    }
    await _reload();
    if (res.aiReply && res.caseId != null) {
      await Future.delayed(Duration(milliseconds: 700 + _rnd.nextInt(900)));
      if (!mounted) return;
      setState(() => _typing = true);
      await _repo.aiReply(res.caseId!);
      if (!mounted) return;
      setState(() => _typing = false);
      await _reload();
    }
  }

  Future<void> _attach() async {
    final c = _openCase;
    if (c == null || _uploading) return;
    final picked = await pickFiles(accept: 'image/*,application/pdf,.doc,.docx');
    if (picked.isEmpty) return;
    final f = picked.first;
    if (f.bytes.length > 10 * 1024 * 1024) {
      _toast('File is larger than 10 MB.');
      return;
    }
    setState(() => _uploading = true);
    final err = await _repo.sendFile(
      caseId: c.id,
      bytes: f.bytes,
      fileName: f.name,
      mime: f.mime,
    );
    if (!mounted) return;
    setState(() => _uploading = false);
    if (err != null) {
      _toast(err);
      return;
    }
    await _reload();
  }

  Future<void> _openFile(SupportMessage msg) async {
    final path = msg.filePath;
    if (path == null) return;
    final url = await _repo.signedFileUrl(path);
    if (url == null) {
      if (mounted) _toast('Could not open the file.');
      return;
    }
    web.window.open(url, '_blank');
  }

  Future<void> _talkToPerson() async {
    final c = _openCase;
    if (c == null) return;
    await _repo.requestHuman(c.id);
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null || _m == null) {
      return _ErrorView(message: _error ?? 'Not found', onBack: widget.onBack);
    }
    final m = _m!;
    final showHuman = (_openCase?.status ?? '') == 'ai';
    return Column(
      children: [
        _header(m),
        const Divider(height: 1),
        Expanded(child: _list(m)),
        if (showHuman)
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: OutlinedButton.icon(
                onPressed: _talkToPerson,
                style: OutlinedButton.styleFrom(
                  foregroundColor: accentText(context),
                ),
                icon: const Icon(Icons.support_agent, size: 18, color: _purple),
                label: const Text('Talk to a person'),
              ),
            ),
          ),
        _composer(),
      ],
    );
  }

  Widget _header(Merchant m) => Container(
    height: 64,
    padding: const EdgeInsets.symmetric(horizontal: 12),
    color: AppColors.panelBg,
    child: Row(
      children: [
        if (widget.onBack != null)
          IconButton(
            onPressed: widget.onBack,
            icon: const Icon(Icons.arrow_back, color: AppColors.body),
          ),
        merchantLogo(m, 40),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      m.name,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                        color: AppColors.heading,
                      ),
                    ),
                  ),
                  if (m.verified) ...[
                    const SizedBox(width: 4),
                    const Icon(Icons.verified, size: 15, color: _purple),
                  ],
                ],
              ),
              Text(
                _typing ? 'typing…' : _statusLine(),
                style: TextStyle(
                  fontSize: 12.5,
                  color: _typing ? accentText(context) : AppColors.meta,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _list(Merchant m) {
    return ListView(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      children: [
        _welcomeCard(m),
        for (var i = 0; i < _messages.length; i++) ...[
          if (i == 0 || _messages[i].caseId != _messages[i - 1].caseId)
            _caseDivider(_messages[i]),
          _bubble(m, _messages[i]),
        ],
        if (_typing) _typingBubble(),
      ],
    );
  }

  Widget _welcomeCard(Merchant m) => Container(
    margin: const EdgeInsets.only(bottom: 14),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.05),
          blurRadius: 12,
        ),
      ],
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            merchantLogo(m, 36),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Welcome to ${m.name} Support',
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 15,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          (m.description ?? '').isNotEmpty
              ? m.description!
              : "We're here to help. Pick a topic or type your question below.",
          style: const TextStyle(fontSize: 13.5, color: AppColors.body),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final t in const [
              'Payment issue',
              'Refund',
              'My order',
              'Something else',
            ])
              OutlinedButton(
                onPressed: () => _send(t),
                style: OutlinedButton.styleFrom(
                  foregroundColor: accentText(context),
                ),
                child: Text(t),
              ),
          ],
        ),
      ],
    ),
  );

  Widget _caseDivider(SupportMessage first) {
    final c = _cases.where((x) => x.id == first.caseId);
    final no = c.isEmpty ? '' : c.first.caseNo;
    final d = first.createdAt;
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final label = '${d.day} ${months[d.month - 1]} ${d.year}'
        '${no.isNotEmpty ? ' · $no' : ''}';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Row(
        children: [
          const Expanded(child: Divider()),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Text(
              label,
              style: const TextStyle(fontSize: 11.5, color: AppColors.meta),
            ),
          ),
          const Expanded(child: Divider()),
        ],
      ),
    );
  }

  Widget _bubble(Merchant m, SupportMessage msg) {
    if (msg.sender == 'system') {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Center(
          child: Text(
            msg.body,
            style: const TextStyle(fontSize: 11.5, color: AppColors.meta),
          ),
        ),
      );
    }
    final mine = msg.sender == 'customer';
    final label = switch (msg.sender) {
      'ai' => '${m.name} Assistant',
      'agent' => (msg.agentName ?? 'Agent').split(' ').first,
      _ => null,
    };
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        constraints: const BoxConstraints(maxWidth: 440),
        decoration: BoxDecoration(
          color: mine ? _purple : AppColors.conversationBg,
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
            if (label != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      msg.sender == 'ai'
                          ? Icons.smart_toy_outlined
                          : Icons.support_agent,
                      size: 14,
                      color: mine ? Colors.white : accentText(context),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: mine ? Colors.white : accentText(context),
                      ),
                    ),
                  ],
                ),
              ),
            if (msg.isBlocked) _blockedRow(msg, mine),
            if (msg.hasFile) _fileRow(msg, mine),
            if (msg.body.isNotEmpty)
              SelectableText(
                msg.body,
                style: TextStyle(
                  fontSize: 14,
                  color: mine ? Colors.white : AppColors.body,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _blockedRow(SupportMessage msg, bool mine) {
    final fg = mine ? Colors.white : AppColors.body;
    return Padding(
      padding: EdgeInsets.only(bottom: msg.body.isNotEmpty ? 6 : 0),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.block, size: 18, color: fg),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              msg.fileBlocked ?? 'This file was blocked.',
              style: TextStyle(
                fontSize: 14,
                fontStyle: FontStyle.italic,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _fileRow(SupportMessage msg, bool mine) {
    final fg = mine ? Colors.white : AppColors.body;
    return InkWell(
      onTap: () => _openFile(msg),
      child: Padding(
        padding: EdgeInsets.only(bottom: msg.body.isNotEmpty ? 6 : 0),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              msg.isImage ? Icons.image_outlined : Icons.insert_drive_file_outlined,
              size: 18,
              color: fg,
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                msg.fileName ?? 'Attachment',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  color: fg,
                  decoration: TextDecoration.underline,
                  decorationColor: fg,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _typingBubble() => Align(
    alignment: Alignment.centerLeft,
    child: Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.conversationBg,
        borderRadius: BorderRadius.circular(14),
      ),
      child: const Text(
        '…',
        style: TextStyle(fontSize: 18, color: AppColors.meta),
      ),
    ),
  );

  Widget _composer() {
    final agentJoined = (_openCase?.status ?? '') == 'answering';
    return Container(
    padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
    color: AppColors.panelBg,
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (agentJoined)
          IconButton(
            onPressed: _uploading ? null : _attach,
            tooltip: 'Attach a file',
            icon: _uploading
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.attach_file, color: _purple),
          ),
        Expanded(
          child: TextField(
            controller: _input,
            minLines: 1,
            maxLines: 4,
            onSubmitted: _send,
            decoration: InputDecoration(
              hintText: 'Type your message',
              filled: true,
              fillColor: AppColors.conversationBg,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(22),
                borderSide: BorderSide.none,
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        CircleAvatar(
          radius: 22,
          backgroundColor: _purple,
          child: IconButton(
            onPressed: () => _send(_input.text),
            icon: const Icon(Icons.send_rounded, color: Colors.white, size: 20),
          ),
        ),
      ],
    ),
  );
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.message, this.onBack});
  final String message;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(message, style: const TextStyle(color: AppColors.meta)),
        if (onBack != null)
          TextButton(onPressed: onBack, child: const Text('Back')),
      ],
    ),
  );
}
