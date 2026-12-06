import 'package:material_ui/material_ui.dart';

import '../../../core/theme/care_tokens.dart';
import '../../../shared/widgets/care/care_pill.dart';
import '../domain/medication_safety_models.dart';

/// "What could not be fully checked", as something to look at rather than read: a progress bar of
/// how many safety checks ran, then one tappable row per check that could not run completely.
/// Opening a row lists the affected medicines, each with small chips for what is missing.
class SafetyCoverageSection extends StatelessWidget {
  const SafetyCoverageSection({super.key, required this.coverage});

  final List<CheckCoverage> coverage;

  static bool needsAttention(CheckCoverage c) => c.incomplete || c.status == 'LIMITED';

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final open = coverage.where(needsAttention).toList();
    if (open.isEmpty) return const SizedBox.shrink();
    final done = coverage.where((c) => c.status == 'PERFORMED').length;
    final total = coverage.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('What could not be fully checked', style: text.titleLarge),
        const SizedBox(height: CareSpacing.sm),
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(CareSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('$done of $total checks done', style: text.titleMedium),
                const SizedBox(height: CareSpacing.sm),
                ClipRRect(
                  borderRadius: BorderRadius.circular(CareRadius.pill),
                  child: LinearProgressIndicator(
                    value: total == 0 ? 0 : done / total,
                    minHeight: 10,
                    backgroundColor: CareColors.primarySoft,
                    color: CareColors.primary,
                  ),
                ),
                const SizedBox(height: CareSpacing.xs),
                Text('Tap a check to see what is missing.', style: text.bodySmall),
              ],
            ),
          ),
        ),
        const SizedBox(height: CareSpacing.sm),
        for (final c in open) _CheckTile(check: c),
      ],
    );
  }
}

class _Look {
  const _Look(this.label, this.icon, this.fg, this.bg);
  final String label;
  final IconData icon;
  final Color fg;
  final Color bg;
}

_Look _lookFor(CheckCoverage c) => switch (c.status) {
  'NOT_PERFORMED' => const _Look('Not checked', Icons.block, CareColors.danger, CareColors.dangerSoft),
  'PARTIAL' => const _Look('Partly checked', Icons.timelapse, CareColors.warning, CareColors.warningSoft),
  _ => const _Look('Limited', Icons.info_outline, CareColors.neutral, CareColors.neutralSoft),
};

class _CheckTile extends StatelessWidget {
  const _CheckTile({required this.check});
  final CheckCoverage check;

  @override
  Widget build(BuildContext context) {
    final look = _lookFor(check);
    final text = Theme.of(context).textTheme;
    final parsed = [for (final n in check.notes) parseCoverageNote(n)];
    final medicines = parsed.where((p) => p.medicine != null).length;
    return Card(
      margin: const EdgeInsets.only(bottom: CareSpacing.sm),
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        shape: const Border(),
        collapsedShape: const Border(),
        leading: CircleAvatar(backgroundColor: look.bg, child: Icon(look.icon, color: look.fg)),
        title: Text(check.label, style: text.titleSmall),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: CareSpacing.xs),
          child: Wrap(
            spacing: CareSpacing.sm,
            runSpacing: CareSpacing.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              CareStatusPill(label: look.label, foreground: look.fg, background: look.bg),
              if (medicines > 0) Text(medicines == 1 ? '1 medicine' : '$medicines medicines', style: text.bodySmall),
            ],
          ),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(CareSpacing.lg, 0, CareSpacing.lg, CareSpacing.md),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [for (final p in parsed) _NoteView(note: p)],
      ),
    );
  }
}

class _NoteView extends StatelessWidget {
  const _NoteView({required this.note});
  final CoverageNote note;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final medicine = note.medicine;
    if (medicine == null || note.missing.isEmpty) {
      return Padding(padding: const EdgeInsets.only(bottom: CareSpacing.sm), child: Text(note.raw, style: text.bodyMedium));
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: CareSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(medicine, style: text.titleSmall),
          const SizedBox(height: CareSpacing.xs),
          Wrap(
            spacing: CareSpacing.xs,
            runSpacing: CareSpacing.xs,
            children: [
              for (final item in note.missing)
                Chip(
                  avatar: const Icon(Icons.add_circle_outline, size: 18, color: CareColors.warning),
                  label: Text(item),
                  visualDensity: VisualDensity.compact,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A backend coverage note, split into a medicine and the items missing for it when it has the
/// shape "Vicks: composition (active ingredients), prescription details not recorded."
/// Anything else is kept as plain text, so no wording is ever lost.
class CoverageNote {
  const CoverageNote(this.raw, {this.medicine, this.missing = const []});
  final String raw;
  final String? medicine;
  final List<String> missing;
}

CoverageNote parseCoverageNote(String raw) {
  final colon = raw.indexOf(': ');
  if (colon <= 0 || colon > 40) return CoverageNote(raw);
  final name = raw.substring(0, colon).trim();
  // "Not checked (composition not recorded): A, B" is a sentence, not a medicine name.
  if (name.contains('(') || name.contains(',')) return CoverageNote(raw);
  var rest = raw.substring(colon + 2).trim();
  const tail = ' not recorded.';
  if (!rest.endsWith(tail)) return CoverageNote(raw);
  rest = rest.substring(0, rest.length - tail.length);
  final items = <String>[];
  var depth = 0;
  var start = 0;
  for (var i = 0; i < rest.length; i++) {
    final ch = rest[i];
    if (ch == '(') depth++;
    if (ch == ')') depth--;
    if (ch == ',' && depth == 0) {
      items.add(rest.substring(start, i).trim());
      start = i + 1;
    }
  }
  items.add(rest.substring(start).trim());
  final missing = items.where((e) => e.isNotEmpty).toList();
  return missing.isEmpty ? CoverageNote(raw) : CoverageNote(raw, medicine: name, missing: missing);
}
