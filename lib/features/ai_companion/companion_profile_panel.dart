import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/live/ai_companion_repo.dart';
import '../../platform/web_files.dart';
import '../../theme/app_theme.dart';
import 'companion_avatar.dart';
import 'companion_theme.dart';

const _purple = AppColors.primary;

/// Purple text turns white in dark mode (icons and chips stay purple).
Color _accentText(BuildContext c) =>
    Theme.of(c).brightness == Brightness.dark ? Colors.white : _purple;

/// Opens the companion profile as a right-side panel.
Future<void> showCompanionProfile(
  BuildContext context, {
  required AiCompanion companion,
  required bool planActive,
  required VoidCallback onCleared,
}) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Profile',
    barrierColor: Colors.black38,
    transitionDuration: const Duration(milliseconds: 180),
    pageBuilder: (_, _, _) => Align(
      alignment: Alignment.centerRight,
      child: Material(
        color: Colors.white,
        child: SizedBox(
          width: 400,
          height: double.infinity,
          child: _CompanionProfile(
            companion: companion,
            planActive: planActive,
            onCleared: onCleared,
          ),
        ),
      ),
    ),
    transitionBuilder: (_, anim, _, child) => SlideTransition(
      position: Tween(begin: const Offset(1, 0), end: Offset.zero).animate(
        CurvedAnimation(parent: anim, curve: Curves.easeOut),
      ),
      child: child,
    ),
  );
}

class _CompanionProfile extends StatefulWidget {
  const _CompanionProfile({
    required this.companion,
    required this.planActive,
    required this.onCleared,
  });
  final AiCompanion companion;
  final bool planActive;
  final VoidCallback onCleared;

  @override
  State<_CompanionProfile> createState() => _CompanionProfileState();
}

