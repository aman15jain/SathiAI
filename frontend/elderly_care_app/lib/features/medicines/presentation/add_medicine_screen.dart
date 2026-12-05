import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../shared/widgets/care/care_states.dart';
import '../../../core/theme/care_tokens.dart';
import '../../../core/errors/app_failure.dart';
import '../../../core/utils/validators.dart';
import '../../../shared/widgets/big_button.dart';
import '../application/medicines_providers.dart';
import '../data/medicines_repository.dart';
import '../domain/medicine_models.dart';
import '../../medication_safety/presentation/edit_prescription_screen.dart' show strengthUnits;
import '../../medication_safety/presentation/safety_concern_dialog.dart';
import '../../medication_safety/application/medication_safety_providers.dart';

const _weekdayLabels = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

/// The time picker shows/collects the device's local time, but the backend stores
/// "HH:mm" in UTC (see docs/architecture.md's documented timezone simplification), so
/// the picked time is converted here. Known remaining edge case: a time near local
/// midnight can convert to a different UTC calendar day than intended, because the
/// backend doesn't track a per-elder timezone to correct for that.
String _toUtcHHmm(TimeOfDay time) {
  final now = DateTime.now();
  final utc = DateTime(now.year, now.month, now.day, time.hour, time.minute).toUtc();
  return '${utc.hour.toString().padLeft(2, '0')}:${utc.minute.toString().padLeft(2, '0')}';
}

/// One screen creates the medicine and its schedule together — fewer steps for an
/// elder than a separate "add schedule" screen afterwards (see spec section 20).
class AddMedicineScreen extends ConsumerStatefulWidget {
  const AddMedicineScreen({super.key});

  @override
  ConsumerState<AddMedicineScreen> createState() => _AddMedicineScreenState();
}

