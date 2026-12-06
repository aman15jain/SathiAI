import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/theme/care_tokens.dart';
import '../data/find_caregivers_repository.dart';
import '../domain/find_caregivers_models.dart';

const findCareServices = <({String? type, String label})>[
  (type: null, label: 'All'),
  (type: 'NURSING', label: 'Nursing'),
  (type: 'ELDER_CARE', label: 'Elder Care'),
  (type: 'PHYSIOTHERAPY', label: 'Physiotherapy'),
  (type: 'COMPANION', label: 'Companion'),
];

String serviceName(String type) => switch (type) {
  'NURSING' => 'Nursing Care',
  'ELDER_CARE' => 'Elder Care',
  'PHYSIOTHERAPY' => 'Physiotherapy',
  'COMPANION' => 'Companion Care',
  _ => 'Care',
};

/// The professional's photo (or initials), rounded, with the green verified tick.
class ProAvatar extends ConsumerWidget {
  const ProAvatar({super.key, required this.id, required this.name, this.photoVersion, this.verified = false, this.size = 96, this.radius = 20});

  final String id;
  final String name;
  final String? photoVersion;
  final bool verified;
  final double size;
  final double radius;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final photo = ref.watch(professionalPhotoProvider((id: id, version: photoVersion))).value;
    final initials = name.trim().split(RegExp(r'\s+')).take(2).map((w) => w.isEmpty ? '' : w[0].toUpperCase()).join();
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(radius),
            child: Container(
              width: size,
              height: size,
              color: CareColors.primarySoft,
              alignment: Alignment.center,
              child: photo != null
                  ? Image.memory(photo, width: size, height: size, fit: BoxFit.cover, gaplessPlayback: true)
                  : Text(initials, style: TextStyle(fontSize: size * 0.32, fontWeight: FontWeight.w800, color: CareColors.primaryDark)),
            ),
          ),
          if (verified)
            Positioned(
              right: -4,
              bottom: -4,
              child: Semantics(
                label: 'Verified',
                child: Container(
                  padding: const EdgeInsets.all(2),
                  decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                  child: Icon(Icons.check_circle, color: CareColors.primary, size: size * 0.26),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// ★ 4.8 (120 reviews), or "New" when there are no reviews yet.
class RatingLine extends StatelessWidget {
  const RatingLine({super.key, required this.rating, this.size = 16});
  final Rating rating;
  final double size;

  @override
  Widget build(BuildContext context) {
    final avg = rating.average;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.star_rounded, color: CareColors.accentAmber, size: size + 4),
        const SizedBox(width: 4),
        Text(avg == null ? 'New' : avg.toStringAsFixed(1), style: TextStyle(fontSize: size, fontWeight: FontWeight.w700, color: CareColors.textDark)),
        if (rating.count > 0) Text(' (${rating.count} review${rating.count == 1 ? '' : 's'})', style: TextStyle(fontSize: size - 1, color: CareColors.textMuted)),
      ],
    );
  }
}

/// The heart: saves/unsaves a professional and refreshes the lists that show it.
class FavoriteButton extends ConsumerStatefulWidget {
  const FavoriteButton({super.key, required this.professional, this.onChanged, this.filled = false});
  final Professional professional;
  final VoidCallback? onChanged;

  /// White circular backdrop (for use over a photo).
  final bool filled;

  @override
  ConsumerState<FavoriteButton> createState() => _FavoriteButtonState();
}

class _FavoriteButtonState extends ConsumerState<FavoriteButton> {
  late bool _on = widget.professional.isFavorite;
  bool _busy = false;

  @override
  void didUpdateWidget(covariant FavoriteButton old) {
    super.didUpdateWidget(old);
    if (!_busy) _on = widget.professional.isFavorite;
  }

  Future<void> _toggle() async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _busy = true;
      _on = !_on;
    });
    try {
      await ref.read(findCaregiversRepositoryProvider).setFavorite(widget.professional.id, _on);
      messenger.showSnackBar(SnackBar(content: Text(_on ? 'Saved ${widget.professional.fullName}' : 'Removed from saved')));
      ref.invalidate(caregiverSearchProvider);
      ref.invalidate(professionalDetailProvider(widget.professional.id));
      widget.onChanged?.call();
    } catch (e) {
      if (mounted) setState(() => _on = !_on);
      messenger.showSnackBar(SnackBar(content: Text(AppFailure.fromError(e).message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final button = IconButton(
      tooltip: _on ? 'Remove from saved' : 'Save caregiver',
      onPressed: _busy ? null : _toggle,
      icon: Icon(_on ? Icons.favorite : Icons.favorite_border, color: CareColors.danger, size: 28),
    );
    if (!widget.filled) return button;
    return DecoratedBox(decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle, boxShadow: CareShadows.tile), child: button);
  }
}

/// A soft grey tag ("Medication Support").
class SkillTag extends StatelessWidget {
  const SkillTag(this.label, {super.key, this.icon});
  final String label;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    decoration: BoxDecoration(color: CareColors.neutralSoft, borderRadius: BorderRadius.circular(CareRadius.pill)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[Icon(icon, size: 18, color: CareColors.primaryDark), const SizedBox(width: 6)],
        Flexible(child: Text(label, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: CareColors.textDark))),
      ],
    ),
  );
}