class _CompanionProfileState extends State<_CompanionProfile> {
  final _repo = AiCompanionRepo.instance;
  late AiCompanion _c = widget.companion;
  DateTime? _expiry;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _repo.planExpiry().then((e) {
      if (mounted) setState(() => _expiry = e);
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

  Future<void> _patch(Map<String, dynamic> patch, AiCompanion Function() next) async {
    setState(() => _busy = true);
    final err = await _repo.updateCompanion(_c.id, patch);
    if (!mounted) return;
    setState(() => _busy = false);
    if (err != null) {
      _toast(err);
      return;
    }
    setState(() => _c = next());
  }

  Future<void> _choosePicture() async {
    final picked = await pickFiles(accept: 'image/*');
    if (picked.isEmpty) return;
    final f = picked.first;
    if (f.bytes.length > 8 * 1024 * 1024) {
      _toast('That image is too large (max 8 MB)');
      return;
    }
    setState(() => _busy = true);
    try {
      final old = _c.avatarPath;
      final path = await _repo.uploadAvatar(f.bytes);
      final err = await _repo.updateCompanion(_c.id, {'avatar_path': path});
      if (!mounted) return;
      if (err != null) {
        _toast(err);
      } else {
        if (old != null) await _repo.removeStoragePaths([old]);
        setState(() => _c = _rebuild(avatarPath: path));
      }
    } catch (_) {
      _toast('Could not upload the picture. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _useDefault() async {
    final old = _c.avatarPath;
    await _patch({'avatar_path': null}, () => _rebuild(clearAvatar: true));
    if (old != null) await _repo.removeStoragePaths([old]);
  }

  AiCompanion _rebuild({
    String? chatTheme,
    String? avatarPath,
    bool clearAvatar = false,
    String? name,
    int? nameChanges,
  }) => AiCompanion(
    id: _c.id,
    userId: _c.userId,
    name: name ?? _c.name,
    kind: _c.kind,
    ageRange: _c.ageRange,
    region: _c.region,
    traits: _c.traits,
    chatTheme: chatTheme ?? _c.chatTheme,
    avatarPath: clearAvatar ? null : (avatarPath ?? _c.avatarPath),
    nameChanges: nameChanges ?? _c.nameChanges,
  );

  Future<void> _rename() async {
    if (!_c.canRename) return;
    final controller = TextEditingController(text: _c.name);
    final newName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Change name'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: controller,
              autofocus: true,
              maxLength: 24,
              decoration: const InputDecoration(hintText: 'Companion name'),
            ),
            const Text(
              'You can only change the name once.',
              style: TextStyle(fontSize: 12, color: AppColors.meta),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (newName == null || newName.isEmpty || newName == _c.name) return;
    setState(() => _busy = true);
    final err = await _repo.renameCompanion(_c.id, newName);
    if (!mounted) return;
    setState(() => _busy = false);
    if (err != null) {
      _toast(err);
      return;
    }
    setState(() => _c = _rebuild(name: newName, nameChanges: 1));
    _toast('Name changed');
  }

  Future<void> _clearChat() async {
    final ok = await _confirm('Clear chat', 'Delete all messages with ${_c.name}?');
    if (ok != true) return;
    await _repo.clearChat(_c.id);
    widget.onCleared();
    if (mounted) _toast('Chat cleared');
  }

  Future<void> _delete() async {
    final ok = await _confirm(
      'Delete ${_c.name}',
      '${_c.name} and all your messages will be deleted. This cannot be undone. '
          'Your plan stays active.',
      danger: true,
    );
    if (ok != true) return;
    setState(() => _busy = true);
    await _repo.deleteCompanion(_c);
    if (mounted) Navigator.pop(context);
  }

  Future<bool?> _confirm(String title, String body, {bool danger = false}) {
    return showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              danger ? 'Delete' : 'Clear',
              style: const TextStyle(color: AppColors.missed),
            ),
          ),
        ],
      ),
    );
  }

  String _planLine() {
    if (!widget.planActive) return 'Not active';
    final e = _expiry;
    if (e == null) return 'Active';
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return 'Active until ${e.day} ${months[e.month - 1]} ${e.year}';
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
          child: Row(
            children: [
              IconButton(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close, color: AppColors.heading),
              ),
              const Expanded(
                child: Text(
                  'Companion profile',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: AbsorbPointer(
            absorbing: _busy,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(22, 8, 22, 24),
              children: [
                Center(child: CompanionAvatar(companion: c, size: 120)),
                const SizedBox(height: 12),
                Center(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        c.name,
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          color: AppColors.heading,
                        ),
                      ),
                      const SizedBox(width: 6),
                      _aiTag(),
                      if (c.canRename) ...[
                        const SizedBox(width: 2),
                        IconButton(
                          onPressed: _rename,
                          visualDensity: VisualDensity.compact,
                          tooltip: 'Change name',
                          icon: const Icon(Icons.edit_outlined,
                              size: 18, color: _purple),
                        ),
                      ],
                    ],
                  ),
                ),
                if (c.canRename)
                  const Center(
                    child: Text(
                      'You can only change the name once.',
                      style: TextStyle(fontSize: 12, color: AppColors.meta),
                    ),
                  ),
                const SizedBox(height: 4),
                Center(
                  child: Text(
                    [c.typeLabel, c.ageRange, c.region]
                        .where((s) => s.isNotEmpty)
                        .join(' · '),
                    style: const TextStyle(fontSize: 13, color: AppColors.meta),
                  ),
                ),
                const SizedBox(height: 22),
                _section('Personality'),
                Text(
                  c.traits.isEmpty ? 'No traits set' : c.traits.join(', '),
                  style: const TextStyle(fontSize: 14, color: AppColors.body),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Change on your phone',
                  style: TextStyle(fontSize: 12, color: AppColors.meta),
                ),
                const SizedBox(height: 20),
                _section('Profile picture'),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _choosePicture,
                        child: const Text('Choose a picture'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _useDefault,
                        child: const Text('Use default picture'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                _section('Chat theme'),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final e in companionThemes.entries)
                      _themeThumb(e.key, e.value),
                  ],
                ),
                const SizedBox(height: 20),
                _section('My plan'),
                Text(
                  _planLine(),
                  style: const TextStyle(fontSize: 14, color: AppColors.body),
                ),
                const SizedBox(height: 22),
                OutlinedButton.icon(
                  onPressed: _clearChat,
                  icon: const FaIcon(FontAwesomeIcons.broom, size: 16),
                  label: const Text('Clear chat'),
                ),
                const SizedBox(height: 10),
                TextButton.icon(
                  onPressed: _delete,
                  icon: const Icon(Icons.delete_outline, color: AppColors.missed),
                  label: const Text(
                    'Delete current companion',
                    style: TextStyle(color: AppColors.missed),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _section(String t) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(
      t,
      style: const TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w700,
        color: AppColors.heading,
      ),
    ),
  );

  Widget _themeThumb(String key, CompanionTheme t) {
    final on = _c.chatTheme == key;
    return GestureDetector(
      onTap: () => _patch({'chat_theme': key}, () => _rebuild(chatTheme: key)),
      child: Container(
        width: 56,
        height: 86,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: on ? _purple : AppColors.border,
            width: on ? 2.5 : 1,
          ),
          image: DecorationImage(
            image: NetworkImage(t.wallpaper),
            fit: BoxFit.cover,
            onError: (_, _) {},
          ),
        ),
        padding: const EdgeInsets.all(6),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.end,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _dot(t.their),
            const SizedBox(height: 4),
            Align(alignment: Alignment.centerRight, child: _dot(t.mine)),
          ],
        ),
      ),
    );
  }

  Widget _dot(Color c) => Container(
    width: 18,
    height: 10,
    decoration: BoxDecoration(
      color: c,
      borderRadius: BorderRadius.circular(5),
    ),
  );

  Widget _aiTag() => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
    decoration: BoxDecoration(
      color: _purple.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(5),
    ),
    child: Text(
      'AI',
      style: TextStyle(
        fontSize: 10,
        fontWeight: FontWeight.w700,
        color: _accentText(context),
      ),
    ),
  );
}