class _AddMedicineScreenState extends ConsumerState<AddMedicineScreen> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _dosage = TextEditingController();
  final _instructions = TextEditingController();
  // Phase 13: optional details from the strip (all may stay empty).
  final _generic = TextEditingController();
  final _ingredient = TextEditingController();
  final _strength = TextEditingController();
  final _unitsPerDose = TextEditingController();
  String _strengthUnit = 'mg';
  String _doseUnit = 'tablet';
  final List<TimeOfDay> _times = [const TimeOfDay(hour: 8, minute: 0)];
  final Set<int> _selectedDays = {}; // empty = every day
  bool _isLoading = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _dosage.dispose();
    _instructions.dispose();
    _generic.dispose();
    _ingredient.dispose();
    _strength.dispose();
    _unitsPerDose.dispose();
    super.dispose();
  }

  Future<void> _pickTime(int index) async {
    final picked = await showTimePicker(context: context, initialTime: _times[index]);
    if (picked != null) setState(() => _times[index] = picked);
  }

  void _addTime() => setState(() => _times.add(const TimeOfDay(hour: 20, minute: 0)));
  void _removeTime(int index) => setState(() => _times.removeAt(index));

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final repo = ref.read(medicinesRepositoryProvider);
      final strength = double.tryParse(_strength.text.trim());
      final unitsPerDose = double.tryParse(_unitsPerDose.text.trim());
      final ingredientName = _ingredient.text.trim();
      final saved = await repo.addMedicine(
        name: _name.text.trim(),
        dosage: _dosage.text.trim(),
        instructions: _instructions.text.trim(),
        genericName: _generic.text.trim(),
        doseUnit: unitsPerDose == null && ingredientName.isEmpty ? null : _doseUnit,
        unitsPerDose: unitsPerDose,
        ingredients: [
          if (ingredientName.isNotEmpty)
            MedicineIngredient(name: ingredientName, strengthAmount: strength, strengthUnit: strength == null ? null : _strengthUnit),
        ],
      );
      final medicine = saved.medicine;
      await repo.createSchedule(
        medicineId: medicine.id,
        timesOfDay: _times.map(_toUtcHHmm).toList(),
        daysOfWeek: _selectedDays.toList()..sort(),
        startDate: DateTime.now(),
      );
      ref.invalidate(medicinesListProvider);
      ref.invalidate(todayDosesProvider);
      ref.invalidate(adherenceSummaryProvider);
      refreshMedicationSafety(ref);
      if (!mounted) return;
      setState(() => _isLoading = false); // saved: don't keep the spinner running behind the dialog
      await showSafetyConcernsIfAny(context, saved.safety);
      if (mounted) context.pop();
    } catch (e) {
      setState(() => _error = AppFailure.fromError(e).message);
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Add Medicine')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(CareSpacing.screenH - 4, CareSpacing.sm, CareSpacing.screenH - 4, CareSpacing.xl),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  controller: _name,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(labelText: 'Medicine Name', prefixIcon: Icon(Icons.medication)),
                  validator: (v) => Validators.required(v, message: 'Please enter the medicine name'),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _dosage,
                  decoration: const InputDecoration(labelText: 'Dosage', hintText: 'e.g. 500mg, 2 tablets', prefixIcon: Icon(Icons.scale)),
                  validator: (v) => Validators.required(v, message: 'Please enter the dosage'),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _instructions,
                  decoration: const InputDecoration(labelText: 'Instructions (optional)', hintText: 'e.g. after food'),
                ),
                const SizedBox(height: 12),
                _stripDetails(context),
                const SizedBox(height: 28),
                Text('What time?', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                for (var i = 0; i < _times.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () => _pickTime(i),
                            icon: const Icon(Icons.access_time),
                            label: Text(_times[i].format(context)),
                          ),
                        ),
                        if (_times.length > 1)
                          IconButton(
                            icon: const Icon(Icons.remove_circle_outline),
                            tooltip: 'Remove time',
                            color: CareColors.danger,
                            onPressed: () => _removeTime(i),
                          ),
                      ],
                    ),
                  ),
                TextButton.icon(onPressed: _addTime, icon: const Icon(Icons.add), label: const Text('Add another time')),
                const SizedBox(height: 20),
                Text('What days?', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                Wrap(
                  spacing: CareSpacing.sm,
                  runSpacing: CareSpacing.sm,
                  children: [
                    ChoiceChip(label: const Text('Every day'), selected: _selectedDays.isEmpty, onSelected: (_) => setState(_selectedDays.clear)),
                    for (var d = 0; d < 7; d++)
                      FilterChip(
                        label: Text(_weekdayLabels[d]),
                        selected: _selectedDays.contains(d),
                        onSelected: (selected) => setState(() => selected ? _selectedDays.add(d) : _selectedDays.remove(d)),
                      ),
                  ],
                ),
                if (_error != null) ...[const SizedBox(height: 20), CareInlineError(message: _error!)],
                const SizedBox(height: 28),
                BigButton(label: 'Save Medicine', icon: Icons.check, onPressed: _submit, isLoading: _isLoading),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Optional: lets the safety checks compare ingredients and amounts. Never required.
  Widget _stripDetails(BuildContext context) {
    const numeric = TextInputType.numberWithOptions(decimal: true);
    return Card(
      margin: EdgeInsets.zero,
      child: ExpansionTile(
        title: const Text('Details from the strip (optional)'),
        subtitle: const Text('Helps the medicine safety check'),
        childrenPadding: const EdgeInsets.fromLTRB(CareSpacing.lg, 0, CareSpacing.lg, CareSpacing.lg),
        children: [
          TextFormField(controller: _generic, decoration: const InputDecoration(labelText: 'Generic name', hintText: 'e.g. Paracetamol')),
          const SizedBox(height: 12),
          TextFormField(controller: _ingredient, decoration: const InputDecoration(labelText: 'Active ingredient', hintText: 'as printed on the strip')),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(child: TextFormField(controller: _strength, keyboardType: numeric, decoration: const InputDecoration(labelText: 'Strength'))),
              const SizedBox(width: 8),
              DropdownButton<String>(
                value: _strengthUnit,
                items: [for (final u in strengthUnits) DropdownMenuItem(value: u, child: Text(u))],
                onChanged: (v) => setState(() => _strengthUnit = v ?? 'mg'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextFormField(controller: _unitsPerDose, keyboardType: numeric, decoration: const InputDecoration(labelText: 'How many each time')),
              ),
              const SizedBox(width: 8),
              DropdownButton<String>(
                value: _doseUnit,
                items: const [
                  DropdownMenuItem(value: 'tablet', child: Text('tablet')),
                  DropdownMenuItem(value: 'capsule', child: Text('capsule')),
                  DropdownMenuItem(value: 'ml', child: Text('ml')),
                  DropdownMenuItem(value: 'drop', child: Text('drop')),
                ],
                onChanged: (v) => setState(() => _doseUnit = v ?? 'tablet'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
