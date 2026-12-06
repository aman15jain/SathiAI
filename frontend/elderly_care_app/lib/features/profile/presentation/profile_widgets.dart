import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/care_tokens.dart';
import '../../../shared/widgets/care/care_card.dart';
import '../../../shared/widgets/care/care_skeleton.dart';

/// The icon / tint pairs of the My Profile design (green, rose, blue, amber, violet). Colour is
/// decoration only here: every tile also has a text label.
class ProfileTone {
  const ProfileTone(this.foreground, this.background);

  final Color foreground;
  final Color background;

  static const green = ProfileTone(CareColors.primary, CareColors.primarySoft);
  static const rose = ProfileTone(CareColors.danger, CareColors.dangerSoft);
  static const blue = ProfileTone(CareColors.accentBlue, CareColors.accentBlueSoft);
  static const amber = ProfileTone(Color(0xFFB7791F), Color(0xFFFDF3E1));
  static const violet = ProfileTone(CareColors.accentViolet, CareColors.accentVioletSoft);
}

/// The round profile photo with a camera badge. Falls back to the name's first letter while
/// there is no photo (or it cannot be loaded). The whole circle is one button.
class ProfileAvatar extends StatelessWidget {
  const ProfileAvatar({
    super.key,
    required this.name,
    required this.photo,
    required this.busy,
    required this.semanticLabel,
    required this.onTap,
    this.size = 104,
  });

  final String name;
  final AsyncValue<Uint8List?> photo;

  /// An upload or removal is in progress.
  final bool busy;
  final String semanticLabel;
  final VoidCallback onTap;
  final double size;

  @override
  Widget build(BuildContext context) {
    final initial = name.trim().isEmpty ? '?' : name.trim().characters.first.toUpperCase();
    final fallback = Container(
      color: CareColors.primaryDark,
      alignment: Alignment.center,
      child: Text(
        initial,
        style: TextStyle(fontSize: size * 0.4, fontWeight: FontWeight.w800, color: Colors.white),
      ),
    );
    final bytes = photo.value;
    final face = bytes == null
        ? fallback
        : Image.memory(bytes, fit: BoxFit.cover, width: size, height: size, gaplessPlayback: true, errorBuilder: (_, _, _) => fallback);
    final loading = busy || (photo.isLoading && !photo.hasValue);
    const badge = 40.0;

    return Semantics(
      button: true,
      label: semanticLabel,
      excludeSemantics: true,
      child: SizedBox(
        width: size + 4,
        height: size + 4,
        child: Stack(
          children: [
            Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 4),
                boxShadow: CareShadows.tile,
              ),
              child: ClipOval(child: face),
            ),
            if (loading)
              SizedBox(
                width: size,
                height: size,
                child: const DecoratedBox(
                  decoration: BoxDecoration(shape: BoxShape.circle, color: Color(0x660B1F2A)),
                  child: Center(child: CircularProgressIndicator(color: Colors.white, strokeWidth: 3)),
                ),
              ),
            Positioned(
              right: 0,
              bottom: 0,
              child: Container(
                width: badge,
                height: badge,
                decoration: BoxDecoration(
                  color: CareColors.primaryDark,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 3),
                ),
                child: const Icon(Icons.photo_camera_outlined, color: Colors.white, size: 20),
              ),
            ),
            Positioned.fill(
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(customBorder: const CircleBorder(), onTap: busy ? null : onTap),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One statistic: icon, number, label. Each value loads on its own, so one slow or failed call
/// never blanks the others; a failed value shows "—" and retries on tap.
class ProfileStatTile extends StatelessWidget {
  const ProfileStatTile({
    super.key,
    required this.icon,
    required this.tone,
    required this.label,
    required this.value,
    required this.onTap,
    required this.onRetry,
    required this.retryLabel,
  });

  final IconData icon;
  final ProfileTone tone;
  final String label;
  final AsyncValue<String> value;
  final VoidCallback onTap;
  final VoidCallback onRetry;

  /// Read out (and shown) when the value could not be loaded.
  final String retryLabel;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    // A failed load keeps any previous value, and Riverpod's automatic retries keep the error
    // while they run. Don't present a stale number as current: show the retry state until a
    // load succeeds.
    final failed = value.hasError;
    final loading = !value.hasValue && !failed;
    final shown = failed ? '—' : (value.value ?? '');
    final radius = BorderRadius.circular(CareRadius.tile);

    return Semantics(
      button: true,
      label: failed ? '$label. $retryLabel' : (loading ? label : '$label: $shown'),
      excludeSemantics: true,
      child: Material(
        color: tone.background,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: const BorderSide(color: Colors.white, width: 2),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: failed ? onRetry : onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: CareSpacing.md, vertical: CareSpacing.lg),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(failed ? Icons.refresh : icon, size: 30, color: tone.foreground),
                const SizedBox(height: CareSpacing.sm),
                if (loading)
                  const CareSkeletonBlock(width: 48, height: 32, radius: 8)
                else
                  Text(
                    shown,
                    style: text.headlineSmall?.copyWith(fontWeight: FontWeight.w800, color: CareColors.textDark),
                  ),
                const SizedBox(height: CareSpacing.xs),
                Text(
                  label,
                  textAlign: TextAlign.center,
                  style: text.bodyMedium?.copyWith(color: CareColors.textMuted, height: 1.25),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A Quick Action / Preference card: soft icon tile, title, one-line explanation and a chevron
/// (or any [trailing] control). [vertical] stacks it for narrow columns, so large elder text
/// never gets squeezed into a sliver beside the icon.
class ProfileActionTile extends StatelessWidget {
  const ProfileActionTile({
    super.key,
    required this.icon,
    required this.tone,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.trailing,
    this.vertical = false,
  });

  final IconData icon;
  final ProfileTone tone;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;
  final Widget? trailing;
  final bool vertical;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final iconTile = Container(
      width: CareIconSize.featureBackdrop,
      height: CareIconSize.featureBackdrop,
      decoration: BoxDecoration(color: tone.background, borderRadius: BorderRadius.circular(18)),
      child: Icon(icon, size: CareIconSize.feature, color: tone.foreground),
    );
    final end = trailing ?? const Icon(Icons.chevron_right, color: CareColors.textMuted);
    final texts = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700, color: CareColors.textDark),
        ),
        const SizedBox(height: 2),
        Text(subtitle, style: text.bodyMedium?.copyWith(color: CareColors.textMuted, height: 1.3)),
      ],
    );

    return CareCard(
      onTap: onTap,
      padding: const EdgeInsets.all(14),
      child: vertical
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [iconTile, const Spacer(), end]),
                const SizedBox(height: CareSpacing.md),
                texts,
              ],
            )
          : Row(
              children: [
                iconTile,
                const SizedBox(width: 14),
                Expanded(child: texts),
                const SizedBox(width: CareSpacing.sm),
                end,
              ],
            ),
    );
  }
}

