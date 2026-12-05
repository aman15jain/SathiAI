import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../shared/widgets/care/care_states.dart';
import '../../../shared/widgets/care/care_pill.dart';
import '../../../core/theme/care_tokens.dart';
import '../../../core/errors/app_failure.dart';
import '../../../shared/widgets/big_button.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import '../application/medicines_providers.dart';
import '../data/medicines_repository.dart';
import 'schedule_time_format.dart';
import '../domain/medicine_models.dart';
import '../../medication_safety/application/medication_safety_providers.dart';
import '../../medication_safety/presentation/safety_widgets.dart';
import '../../medication_safety/presentation/safety_dashboard_widgets.dart';
import '../../medication_safety/presentation/ask_medicine_sheet.dart';

class MedicineDetailsScreen extends ConsumerStatefulWidget {
  const MedicineDetailsScreen({required this.medicine, super.key, this.elderId, this.readOnly = false});
  final Medicine medicine;

  /// A caregiver viewing a linked elder's medicine passes that elder's id (the backend checks the
  /// ACCEPTED family link). null = the signed-in elder.
  final String? elderId;

  /// Caregiver view: no delete, no prescription editing, no side-effect report, no AI question
  /// (those are elder-only on the backend too).
  final bool readOnly;

  @override
  ConsumerState<MedicineDetailsScreen> createState() => _MedicineDetailsScreenState();
}

class _MedicineDetailsScreenState extends ConsumerState<MedicineDetailsScreen> {
  bool _isDeleting = false;

