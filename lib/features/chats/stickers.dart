import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:web/web.dart' as web;

import '../../platform/web_files.dart';
import '../../theme/app_theme.dart';

const _purple = AppColors.primary;

/// The 17 built-in SchatzApp stickers, stored as `asset:schatz_NN`.
List<String> builtInStickers() => [
  for (var i = 1; i <= 17; i++) 'asset:schatz_${i.toString().padLeft(2, '0')}',
];

class StickerStore {
  StickerStore._();
  static final instance = StickerStore._();
  SupabaseClient get _sb => Supabase.instance.client;
  String? get _uid => _sb.auth.currentUser?.id;

  static const maxCustom = 30;

  /// The user's saved stickers (table user_stickers).
  Future<List<({String id, String url})>> mine() async {
    try {
      final rows = await _sb
          .from('user_stickers')
          .select('id, url')
          .eq('user_id', _uid as Object)
          .order('created_at', ascending: false);
      return [
        for (final r in rows as List)
          (id: '${r['id']}', url: '${r['url']}'),
      ];
    } catch (_) {
      return const [];
    }
  }

  /// Saves a custom sticker. The server rejects the 31st; its message is shown.
  Future<String?> save(String url) async {
    try {
      await _sb.from('user_stickers').insert({'user_id': _uid, 'url': url});
      return null;
    } on PostgrestException catch (e) {
      return e.message;
    } catch (_) {
      return 'Could not save this sticker';
    }
  }

  Future<void> remove(String id) async {
    await _sb.from('user_stickers').delete().eq('id', id);
  }

  /// Uploads a 512x512 PNG sticker to the chat-media bucket, under a
  /// per-user stickers folder.
  Future<String> upload(Uint8List png) async {
    final path = 'stickers/$_uid/${DateTime.now().millisecondsSinceEpoch}.png';
    final bucket = _sb.storage.from('chat-media');
    await bucket.uploadBinary(
      path,
      png,
      fileOptions: const FileOptions(upsert: true, contentType: 'image/png'),
    );
    return bucket.getPublicUrl(path);
  }
}

/// Turns any picked image into a 512x512 transparent PNG (centered).
Future<Uint8List?> stickerFromImage(Uint8List bytes, String mime) async {
  final blob = bytesToBlob(bytes, mime);
  final url = web.URL.createObjectURL(blob);
  final img = web.HTMLImageElement();
  final loaded = Completer<bool>();
  img.onload = ((web.Event _) => loaded.complete(true)).toJS;
  img.onerror = ((web.Event _) => loaded.complete(false)).toJS;
  img.src = url;
  final ok = await loaded.future;
  web.URL.revokeObjectURL(url);
  if (!ok) return null;
  final canvas = web.HTMLCanvasElement()
    ..width = 512
    ..height = 512;
  final ctx = canvas.context2D;
  ctx.clearRect(0, 0, 512, 512);
  final iw = img.naturalWidth, ih = img.naturalHeight;
  final scale = 512 / (iw > ih ? iw : ih);
  final w = (iw * scale);
  final h = (ih * scale);
  ctx.drawImage(
    img,
    (512 - w) / 2,
    (512 - h) / 2,
    w,
    h,
  );
  final out = Completer<web.Blob?>();
  canvas.toBlob(((web.Blob? b) => out.complete(b)).toJS, 'image/png');
  final pngBlob = await out.future;
  if (pngBlob == null) return null;
  return await blobToBytes(pngBlob);
}

/// Opens the sticker picker. Calls [onSend] with a media_url to send
/// ('asset:schatz_NN' or a public URL).
Future<void> showStickerPicker(
  BuildContext context, {
  required ValueChanged<String> onSend,
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (_) => _StickerSheet(onSend: onSend),
  );
}

class _StickerSheet extends StatefulWidget {
  const _StickerSheet({required this.onSend});
  final ValueChanged<String> onSend;

  @override
  State<_StickerSheet> createState() => _StickerSheetState();
}

class _StickerSheetState extends State<_StickerSheet> {
  int _tab = 0; // 0 SchatzApp, 1 My stickers
  List<({String id, String url})> _mine = const [];
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _loadMine();
  }

  Future<void> _loadMine() async {
    final m = await StickerStore.instance.mine();
    if (mounted) setState(() => _mine = m);
  }

  void _toast(String m) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        backgroundColor: _purple,
        content: Text(m, style: const TextStyle(color: Colors.white)),
      ),
    );

  Future<void> _create() async {
    final picked = await pickFiles(accept: 'image/*');
    if (picked.isEmpty) return;
    setState(() => _busy = true);
    try {
      final png = await stickerFromImage(picked.first.bytes, picked.first.mime);
      if (png == null) {
        _toast('Could not read that image');
        return;
      }
      final url = await StickerStore.instance.upload(png);
      if (!mounted) return;
      final choice = await showDialog<String>(
        context: context,
        builder: (_) => AlertDialog(
          content: Image.network(url, width: 150, height: 150),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, 'save'),
              child: const Text('Save'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, 'send'),
              child: const Text('Send'),
            ),
          ],
        ),
      );
      if (choice == 'save') {
        final err = await StickerStore.instance.save(url);
        if (err != null) {
          _toast(err);
        } else {
          await _loadMine();
          _toast('Sticker saved');
        }
      } else if (choice == 'send') {
        widget.onSend(url);
        if (mounted) Navigator.pop(context);
      }
    } catch (_) {
      _toast('Could not create the sticker');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SizedBox(
        height: 420,
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.border,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                const SizedBox(width: 8),
                _tabChip('SchatzApp', 0),
                _tabChip('My stickers', 1),
                const Spacer(),
                IconButton(
                  tooltip: 'Create a sticker',
                  onPressed: _busy ? null : _create,
                  icon: const Icon(Icons.add_circle_outline, color: _purple),
                ),
                const SizedBox(width: 8),
              ],
            ),
            const Divider(height: 1),
            Expanded(
              child: _busy
                  ? const Center(child: CircularProgressIndicator())
                  : _tab == 0
                  ? _grid(builtInStickers().map((u) => (id: '', url: u)).toList())
                  : _mine.isEmpty
                  ? const Center(
                      child: Text(
                        'No stickers yet. Tap + to create one.',
                        style: TextStyle(color: AppColors.meta),
                      ),
                    )
                  : _grid(_mine, canRemove: true),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tabChip(String label, int i) {
    final on = _tab == i;
    return Padding(
      padding: const EdgeInsets.all(6),
      child: InkWell(
        onTap: () => setState(() => _tab = i),
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: on ? _purple : const Color(0xFFF1EBFA),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: on ? Colors.white : AppColors.body,
            ),
          ),
        ),
      ),
    );
  }

  Widget _grid(
    List<({String id, String url})> items, {
    bool canRemove = false,
  }) {
    return GridView.builder(
      padding: const EdgeInsets.all(12),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 4,
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
      ),
      itemCount: items.length,
      itemBuilder: (_, i) {
        final it = items[i];
        return GestureDetector(
          onTap: () {
            widget.onSend(it.url);
            Navigator.pop(context);
          },
          onLongPress: canRemove
              ? () async {
                  await StickerStore.instance.remove(it.id);
                  await _loadMine();
                }
              : null,
          child: it.url.startsWith('asset:')
              ? Image.asset('assets/stickers/${it.url.substring(6)}.webp')
              : Image.network(it.url),
        );
      },
    );
  }
}
