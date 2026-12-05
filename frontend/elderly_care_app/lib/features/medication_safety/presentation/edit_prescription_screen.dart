import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/theme/care_tokens.dart';
import '../../../shared/widgets/big_button.dart';
import '../../../shared/widgets/care/care_states.dart';
import '../../medicines/application/medicines_providers.dart';
import '../../medicines/data/medicines_repository.dart';
import '../../medicines/domain/medicine_models.dart';
import '../application/medication_safety_providers.dart';
import 'safety_concern_dialog.dart';

const strengthUnits = ['mg', 'g', 'mcg', 'ml', 'IU'];

/// Copy what the doctor wrote. Leave anything not written blank — the app never fills it in.
class EditPrescriptionScreen extends ConsumerStatefulWidget {
  const EditPrescriptionScreen({super.key, required this.medicine});
  final Medicine medicine;

  @override
  ConsumerState<EditPrescriptionScreen> createState() => _EditPrescriptionScreenState();
}

class _EditPrescriptionScreenState extends ConsumerState<EditPrescriptionScreen> {
  late final _name = TextEditingController(text: widget.medicine.prescription?.prescribedName ?? '');
  late final _strength = TextEditingController(text: _n(widget.medicine.prescription?.prescribedStrengthAmount));
  late String _unit = widget.medicine.prescription?.prescribedStrengthUnit ?? 'mg';
  late final _units = TextEditingController(text: _n(widget.medicine.prescription?.unitsPerDose));
  late final _times = TextEditingController(text: widget.medicine.prescription?.timesPerDay?.toString() ?? '');
  late final _max = TextEditingController(text: _n(widget.medicine.prescription?.maxUnitsPerDay));
  late final _doctor = TextEditingController(text: widget.medicine.prescription?.prescriberName ?? '');
  bool _saving = false;
  String? _error;

  static String _n(double? v) => v == null ? '' : (v == v.roundToDouble() ? v.toInt().toString() : v.toString());
  static String? _s(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();
  static double? _d(TextEditingController c) => double.tryParse(c.text.trim());

  @override
  void dispose() {
    for (final c in [_name, _strength, _units, _times, _max, _doctor]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final strength = _d(_strength);
      final safety = await ref
          .read(medicinesRepositoryProvider)
          .updatePrescription(
            widget.medicine.id,
            MedicinePrescription(
              prescribedName: _s(_name),
              prescribedStrengthAmount: strength,
              prescribedStrengthUnit: strength == null ? null : _unit,
              unitsPerDose: _d(_units),
              timesPerDay: int.tryParse(_times.text.trim()),
              maxUnitsPerDay: _d(_max),
              prescriberName: _s(_doctor),
            ),
          );
      ref.invalidate(medicinesListProvider);
      refreshMedicationSafety(ref);
      if (!mounted) return;
      setState(() => _saving = false); // saved: don't keep the spinner running behind the dialog
      await showSafetyConcernsIfAny(context, safety);
      if (mounted) context.pop();
    } catch (e) {
      setState(() => _error = AppFailure.fromError(e).message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    const numeric = TextInputType.numberWithOptions(decimal: true);
    final unitWord = widget.medicine.doseUnit ?? 'tablets';
    return Scaffold(
      appBar: AppBar(title: const Text('Prescription')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(CareSpacing.screenH - 4, CareSpacing.sm, CareSpacing.screenH - 4, CareSpacing.xl),
          children: [
            Text('Copy what is written on the prescription. Leave anything that isn\'t written blank.', style: Theme.of(context).textTheme.bodyMedium),
            const SizedBox(height: CareSpacing.lg),
            TextField(controller: _name, decoration: const InputDecoration(labelText: 'Medicine name on the prescription')),
            const SizedBox(height: CareSpacing.md),
            Row(
              children: [
                Expanded(child: TextField(controller: _strength, keyboardType: numeric, decoration: const InputDecoration(labelText: 'Strength'))),
                const SizedBox(width: CareSpacing.sm),
                DropdownButton<String>(
                  value: _unit,
                  items: [for (final u in strengthUnits) DropdownMenuItem(value: u, child: Text(u))],
                  onChanged: (v) => setState(() => _unit = v ?? 'mg'),
                ),
              ],
            ),
            const SizedBox(height: CareSpacing.md),
            TextField(controller: _units, keyboardType: numeric, decoration: InputDecoration(labelText: 'How many $unitWord each time')),
            const SizedBox(height: CareSpacing.md),
            TextField(controller: _times, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Times a day')),
            const SizedBox(height: CareSpacing.md),
            TextField(
              controller: _max,
              keyboardType: numeric,
              decoration: InputDecoration(labelText: 'Most $unitWord in a day (only if written)'),
            ),
            const SizedBox(height: CareSpacing.md),
            TextField(controller: _doctor, decoration: const InputDecoration(labelText: "Doctor's name (optional)")),
            if (_error != null) ...[const SizedBox(height: CareSpacing.md), CareInlineError(message: _error!)],
            const SizedBox(height: CareSpacing.xl),
            BigButton(label: 'Save Prescription', icon: Icons.check, isLoading: _saving, onPressed: _save),
          ],
        ),
      ),
    );
  }
}
