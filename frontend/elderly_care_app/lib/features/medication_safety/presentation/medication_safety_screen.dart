import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../core/theme/care_tokens.dart';
import '../../../shared/widgets/care/care_pill.dart';
import '../../../shared/widgets/care/care_states.dart';
import '../../dashboard/application/dashboard_providers.dart';
import '../../medicines/domain/medicine_models.dart';
import '../application/medication_safety_providers.dart';
import '../data/medication_safety_repository.dart';
import '../domain/medication_safety_models.dart';
import 'safety_dashboard_widgets.dart';
import 'safety_widgets.dart';

/// The Medicine Safety dashboard, for both roles.
///
/// [elderId] null = the signed-in elder (can report side effects and edit their own health
/// details). A caregiver passes a linked elder's id: the backend checks the ACCEPTED family link
/// on every request, and caregivers get a read-only view (they may mark concerns as seen or
/// resolve them — which the backend allows — but never edit medicines or prescriptions).
class MedicationSafetyScreen extends ConsumerStatefulWidget {
  const MedicationSafetyScreen({super.key, this.elderId, this.elderName});

  final String? elderId;
  final String? elderName;

  @override
  ConsumerState<MedicationSafetyScreen> createState() => _MedicationSafetyScreenState();
}

class _MedicationSafetyScreenState extends ConsumerState<MedicationSafetyScreen> {
  static const _timelinePage = 20;
  bool _checking = false;
  int _timelineShown = _timelinePage;

  bool get _isElder => widget.elderId == null;
  String? get _id => widget.elderId;

  @override
  void initState() {
    super.initState();
    // Always fetch a fresh result on open (the home/dashboard card may hold an older one).
    Future.microtask(() {
      if (mounted) ref.invalidate(safetySummaryProvider(_id));
    });
  }