  Future<void> _delete() async {
    final confirmed = await showConfirmDialog(
      context,
      title: 'Delete Medicine?',
      message: 'Remove "${widget.medicine.name}" from your medicine list? Past history is kept.',
      confirmLabel: 'Delete',
      isDestructive: true,
    );
    if (!confirmed) return;

    setState(() => _isDeleting = true);
    try {
      await ref.read(medicinesRepositoryProvider).deleteMedicine(widget.medicine.id);
      ref.invalidate(medicinesListProvider);
      ref.invalidate(todayDosesProvider);
      refreshMedicationSafety(ref);
      if (mounted) context.pop();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(AppFailure.fromError(e).message)));
      }
    } finally {
      if (mounted) setState(() => _isDeleting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final schedules = ref.watch(medicineSchedulesForProvider((medicineId: widget.medicine.id, elderId: widget.elderId)));

    return Scaffold(
      appBar: AppBar(title: Text(widget.medicine.name)),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(CareSpacing.screenH - 4, CareSpacing.sm, CareSpacing.screenH - 4, CareSpacing.xl),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(CareSpacing.lg + 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const CareIconTile(icon: Icons.medication, color: CareColors.accentWarm, background: CareColors.accentWarmSoft),
                          const SizedBox(width: CareSpacing.md),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('Dosage', style: Theme.of(context).textTheme.bodyMedium),
                                Text(widget.medicine.dosage, style: Theme.of(context).textTheme.titleLarge),
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (widget.medicine.ingredients.isNotEmpty) ...[
                        const Divider(height: CareSpacing.xxl),
                        Text('Contains', style: Theme.of(context).textTheme.bodyMedium),
                        for (final i in widget.medicine.ingredients) Text(i.label, style: Theme.of(context).textTheme.titleMedium),
                      ],
                      if (widget.medicine.instructions?.isNotEmpty == true) ...[
                        const Divider(height: CareSpacing.xxl),
                        Text('Instructions', style: Theme.of(context).textTheme.bodyMedium),
                        Text(widget.medicine.instructions!, style: Theme.of(context).textTheme.titleMedium),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Text('Schedule', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 8),
              schedules.when(
                loading: () => const CareInlineLoading(),
                error: (e, _) => CareInlineError(message: AppFailure.fromError(e).message),
                data: (list) => list.isEmpty
                    ? Text('No schedule set up.', style: Theme.of(context).textTheme.bodyMedium)
                    : Column(children: list.map((s) => _ScheduleCard(schedule: s)).toList()),
              ),
              const SizedBox(height: 28),
              _SafetySection(medicine: widget.medicine, elderId: widget.elderId, readOnly: widget.readOnly),
              if (!widget.readOnly) ...[
                const SizedBox(height: 32),
                BigButton(label: 'Delete Medicine', icon: Icons.delete_outline, color: CareColors.danger, isLoading: _isDeleting, onPressed: _delete),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

const _weekdayLabels = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

class _ScheduleCard extends StatelessWidget {
  const _ScheduleCard({required this.schedule});
  final MedicineSchedule schedule;

  @override
  Widget build(BuildContext context) {
    final days = schedule.daysOfWeek.isEmpty ? 'Every day' : schedule.daysOfWeek.map((d) => _weekdayLabels[d]).join(', ');
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(CareSpacing.lg + 2),
        child: Row(
          children: [
            const CareIconTile(icon: Icons.schedule),
            const SizedBox(width: CareSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(schedule.timesOfDay.map(localTimeLabelFromUtc).join(' • '), style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 2),
                  Text(days, style: Theme.of(context).textTheme.bodyMedium),
                ],
              ),
            ),
            if (!schedule.isActive) const CareStatusPill(label: 'Inactive', foreground: CareColors.neutral, background: CareColors.neutralSoft),
          ],
        ),
      ),
    );
  }
}

/// Phase 13: deterministic safety status + prescription comparison (backend rules), and
/// knowledge-base information with citations (AI service). The two load independently, so the
/// safety part still shows when the AI service is unavailable.
class _SafetySection extends ConsumerWidget {
  const _SafetySection({required this.medicine, required this.elderId, required this.readOnly});
  final Medicine medicine;
  final String? elderId;
  final bool readOnly;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final key = (medicineId: medicine.id, elderId: elderId);
    final overview = ref.watch(medicineOverviewProvider(key));
    final information = ref.watch(medicineInformationProvider(key));
    final text = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Safety check', style: text.titleLarge),
        const SizedBox(height: 8),
        overview.when(
          loading: () => const CareInlineLoading(),
          error: (e, _) => CareInlineError(message: safetyErrorMessage(e)),
          data: (o) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SafetyStatusCard(status: o.status, caveat: o.caveat),
              const SizedBox(height: 12),
              for (final c in o.concerns) ConcernCard(concern: c, onTap: () => showConcernDetails(context, c)),
              Row(
                children: [
                  Expanded(child: Text('Prescribed vs recorded', style: text.titleLarge)),
                  if (!readOnly)
                    TextButton.icon(
                      onPressed: () => context.push('/medicines/${medicine.id}/prescription', extra: medicine),
                      icon: const Icon(Icons.edit_note),
                      label: Text(o.hasPrescription ? 'Edit' : 'Add'),
                    ),
                ],
              ),
              PrescriptionComparisonCard(overview: o),
            ],
          ),
        ),
        const SizedBox(height: 20),
        Text('About this medicine', style: text.titleLarge),
        const SizedBox(height: 8),
        information.when(
          loading: () => const CareInlineLoading(),
          error: (e, _) => const CareInlineError(message: "Medicine information isn't available right now. Your safety check above is not affected."),
          data: (info) => MedicineInformationView(information: info),
        ),
        if (!readOnly) ...[
          const SizedBox(height: 16),
          FilledButton.tonalIcon(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
            onPressed: () => showAskMedicineSheet(context, medicine),
            icon: const Icon(Icons.auto_awesome),
            label: const Text('Ask Sathi AI about this medicine'),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(56)),
            onPressed: () => context.push('/medicines/side-effect'),
            icon: const Icon(Icons.sick_outlined),
            label: const Text('Report a side effect'),
          ),
        ],
      ],
    );
  }
}