/// Lays [children] out in rows of [columns], every tile in a row the same height.
class ProfileGrid extends StatelessWidget {
  const ProfileGrid({super.key, required this.columns, required this.children, this.spacing = CareSpacing.md});

  final int columns;
  final List<Widget> children;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i += columns) {
      final cells = <Widget>[];
      for (var j = 0; j < columns; j++) {
        if (j > 0) cells.add(SizedBox(width: spacing));
        cells.add(Expanded(child: i + j < children.length ? children[i + j] : const SizedBox.shrink()));
      }
      if (rows.isNotEmpty) rows.add(SizedBox(height: spacing));
      rows.add(
        IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: cells),
        ),
      );
    }
    return Column(children: rows);
  }
}

/// A small rounded label ("Linked", a service type).
class ProfilePill extends StatelessWidget {
  const ProfilePill({super.key, required this.label, this.tone = ProfileTone.green});

  final String label;
  final ProfileTone tone;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
    decoration: BoxDecoration(color: tone.background, borderRadius: BorderRadius.circular(CareRadius.pill)),
    child: Text(
      label,
      style: Theme.of(context).textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w700, color: CareColors.primaryDark),
    ),
  );
}

/// A plain message card for an empty list or a section that could not load.
class ProfileMessageCard extends StatelessWidget {
  const ProfileMessageCard({super.key, required this.icon, required this.message, this.actionLabel, this.onAction});

  final IconData icon;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return CareCard(
      child: Row(
        children: [
          Icon(icon, size: 32, color: CareColors.primary),
          const SizedBox(width: 14),
          Expanded(
            child: Text(message, style: text.bodyMedium?.copyWith(color: CareColors.textMuted, height: 1.4)),
          ),
          if (actionLabel != null && onAction != null) ...[const SizedBox(width: CareSpacing.sm), TextButton(onPressed: onAction, child: Text(actionLabel!))],
        ],
      ),
    );
  }
}

/// Placeholder card while a section loads.
class ProfileCardSkeleton extends StatelessWidget {
  const ProfileCardSkeleton({super.key});

  @override
  Widget build(BuildContext context) => const CareCard(
    child: CareSkeleton(
      child: Row(
        children: [
          CareSkeletonBlock(width: 64, height: 64, radius: 18),
          SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CareSkeletonBlock(width: 160, height: 18),
                SizedBox(height: CareSpacing.sm),
                CareSkeletonBlock(width: 110, height: 14),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

/// "Need help?" banner. The button opens the app's real help options (see ProfileScreen).
class ProfileHelpBanner extends StatelessWidget {
  const ProfileHelpBanner({super.key, required this.title, required this.subtitle, required this.actionLabel, required this.onAction});

  final String title;
  final String subtitle;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final icon = Container(
      width: 64,
      height: 64,
      decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle, boxShadow: CareShadows.tile),
      child: const Icon(Icons.support_agent, size: 36, color: CareColors.primaryDark),
    );
    final copy = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          header: true,
          child: Text(
            title,
            style: text.titleLarge?.copyWith(fontWeight: FontWeight.w800, color: CareColors.textDark),
          ),
        ),
        const SizedBox(height: CareSpacing.xs),
        Text(subtitle, style: text.bodyMedium?.copyWith(color: CareColors.textMuted, height: 1.35)),
      ],
    );
    final button = FilledButton.icon(
      onPressed: onAction,
      icon: const Icon(Icons.arrow_forward),
      iconAlignment: IconAlignment.end,
      label: Text(actionLabel),
      style: FilledButton.styleFrom(
        backgroundColor: CareColors.primaryDark,
        foregroundColor: Colors.white,
        minimumSize: const Size(0, CareSizes.buttonHeight),
        padding: const EdgeInsets.symmetric(horizontal: 22),
        shape: const StadiumBorder(),
      ),
    );

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(CareRadius.card),
        gradient: const LinearGradient(colors: [CareColors.primarySoft, Color(0xFFF4FAF6)]),
        border: Border.all(color: Colors.white, width: 2),
      ),
      child: LayoutBuilder(
        builder: (context, c) => c.maxWidth >= 520
            ? Row(
                children: [
                  icon,
                  const SizedBox(width: 14),
                  Expanded(child: copy),
                  const SizedBox(width: CareSpacing.md),
                  button,
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      icon,
                      const SizedBox(width: 14),
                      Expanded(child: copy),
                    ],
                  ),
                  const SizedBox(height: 14),
                  button,
                ],
              ),
      ),
    );
  }
}
