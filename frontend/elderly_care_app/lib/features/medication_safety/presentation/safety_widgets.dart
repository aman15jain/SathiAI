import 'package:material_ui/material_ui.dart';

import '../../../core/theme/care_tokens.dart';
import '../../../shared/widgets/care/care_pill.dart';
import '../domain/medication_safety_models.dart';

({Color fg, Color bg, IconData icon}) statusStyle(SafetyStatus s) => switch (s) {
  SafetyStatus.urgent => (fg: CareColors.danger, bg: CareColors.dangerSoft, icon: Icons.report_outlined),
  SafetyStatus.concernsFound => (fg: CareColors.warning, bg: CareColors.warningSoft, icon: Icons.warning_amber_rounded),
  SafetyStatus.incomplete => (fg: CareColors.info, bg: CareColors.infoSoft, icon: Icons.help_outline),
  // Deliberately not a green tick: "no issues found" is not the same as "safe".
  SafetyStatus.noIssuesDetected => (fg: CareColors.primaryDark, bg: CareColors.primarySoft, icon: Icons.fact_check_outlined),
};

({Color fg, Color bg}) severityStyle(ConcernSeverity s) => switch (s) {
  ConcernSeverity.urgent => (fg: CareColors.danger, bg: CareColors.dangerSoft),
  ConcernSeverity.warning => (fg: CareColors.warning, bg: CareColors.warningSoft),
  ConcernSeverity.info => (fg: CareColors.info, bg: CareColors.infoSoft),
};

String severityLabel(ConcernSeverity s) => switch (s) {
  ConcernSeverity.urgent => 'Urgent escalation required',
  ConcernSeverity.warning => 'Professional review required',
  ConcernSeverity.info => 'Missing information',
};

/// The overall result. The caveat is always shown — the app can never confirm a medicine is safe.
class SafetyStatusCard extends StatelessWidget {
  const SafetyStatusCard({super.key, required this.status, required this.caveat, this.subtitle});

  final SafetyStatus status;
  final String caveat;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final style = statusStyle(status);
    final text = Theme.of(context).textTheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(CareSpacing.lg + 2),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CareIconTile(icon: style.icon, color: style.fg, background: style.bg),
                const SizedBox(width: CareSpacing.md),
                Expanded(child: Text(status.label, style: text.titleMedium?.copyWith(color: style.fg, fontWeight: FontWeight.w700))),
              ],
            ),
            if (subtitle != null) ...[const SizedBox(height: CareSpacing.sm), Text(subtitle!, style: text.bodyMedium)],
            const SizedBox(height: CareSpacing.sm),
            Text(caveat, style: text.bodySmall),
          ],
        ),
      ),
    );
  }
}

class CitationLines extends StatelessWidget {
  const CitationLines({super.key, required this.citations});
  final List<SourceCitation> citations;

  @override
  Widget build(BuildContext context) {
    if (citations.isEmpty) return const SizedBox.shrink();
    final style = Theme.of(context).textTheme.bodySmall;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final c in citations)
          Padding(
            padding: const EdgeInsets.only(top: CareSpacing.xs),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(c.verified ? Icons.menu_book_outlined : Icons.info_outline, size: 16, color: CareColors.textMuted),
                const SizedBox(width: 6),
                Expanded(child: Text('Source: ${c.label}${c.verified ? ' · verified' : ' · not clinically verified'}', style: style)),
              ],
            ),
          ),
      ],
    );
  }
}

/// What the elder actually said or typed when reporting a side effect (their own words), or null.
/// The backend stores it in the detail as: Reported (voice): "I feel dizzy". (advice follows)
String? reportedWords(MedicationConcern c) {
  if (c.type != 'SIDE_EFFECT_REPORTED') return null;
  const marker = ': "';
  final start = c.detail.indexOf(marker);
  if (start < 0) return null;
  final from = start + marker.length;
  final end = c.detail.indexOf('". ', from);
  final words = (end < 0 ? c.detail.substring(from).replaceAll(RegExp(r'"$'), '') : c.detail.substring(from, end)).trim();
  return words.isEmpty ? null : words;
}

