import 'package:material_ui/material_ui.dart';

import '../../data/live/ai_companion_repo.dart';
import '../../theme/app_theme.dart';

/// The companion's picture: own picture, else the default avatars (by gender,
/// age, region, pair for best friends), falling back through each and finally
/// to a purple circle with the first letter.
class CompanionAvatar extends StatefulWidget {
  const CompanionAvatar({super.key, required this.companion, required this.size});
  final AiCompanion companion;
  final double size;

  @override
  State<CompanionAvatar> createState() => _CompanionAvatarState();
}

class _CompanionAvatarState extends State<CompanionAvatar> {
  List<String> _urls = const [];
  int _i = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(CompanionAvatar old) {
    super.didUpdateWidget(old);
    if (old.companion.avatarPath != widget.companion.avatarPath ||
        old.companion.chatTheme != widget.companion.chatTheme ||
        old.companion.region != widget.companion.region) {
      _i = 0;
      _load();
    }
  }

  Future<void> _load() async {
    final urls = await AiCompanionRepo.instance.avatarCandidates(widget.companion);
    if (mounted) setState(() => _urls = urls);
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    final showFallback = _urls.isEmpty || _i >= _urls.length;
    return Container(
      width: size,
      height: size,
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFB991F5), Color(0xFF7B3FE4)],
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (showFallback)
            Center(
              child: Text(
                widget.companion.name.isNotEmpty
                    ? widget.companion.name[0].toUpperCase()
                    : 'A',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: size * 0.42,
                  fontWeight: FontWeight.w700,
                ),
              ),
            )
          else
            Image.network(
              _urls[_i],
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) setState(() => _i++);
                });
                return const SizedBox.shrink();
              },
            ),
          Positioned(
            right: 0,
            bottom: 0,
            child: Container(
              padding: EdgeInsets.all(size * 0.04),
              decoration: const BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
              ),
              child: Icon(
                widget.companion.isPartner ? Icons.favorite : Icons.people,
                size: size * 0.22,
                color: AppColors.primary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
