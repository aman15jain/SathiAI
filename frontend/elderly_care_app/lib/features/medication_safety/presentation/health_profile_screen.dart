import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/theme/care_tokens.dart';
import '../../../shared/widgets/care/care_states.dart';
import '../application/medication_safety_providers.dart';
import '../data/medication_safety_repository.dart';
import '../domain/medication_safety_models.dart';

/// Health details the safety checks use. "Not known" is a real answer: the backend never treats
/// unknown as normal, and simply reports the related checks as incomplete.
class HealthProfileScreen extends ConsumerStatefulWidget {
  const HealthProfileScreen({super.key});

  @override
  ConsumerState<HealthProfileScreen> createState() => _HealthProfileScreenState();
}

class _HealthProfileScreenState extends ConsumerState<HealthProfileScreen> {
  bool _saving = false;

  Future<void> _save(Future<HealthProfile> Function(MedicationSafetyRepository repo) action) async {
    setState(() => _saving = true);
    try {
      await action(ref.read(medicationSafetyRepositoryProvider));
      ref.invalidate(healthProfileProvider(null));
      ref.invalidate(safetySummaryProvider(null));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(AppFailure.fromError(e).message)));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickBirthDate(String? current) async {
    final initial = current != null ? DateTime.parse(current) : DateTime(1955);
    final picked = await showDatePicker(context: context, initialDate: initial, firstDate: DateTime(1900), lastDate: DateTime.now());
    if (picked == null) return;
    final value = '${picked.year.toString().padLeft(4, '0')}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
    await _save((repo) => repo.updateHealthProfile(dateOfBirth: value));
  }

  Future<void> _addAllergy() async {
    final substance = TextEditingController();
    final reaction = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Add an allergy'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: substance, decoration: const InputDecoration(labelText: 'Allergic to', hintText: 'e.g. Penicillin')),
            TextField(controller: reaction, decoration: const InputDecoration(labelText: 'What happens? (optional)', hintText: 'e.g. Rash')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Add')),
        ],
      ),
    );
    if (ok == true && substance.text.trim().length >= 2) await _save((repo) => repo.addAllergy(substance.text.trim(), reaction: reaction.text));
    substance.dispose();
    reaction.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final profile = ref.watch(healthProfileProvider(null));
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Health Details')),
      body: SafeArea(
        child: profile.when(
          loading: () => const Center(child: CareInlineLoading()),
          error: (e, _) => CareErrorState(message: AppFailure.fromError(e).message, onRetry: () => ref.invalidate(healthProfileProvider(null))),
          data: (p) => AbsorbPointer(
            absorbing: _saving,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(CareSpacing.screenH - 4, CareSpacing.sm, CareSpacing.screenH - 4, CareSpacing.xl),
              children: [
                Text('These details help the medicine checks. If you are not sure, leave them as "Not known".', style: text.bodyMedium),
                const SizedBox(height: CareSpacing.lg),
                Card(
                  margin: EdgeInsets.zero,
                  child: ListTile(
                    leading: const Icon(Icons.cake_outlined),
                    title: const Text('Date of birth'),
                    subtitle: Text(p.dateOfBirth ?? 'Not recorded'),
                    trailing: const Icon(Icons.edit_calendar),
                    onTap: () => _pickBirthDate(p.dateOfBirth),
                  ),
                ),
                const SizedBox(height: CareSpacing.lg),
                _OrganChoice(
                  title: 'Kidney function',
                  value: p.kidneyFunction,
                  onChanged: (v) => _save((repo) => repo.updateHealthProfile(kidney: v)),
                ),
                const SizedBox(height: CareSpacing.lg),
                _OrganChoice(
                  title: 'Liver function',
                  value: p.liverFunction,
                  onChanged: (v) => _save((repo) => repo.updateHealthProfile(liver: v)),
                ),
                const SizedBox(height: CareSpacing.xl),
                Text('Allergies', style: text.titleLarge),
                const SizedBox(height: CareSpacing.sm),
                for (final a in p.allergies)
                  Card(
                    margin: const EdgeInsets.only(bottom: CareSpacing.sm),
                    child: ListTile(
                      leading: const Icon(Icons.warning_amber_rounded, color: CareColors.warning),
                      title: Text(a.substance),
                      subtitle: a.reaction == null ? null : Text(a.reaction!),
                      trailing: IconButton(
                        tooltip: 'Remove ${a.substance}',
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () => _save((repo) => repo.removeAllergy(a.id)),
                      ),
                    ),
                  ),
                if (p.allergies.isEmpty)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('I have no known allergies'),
                    value: p.noKnownAllergies,
                    onChanged: (v) => _save((repo) => repo.updateHealthProfile(noKnownAllergies: v)),
                  ),
                OutlinedButton.icon(onPressed: _addAllergy, icon: const Icon(Icons.add), label: const Text('Add an allergy')),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _OrganChoice extends StatelessWidget {
  const _OrganChoice({required this.title, required this.value, required this.onChanged});

  final String title;
  final OrganFunction value;
  final ValueChanged<OrganFunction> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: CareSpacing.xs),
        SegmentedButton<OrganFunction>(
          segments: const [
            ButtonSegment(value: OrganFunction.unknown, label: Text('Not known')),
            ButtonSegment(value: OrganFunction.normal, label: Text('Normal')),
            ButtonSegment(value: OrganFunction.impaired, label: Text('Reduced')),
          ],
          selected: {value},
          onSelectionChanged: (s) => onChanged(s.first),
        ),
      ],
    );
  }
}