/// One short line for a concern that needs professional review, e.g. "6 doses of Vicks missed in
/// the past 7 days" or "Side effect reported". Everything else is in the details sheet.
String concernSummary(MedicationConcern c) {
  switch (c.type) {
    case 'REPEATED_MISSED_DOSES':
      final count = c.evidence['missedCount'];
      final days = c.evidence['windowDays'];
      final name = c.title.contains(' of ') ? c.title.split(' of ').last : 'a medicine';
      if (count is int && days is int) {
        return '$count ${count == 1 ? 'dose' : 'doses'} of $name missed in the past $days days';
      }
      return c.title;
    case 'SIDE_EFFECT_REPORTED':
      return 'Side effect reported';
    case 'EMERGENCY_SYMPTOMS_REPORTED':
      return 'Emergency symptoms reported';
    default:
      return c.title;
  }
}

class ConcernCard extends StatelessWidget {
  const ConcernCard({super.key, required this.concern, this.onAcknowledge, this.onResolve, this.onTap});

  final MedicationConcern concern;
  final VoidCallback? onAcknowledge;
  final VoidCallback? onResolve;

  /// Opens the full details (with supporting evidence).
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final style = severityStyle(concern.severity);
    final text = Theme.of(context).textTheme;
    return Card(
      margin: const EdgeInsets.only(bottom: CareSpacing.md),
      child: InkWell(
        borderRadius: BorderRadius.circular(CareRadius.card),
        onTap: onTap,
        child: Padding(
        padding: const EdgeInsets.all(CareSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: CareSpacing.sm,
              runSpacing: CareSpacing.xs,
              children: [
                CareStatusPill(label: severityLabel(concern.severity), foreground: style.fg, background: style.bg),
                if (concern.category != ConcernCategory.missingInformation)
                  CareStatusPill(label: concern.category.label, foreground: CareColors.neutral, background: CareColors.neutralSoft),
                if (concern.status == ConcernStatus.acknowledged)
                  const CareStatusPill(label: 'Seen', foreground: CareColors.neutral, background: CareColors.neutralSoft),
              ],
            ),
            const SizedBox(height: CareSpacing.sm),
            if (concern.requiresProfessionalReview)
              // Crisp one-liner; the full explanation, times and reasons live behind "View details".
              Text(concernSummary(concern), style: text.titleMedium)
            else ...[
              Text(concern.title, style: text.titleMedium),
              const SizedBox(height: CareSpacing.xs),
              Text(concern.detail, style: text.bodyMedium),
              CitationLines(citations: concern.citations),
            ],
            if (reportedWords(concern) case final words?) ...[
              const SizedBox(height: CareSpacing.xs),
              Text('"$words"', style: text.bodyLarge),
            ],
            if (onAcknowledge != null || onResolve != null) ...[
              const SizedBox(height: CareSpacing.sm),
              Wrap(
                spacing: CareSpacing.sm,
                children: [
                  if (onAcknowledge != null && concern.status == ConcernStatus.open)
                    OutlinedButton.icon(onPressed: onAcknowledge, icon: const Icon(Icons.visibility_outlined), label: const Text('Mark as seen')),
                  if (onResolve != null) FilledButton.tonalIcon(onPressed: onResolve, icon: const Icon(Icons.check), label: const Text('Resolve')),
                ],
              ),
            ],
            if (onTap != null)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(onPressed: onTap, child: const Text('View details and reasons')),
              ),
          ],
        ),
      ),
      ),
    );
  }
}

/// Prescribed vs recorded, row by row. "Can't compare" is shown as such — never as a match.
class PrescriptionComparisonCard extends StatelessWidget {
  const PrescriptionComparisonCard({super.key, required this.overview});
  final MedicineOverview overview;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    if (!overview.hasPrescription) {
      return Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(CareSpacing.lg),
          child: Text('No prescription recorded yet, so this medicine can\'t be compared with what the doctor wrote.', style: text.bodyMedium),
        ),
      );
    }
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(CareSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (overview.prescriberName != null || overview.prescribedOn != null)
              Padding(
                padding: const EdgeInsets.only(bottom: CareSpacing.sm),
                child: Text(
                  ['Prescribed', if (overview.prescriberName != null) 'by ${overview.prescriberName}', if (overview.prescribedOn != null) 'on ${overview.prescribedOn}'].join(' '),
                  style: text.bodySmall,
                ),
              ),
            for (final row in overview.rows) _ComparisonRowView(row: row),
          ],
        ),
      ),
    );
  }
}