  void _refresh() => refreshMedicationSafety(ref);

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
      _refresh();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(safetyErrorMessage(e))));
    }
  }

  Future<void> _runCheck() async {
    setState(() => _checking = true);
    await _run(() => ref.read(medicationSafetyRepositoryProvider).runCheck(elderId: _id));
    if (mounted) setState(() => _checking = false);
  }

  Future<void> _resolve(MedicationConcern concern) async {
    final note = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Resolve this concern?'),
        content: TextField(
          controller: note,
          maxLines: 3,
          decoration: const InputDecoration(labelText: 'What was done? (optional)', hintText: 'e.g. Checked with the doctor'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Resolve')),
        ],
      ),
    );
    if (confirmed == true) await _run(() => ref.read(medicationSafetyRepositoryProvider).resolve(concern.id, note: note.text));
    note.dispose();
  }

  void _openMedicine(Medicine m) {
    if (_isElder) {
      context.push('/medicines/${m.id}', extra: m);
    } else {
      context.push('/safety/$_id/medicines/${m.id}', extra: m);
    }
  }

  Widget _concernCard(MedicationConcern c) => ConcernCard(
    concern: c,
    onTap: () => showConcernDetails(context, c),
    onAcknowledge: () => _run(() => ref.read(medicationSafetyRepositoryProvider).acknowledge(c.id)),
    onResolve: () => _resolve(c),
  );

  @override
  Widget build(BuildContext context) {
    final summary = ref.watch(safetySummaryProvider(_id));
    final text = Theme.of(context).textTheme;
    const gap = SizedBox(height: CareSpacing.xl);

    return Scaffold(
      appBar: AppBar(title: Text(widget.elderName == null ? 'Medicine Safety' : 'Medicine Safety · ${widget.elderName}')),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () async => _refresh(),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(CareSpacing.screenH - 4, CareSpacing.sm, CareSpacing.screenH - 4, CareSpacing.xl),
            children: [
              if (!_isElder) _ElderSwitcher(currentElderId: _id!),
              ...summary.when(
                loading: () => [const SizedBox(height: 120, child: Center(child: CareInlineLoading()))],
                error: (e, _) => [CareErrorState(message: safetyErrorMessage(e), onRetry: _refresh)],
                data: (s) => _content(s, text, gap),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _content(SafetySummary s, TextTheme text, Widget gap) {
    final review = s.openConcerns.where((c) => c.requiresProfessionalReview).toList();
    final missing = s.openConcerns.where((c) => !c.requiresProfessionalReview).toList();
    return [
      SafetyStatusCard(status: s.status, caveat: s.caveat, subtitle: lastCheckedText(s.lastCheckedAt)),
      const SizedBox(height: CareSpacing.md),
      if (s.openConcerns.isNotEmpty) ...[ConcernCategoryChips(concerns: s.openConcerns), const SizedBox(height: CareSpacing.md)],
      if (_isElder) ...[
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(CareSizes.buttonHeight)),
                onPressed: () => context.push('/medicines/side-effect'),
                icon: const Icon(Icons.sick_outlined),
                label: const Text('Report a side effect'),
              ),
            ),
            const SizedBox(width: CareSpacing.sm),
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(CareSizes.buttonHeight)),
                onPressed: () => context.push('/medicines/health-profile'),
                icon: const Icon(Icons.favorite_border),
                label: const Text('Health details'),
              ),
            ),
          ],
        ),
        const SizedBox(height: CareSpacing.sm),
      ] else
        Padding(
          padding: const EdgeInsets.only(bottom: CareSpacing.sm),
          child: Text('Read-only view: medicines and prescriptions can only be changed by the elder.', style: text.bodySmall),
        ),
      OutlinedButton.icon(
        onPressed: _checking ? null : _runCheck,
        icon: _checking ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.refresh),
        label: const Text('Check again now'),
      ),
      gap,
      Text('Needs professional review', style: text.titleLarge),
      const SizedBox(height: CareSpacing.sm),
      if (review.isEmpty) Text('No concerns need professional review right now.', style: text.bodyLarge) else ...review.map(_concernCard),
      if (missing.isNotEmpty) ...[
        const SizedBox(height: CareSpacing.md),
        Card(
          margin: EdgeInsets.zero,
          child: ExpansionTile(
            title: Text('Missing information (${missing.length})'),
            subtitle: const Text('Clinical verification unavailable until these are added'),
            childrenPadding: const EdgeInsets.symmetric(horizontal: CareSpacing.sm),
            children: missing.map(_concernCard).toList(),
          ),
        ),
      ],
      gap,
      _MedicinesSection(elderId: _id, onOpen: _openMedicine),
      gap,
      _AdherenceSection(elderId: _id, summary: s),
      gap,
      _SideEffectsSection(elderId: _id),
      if (s.coverage.any((c) => c.incomplete || c.status == 'LIMITED')) ...[
        gap,
        Text('What could not be fully checked', style: text.titleLarge),
        const SizedBox(height: CareSpacing.sm),
        for (final c in s.coverage.where((c) => c.incomplete || c.status == 'LIMITED'))
          Padding(
            padding: const EdgeInsets.only(bottom: CareSpacing.sm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(c.label, style: text.titleSmall),
                for (final n in c.notes) Text(n, style: text.bodyMedium),
              ],
            ),
          ),
      ],
      gap,
      Text('Medication history', style: text.titleLarge),
      const SizedBox(height: CareSpacing.sm),
      ref.watch(safetyTimelineProvider(_id)).when(
        loading: () => const CareInlineLoading(),
        error: (e, _) => CareInlineError(message: safetyErrorMessage(e)),
        data: (entries) => entries.isEmpty
            ? Text('Nothing recorded in the last 7 days.', style: text.bodyMedium)
            : Column(
                children: [
                  for (final e in entries.take(_timelineShown)) _TimelineTile(entry: e),
                  if (entries.length > _timelineShown)
                    TextButton(onPressed: () => setState(() => _timelineShown += _timelinePage), child: const Text('Show more')),
                ],
              ),
      ),
    ];
  }
}

/// Caregiver with several linked elders: switch between them without leaving the screen.
class _ElderSwitcher extends ConsumerWidget {
  const _ElderSwitcher({required this.currentElderId});
  final String currentElderId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rows = ref.watch(caregiverDashboardProvider).value ?? const [];
    if (rows.length < 2) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: CareSpacing.md),
      child: Wrap(
        spacing: CareSpacing.sm,
        runSpacing: CareSpacing.sm,
        children: [
          for (final r in rows)
            ChoiceChip(
              label: Text(r.displayName),
              selected: r.elderId == currentElderId,
              onSelected: (_) {
                if (r.elderId != currentElderId) context.replace('/safety/${r.elderId}', extra: r.displayName);
              },
            ),
        ],
      ),
    );
  }
}

