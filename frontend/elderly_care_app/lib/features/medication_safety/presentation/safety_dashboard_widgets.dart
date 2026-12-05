import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/theme/care_tokens.dart';
import '../../../shared/widgets/care/care_pill.dart';
import '../../../shared/widgets/care/care_states.dart';
import '../application/medication_safety_providers.dart';
import '../domain/medication_safety_models.dart';
import 'safety_widgets.dart';

/// Medicine safety errors: offline is said plainly, and nothing older is shown in its place —
/// a safety result must never look current when it isn't.
String safetyErrorMessage(Object error) => AppFailure.isNetworkError(error)
    ? "You're offline, so medicine safety can't be checked right now. Nothing older is shown, to avoid out-of-date information."
    : AppFailure.fromError(error).message;

String lastCheckedText(DateTime? at) =>
    at == null ? 'Not checked yet' : 'Last safety check: ${DateFormat('d MMM, h:mm a').format(at)}';

/// Counts of open concerns per category, as compact pills (most serious categories first).
class ConcernCategoryChips extends StatelessWidget {
  const ConcernCategoryChips({super.key, required this.concerns});
  final List<MedicationConcern> concerns;

  @override
  Widget build(BuildContext context) {
    final counts = <ConcernCategory, ({int n, ConcernSeverity worst})>{};
    for (final c in concerns) {
      final prev = counts[c.category];
      final worst = prev == null || c.severity.index > prev.worst.index ? c.severity : prev.worst;
      counts[c.category] = (n: (prev?.n ?? 0) + 1, worst: worst);
    }
    if (counts.isEmpty) return const SizedBox.shrink();
    final ordered = counts.entries.toList()..sort((a, b) => b.value.worst.index.compareTo(a.value.worst.index));
    return Wrap(
      spacing: CareSpacing.sm,
      runSpacing: CareSpacing.sm,
      children: [
        for (final e in ordered)
          CareStatusPill(
            label: '${e.key.label}: ${e.value.n}',
            foreground: severityStyle(e.value.worst).fg,
            background: severityStyle(e.value.worst).bg,
          ),
      ],
    );
  }
}

/// The at-a-glance safety card on the elder home and the caregiver dashboard.
class MedicineSafetySummaryCard extends ConsumerWidget {
  const MedicineSafetySummaryCard({super.key, required this.elderId, required this.onOpen});

  /// null = the signed-in elder.
  final String? elderId;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summary = ref.watch(safetySummaryProvider(elderId));
    final text = Theme.of(context).textTheme;
    return Card(
      margin: EdgeInsets.zero,
      child: InkWell(
        borderRadius: BorderRadius.circular(CareRadius.card),
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.all(CareSpacing.lg + 2),
          child: summary.when(
            skipLoadingOnRefresh: false,
            loading: () => const CareInlineLoading(),
            error: (e, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Medicine safety', style: text.titleLarge),
                const SizedBox(height: CareSpacing.xs),
                Text(safetyErrorMessage(e), style: text.bodyMedium),
                TextButton.icon(onPressed: () => ref.invalidate(safetySummaryProvider(elderId)), icon: const Icon(Icons.refresh), label: const Text('Try again')),
              ],
            ),
            data: (s) {
              final review = s.openConcerns.where((c) => c.requiresProfessionalReview).length;
              final style = statusStyle(s.status);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      CareIconTile(icon: style.icon, color: style.fg, background: style.bg),
                      const SizedBox(width: CareSpacing.md),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Medicine safety', style: text.bodyMedium),
                            Text(s.status.label, style: text.titleMedium?.copyWith(color: style.fg, fontWeight: FontWeight.w700)),
                          ],
                        ),
                      ),
                      const Icon(Icons.chevron_right, size: 30, color: CareColors.textMuted),
                    ],
                  ),
                  const SizedBox(height: CareSpacing.sm),
                  Text(
                    review == 0
                        ? 'No concerns need professional review right now.'
                        : '$review concern${review == 1 ? ' needs' : 's need'} review by a doctor or pharmacist.',
                    style: text.bodyLarge,
                  ),
                  if (s.openConcerns.isNotEmpty) ...[const SizedBox(height: CareSpacing.sm), ConcernCategoryChips(concerns: s.openConcerns)],
                  const SizedBox(height: CareSpacing.sm),
                  Text(lastCheckedText(s.lastCheckedAt), style: text.bodySmall),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Full concern details with the evidence the deterministic rule recorded.