class _ComparisonRowView extends StatelessWidget {
  const _ComparisonRowView({required this.row});
  final ComparisonRow row;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final (IconData icon, Color color, String verdict) = switch (row.matches) {
      true => (Icons.check_circle_outline, CareColors.primary, 'Matches'),
      false => (Icons.error_outline, CareColors.warning, 'Different'),
      null => (Icons.remove_circle_outline, CareColors.neutral, "Can't compare"),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: CareSpacing.xs + 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 22),
          const SizedBox(width: CareSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(row.label, style: text.titleSmall),
                Text(verdict, style: text.bodyMedium?.copyWith(color: color, fontWeight: FontWeight.w700)),
                Text('Prescription: ${row.prescribed ?? 'not recorded'}', style: text.bodyMedium),
                Text('Recorded: ${row.recorded ?? 'not recorded'}', style: text.bodyMedium),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Knowledge-base information: source text with citations. Unavailable sections say so.
class MedicineInformationView extends StatelessWidget {
  const MedicineInformationView({super.key, required this.information});
  final MedicineInformation information;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    if (!information.matched) {
      return Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(CareSpacing.lg),
          child: Text(information.message ?? "No information about this medicine is available yet.", style: text.bodyMedium),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (information.message != null) Padding(padding: const EdgeInsets.only(bottom: CareSpacing.sm), child: Text(information.message!, style: text.bodySmall)),
        for (final conflict in information.conflicts)
          Padding(
            padding: const EdgeInsets.only(bottom: CareSpacing.sm),
            child: Text('Sources disagree: $conflict', style: text.bodyMedium?.copyWith(color: CareColors.warning)),
          ),
        Card(
          margin: EdgeInsets.zero,
          child: Column(
            children: [
              for (final section in information.sections)
                ExpansionTile(
                  title: Text(section.title),
                  subtitle: section.available ? null : const Text('Not available'),
                  childrenPadding: const EdgeInsets.fromLTRB(CareSpacing.lg, 0, CareSpacing.lg, CareSpacing.lg),
                  expandedCrossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (section.text != null) Text(section.text!, style: text.bodyMedium),
                    if (section.note != null) Padding(padding: const EdgeInsets.only(top: CareSpacing.xs), child: Text(section.note!, style: text.bodySmall)),
                    CitationLines(citations: section.citations),
                  ],
                ),
            ],
          ),
        ),
        const SizedBox(height: CareSpacing.sm),
        Text(information.disclaimer, style: text.bodySmall),
      ],
    );
  }
}

/// Shown the moment a red-flag symptom or possible overdose is reported.
class EmergencyInstructionsCard extends StatelessWidget {
  const EmergencyInstructionsCard({super.key, required this.instructions, required this.onOpenSos, required this.onCall112});

  final String instructions;
  final VoidCallback onOpenSos;
  final VoidCallback onCall112;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Card(
      color: CareColors.dangerSoft,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(CareRadius.card), side: const BorderSide(color: CareColors.dangerBorder)),
      child: Padding(
        padding: const EdgeInsets.all(CareSpacing.lg + 2),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.emergency, color: CareColors.danger, size: 32),
                const SizedBox(width: CareSpacing.sm),
                Expanded(child: Text('Get help now', style: text.titleLarge?.copyWith(color: CareColors.danger, fontWeight: FontWeight.w800))),
              ],
            ),
            const SizedBox(height: CareSpacing.sm),
            Text(instructions, style: text.bodyLarge),
            const SizedBox(height: CareSpacing.lg),
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: CareColors.danger, minimumSize: const Size.fromHeight(CareSizes.buttonHeight)),
              onPressed: onCall112,
              icon: const Icon(Icons.call),
              label: const Text('Call 112'),
            ),
            const SizedBox(height: CareSpacing.sm),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(CareSizes.buttonHeight)),
              onPressed: onOpenSos,
              icon: const Icon(Icons.sos),
              label: const Text('Open SOS to alert family'),
            ),
          ],
        ),
      ),
    );
  }
}