class _MedicinesSection extends ConsumerWidget {
  const _MedicinesSection({required this.elderId, required this.onOpen});
  final String? elderId;
  final ValueChanged<Medicine> onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final medicines = ref.watch(elderMedicinesProvider(elderId));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Current medicines', style: text.titleLarge),
        const SizedBox(height: CareSpacing.sm),
        medicines.when(
          loading: () => const CareInlineLoading(),
          error: (e, _) => CareInlineError(message: safetyErrorMessage(e)),
          data: (list) => list.isEmpty
              ? Text('No medicines are recorded.', style: text.bodyLarge)
              : Column(
                  children: [
                    for (final m in list)
                      Card(
                        margin: const EdgeInsets.only(bottom: CareSpacing.sm),
                        child: ListTile(
                          contentPadding: const EdgeInsets.symmetric(horizontal: CareSpacing.lg, vertical: CareSpacing.xs),
                          leading: const CareIconTile(icon: Icons.medication, color: CareColors.accentWarm, background: CareColors.accentWarmSoft),
                          title: Text(m.name),
                          subtitle: Text(
                            [
                              m.dosage,
                              if (m.ingredients.isNotEmpty) m.ingredients.map((i) => i.label).join(' + ') else 'Composition not recorded',
                            ].join(' · '),
                          ),
                          trailing: const Icon(Icons.chevron_right, size: 28, color: CareColors.textMuted),
                          onTap: () => onOpen(m),
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}

class _AdherenceSection extends ConsumerWidget {
  const _AdherenceSection({required this.elderId, required this.summary});
  final String? elderId;
  final SafetySummary summary;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final adherence = ref.watch(elderAdherenceProvider(elderId));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Doses taken and missed', style: text.titleLarge),
        if (summary.trackingNote != null) Text(summary.trackingNote!, style: text.bodySmall),
        const SizedBox(height: CareSpacing.sm),
        adherence.when(
          loading: () => const CareInlineLoading(),
          error: (e, _) => CareInlineError(message: safetyErrorMessage(e)),
          data: (a) => Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(CareSpacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    a.takenRate == null ? 'Last 30 days: no doses were due yet' : 'Last 30 days: ${a.takenRate}% of due doses confirmed as taken',
                    style: text.titleMedium,
                  ),
                  const SizedBox(height: CareSpacing.xs),
                  Text('${a.taken} taken · ${a.missed} missed · ${a.skipped} skipped', style: text.bodyLarge),
                ],
              ),
            ),
          ),
        ),
        for (final t in summary.tracking)
          Card(
            margin: const EdgeInsets.only(top: CareSpacing.sm),
            child: ListTile(
              title: Text(t.name),
              subtitle: Text(
                'Last 24 hours: ${t.confirmedLast24h} confirmed'
                '${t.unitsLast24h != null ? ' (${_fmt(t.unitsLast24h!)} ${t.doseUnit ?? 'units'})' : ''}\n'
                'Last ${summary.windowDays} days: ${t.takenInWindow} taken · ${t.missedInWindow} missed · ${t.skippedInWindow} skipped',
              ),
            ),
          ),
      ],
    );
  }
}

class _SideEffectsSection extends ConsumerWidget {
  const _SideEffectsSection({required this.elderId});
  final String? elderId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final reports = ref.watch(sideEffectReportsProvider(elderId));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Reported side effects', style: text.titleLarge),
        const SizedBox(height: CareSpacing.sm),
        reports.when(
          loading: () => const CareInlineLoading(),
          error: (e, _) => CareInlineError(message: safetyErrorMessage(e)),
          data: (list) => list.isEmpty
              ? Text('No side effects reported in the last 31 days.', style: text.bodyLarge)
              : Column(
                  children: [
                    for (final r in list)
                      Card(
                        margin: const EdgeInsets.only(bottom: CareSpacing.sm),
                        child: ListTile(
                          leading: Icon(r.isEmergency ? Icons.emergency : Icons.sick_outlined, color: r.isEmergency ? CareColors.danger : CareColors.warning),
                          title: Text(r.description),
                          subtitle: Text(
                            [
                              DateFormat('d MMM, h:mm a').format(r.createdAt),
                              if (r.viaVoice) 'by voice',
                              if (r.isEmergency) 'emergency instructions shown',
                            ].join(' · '),
                          ),
                          trailing: r.isEmergency ? const CareStatusPill(label: 'Urgent', foreground: CareColors.danger, background: CareColors.dangerSoft) : null,
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}

String _fmt(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);

class _TimelineTile extends StatelessWidget {
  const _TimelineTile({required this.entry});
  final TimelineEntry entry;

  @override
  Widget build(BuildContext context) {
    final icon = switch (entry.kind) {
      'DOSE_TAKEN' => Icons.check_circle_outline,
      'DOSE_SKIPPED' => Icons.skip_next_outlined,
      'DOSE_MISSED' => Icons.schedule,
      'SAFETY_CHECK' => Icons.fact_check_outlined,
      'EMERGENCY_REPORTED' => Icons.emergency,
      'SIDE_EFFECT_REPORTED' => Icons.sick_outlined,
      'CONCERN_RESOLVED' => Icons.done_all,
      _ => Icons.warning_amber_rounded,
    };
    final color = entry.severity == null ? CareColors.textMuted : severityStyle(entry.severity!).fg;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon, color: color),
      title: Text(entry.title),
      subtitle: Text([DateFormat('d MMM, h:mm a').format(entry.at), if (entry.detail != null) entry.detail!].join('\n')),
    );
  }
}