Future<void> showConcernDetails(BuildContext context, MedicationConcern concern) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) {
      final text = Theme.of(context).textTheme;
      final style = severityStyle(concern.severity);
      final evidence = _evidenceRows(concern.evidence);
      return SafeArea(
        child: DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.7,
          maxChildSize: 0.95,
          builder: (context, controller) => ListView(
            controller: controller,
            padding: const EdgeInsets.fromLTRB(CareSpacing.screenH, 0, CareSpacing.screenH, CareSpacing.xl),
            children: [
              Wrap(
                spacing: CareSpacing.sm,
                runSpacing: CareSpacing.xs,
                children: [
                  CareStatusPill(label: severityLabel(concern.severity), foreground: style.fg, background: style.bg),
                  CareStatusPill(label: concern.category.label, foreground: CareColors.neutral, background: CareColors.neutralSoft),
                ],
              ),
              const SizedBox(height: CareSpacing.md),
              Text(concern.title, style: text.titleLarge),
              const SizedBox(height: CareSpacing.sm),
              Text(concern.detail, style: text.bodyLarge),
              const SizedBox(height: CareSpacing.lg),
              Text('Why this was flagged', style: text.titleMedium),
              const SizedBox(height: CareSpacing.xs),
              if (evidence.isEmpty)
                Text('Found by an automatic rule-based check of the recorded medicines.', style: text.bodyMedium)
              else
                for (final (label, value) in evidence)
                  Padding(
                    padding: const EdgeInsets.only(bottom: CareSpacing.xs),
                    child: Text('$label: $value', style: text.bodyMedium),
                  ),
              CitationLines(citations: concern.citations),
              const SizedBox(height: CareSpacing.md),
              Text('Last detected ${DateFormat('d MMM, h:mm a').format(concern.lastDetectedAt)}', style: text.bodySmall),
              const SizedBox(height: CareSpacing.sm),
              Text(
                concern.requiresProfessionalReview
                    ? 'This needs review by a doctor or pharmacist. Do not stop or change any medicine without their advice.'
                    : 'Adding the missing details lets more checks run.',
                style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// Human-readable evidence rows. Internal ids and bookkeeping keys are left out.
List<(String, String)> _evidenceRows(Map<String, dynamic> evidence) {
  const labels = {
    'rule': 'Check',
    'ingredient': 'Ingredient',
    'missing': 'Not recorded',
    'scheduledPerDay': 'Scheduled times a day',
    'prescribedPerDay': 'Prescribed times a day',
    'recorded': 'Recorded',
    'prescribed': 'Prescribed',
    'plannedUnitsPerDay': 'Planned units a day',
    'maxUnitsPerDay': 'Prescribed daily maximum',
    'confirmedUnits': 'Confirmed units (24 h)',
    'confirmedTotal': 'Confirmed amount (24 h)',
    'plannedTotal': 'Planned amount a day',
    'limit': 'Verified daily limit',
    'unit': 'Unit',
    'population': 'Applies to',
    'missedCount': 'Missed doses',
    'missedInARow': 'Missed in a row',
    'windowDays': 'Days looked at',
    'minutesApart': 'Minutes apart',
    'severity': 'Severity',
    'allergy': 'Recorded allergy',
    'matched': 'Matched',
    'symptoms': 'Symptoms',
    'redFlags': 'Emergency signs',
  };
  final rows = <(String, String)>[];
  for (final entry in evidence.entries) {
    final label = labels[entry.key];
    if (label == null) continue;
    final value = entry.value;
    final shown = switch (value) {
      List l when l.isEmpty => null,
      List l => l.map((e) => e is Map ? (e['name'] ?? e.toString()) : e.toString()).join(', '),
      String v => entry.key == 'rule' ? v.replaceAll('_', ' ').toLowerCase() : v,
      null => null,
      _ => value.toString(),
    };
    if (shown != null && shown.isNotEmpty) rows.add((label, shown));
  }
  final meds = evidence['medicines'];
  if (meds is List && meds.isNotEmpty) rows.add(('Medicines', meds.map((m) => m is Map ? m['name'] : m).join(', ')));
  return rows;
}
