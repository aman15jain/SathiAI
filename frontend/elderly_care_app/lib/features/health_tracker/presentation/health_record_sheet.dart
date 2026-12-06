import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:material_ui/material_ui.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/care_tokens.dart';
import '../application/health_tracker_providers.dart';
import '../data/health_tracker_repository.dart';
import '../domain/health_tracker_models.dart';
import 'health_tracker_widgets.dart';

/// Opens the Add / Edit reading sheet. Returns true once the reading is saved on the server.
/// [elderId] is null for the signed-in elder; a caregiver passes the linked elder's id.
Future<bool?> showHealthRecordSheet(BuildContext context, {String? elderId, HealthLog? existing, TrackerKind? initialKind}) {
  return showModalBottomSheet<bool>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => HealthRecordSheet(elderId: elderId, existing: existing, initialKind: initialKind),
  );
}

class HealthRecordSheet extends ConsumerStatefulWidget {
  const HealthRecordSheet({super.key, this.elderId, this.existing, this.initialKind});

  final String? elderId;
  final HealthLog? existing;
  final TrackerKind? initialKind;

  @override
  ConsumerState<HealthRecordSheet> createState() => _HealthRecordSheetState();
}

class _HealthRecordSheetState extends ConsumerState<HealthRecordSheet> {
  final _form = GlobalKey<FormState>();
  late TrackerKind _kind;
  late DateTime _at;
  final _value = TextEditingController();
  final _systolic = TextEditingController();
  final _diastolic = TextEditingController();
  final _note = TextEditingController();
  bool _saving = false;
  String? _error;

  bool get _editing => widget.existing != null;

  // The temperature field is in °F; this is the range the server accepts (30–45 °C), in °F.
  static const _minF = 86.0;
  static const _maxF = 113.0;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _kind = e?.kind ?? widget.initialKind ?? TrackerKind.bloodPressure;
    _at = e?.measuredAt ?? DateTime.now();
    if (e != null) {
      if (e.systolic != null) _systolic.text = _plain(e.systolic!);
      if (e.diastolic != null) _diastolic.text = _plain(e.diastolic!);
      if (e.value != null) {
        _value.text = e.kind == TrackerKind.bodyTemperature ? celsiusToFahrenheit(e.value!).toStringAsFixed(1) : _plain(e.value!);
      }
      _note.text = e.note ?? '';
    }
  }

  static String _plain(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);

  @override
  void dispose() {
    _value.dispose();
    _systolic.dispose();
    _diastolic.dispose();
    _note.dispose();
    super.dispose();
  }

  double? _parse(String text) => double.tryParse(text.trim().replaceAll(',', '.'));

  String? _numberValidator(String? text) => _parse(text ?? '') == null ? AppStrings.of(context).enterANumber : null;

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _at.isAfter(now) ? now : _at,
      firstDate: now.subtract(const Duration(days: 364)),
      lastDate: now,
    );
    if (picked == null || !mounted) return;
    setState(() => _at = DateTime(picked.year, picked.month, picked.day, _at.hour, _at.minute));
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(_at));
    if (picked == null || !mounted) return;
    setState(() => _at = DateTime(_at.year, _at.month, _at.day, picked.hour, picked.minute));
  }

  Future<void> _save() async {
    final s = AppStrings.of(context);
    setState(() => _error = null);
    if (!(_form.currentState?.validate() ?? false)) return;
    if (_at.isAfter(DateTime.now().add(const Duration(minutes: 1)))) {
      setState(() => _error = s.futureTimeNotAllowed);
      return;
    }
    double? value = _kind == TrackerKind.bloodPressure ? null : _parse(_value.text);
    if (_kind == TrackerKind.bodyTemperature && value != null) {
      if (value < _minF || value > _maxF) {
        setState(() => _error = s.temperatureRangeF);
        return;
      }
      value = double.parse(fahrenheitToCelsius(value).toStringAsFixed(2));
    }
    final draft = HealthEntryDraft(
      kind: _kind,
      value: value,
      systolic: _kind == TrackerKind.bloodPressure ? _parse(_systolic.text) : null,
      diastolic: _kind == TrackerKind.bloodPressure ? _parse(_diastolic.text) : null,
      measuredAt: _at,
      note: _note.text,
    );
    setState(() => _saving = true);
    final repo = ref.read(healthTrackerRepositoryProvider);
    try {
      if (_editing) {
        await repo.update(widget.existing!.id, draft, elderId: widget.elderId);
      } else {
        await repo.add(draft, elderId: widget.elderId);
      }
      if (!mounted) return;
      refreshHealthTracker(ref);
      Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) setState(() => _error = AppFailure.fromError(e).message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _numberField({required Key key, required TextEditingController controller, required String label, bool decimals = false}) => TextFormField(
    key: key,
    controller: controller,
    keyboardType: TextInputType.numberWithOptions(decimal: decimals),
    inputFormatters: [FilteringTextInputFormatter.allow(RegExp(decimals ? r'[0-9.,]' : r'[0-9]'))],
    textInputAction: TextInputAction.next,
    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: CareColors.inputText),
    decoration: InputDecoration(labelText: label),
    validator: _numberValidator,
  );

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final text = Theme.of(context).textTheme;
    final unit = displayUnit(_kind);

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(CareSpacing.xl, 0, CareSpacing.xl, CareSpacing.xl),
          child: Form(
            key: _form,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  header: true,
                  child: Text(_editing ? s.editReadingTitle : s.addReadingTitle, style: text.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                ),
                const SizedBox(height: CareSpacing.lg),
                Text(s.readingType, style: CareText.tileLabel),
                const SizedBox(height: CareSpacing.sm),
                Wrap(
                  spacing: CareSpacing.sm,
                  runSpacing: CareSpacing.sm,
                  children: [
                    for (final k in TrackerKind.values)
                      if (!_editing || k == _kind)
                        ChoiceChip(
                          key: Key('kind-${k.api}'),
                          avatar: Icon(VitalStyle.of(k).icon, size: 18, color: VitalStyle.of(k).foreground),
                          label: Text(vitalLabel(s, k)),
                          selected: k == _kind,
                          onSelected: _editing || _saving ? null : (_) => setState(() => _kind = k),
                        ),
                  ],
                ),
                const SizedBox(height: CareSpacing.lg),
                if (_kind == TrackerKind.bloodPressure)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _numberField(key: const Key('field-systolic'), controller: _systolic, label: s.topNumber),
                      ),
                      const SizedBox(width: CareSpacing.md),
                      Expanded(
                        child: _numberField(key: const Key('field-diastolic'), controller: _diastolic, label: s.bottomNumber),
                      ),
                    ],
                  )
                else
                  _numberField(key: const Key('field-value'), controller: _value, label: s.valueIn(unit), decimals: _kind == TrackerKind.bodyTemperature),
                if (_kind == TrackerKind.bloodPressure)
                  Padding(
                    padding: const EdgeInsets.only(top: CareSpacing.xs),
                    child: Text('mmHg', style: text.bodySmall?.copyWith(color: CareColors.textMuted)),
                  ),
                const SizedBox(height: CareSpacing.lg),
                Text(s.measuredAt, style: CareText.tileLabel),
                const SizedBox(height: CareSpacing.sm),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const Key('pick-date'),
                        onPressed: _saving ? null : _pickDate,
                        icon: const Icon(Icons.calendar_today_outlined),
                        label: Text(DateFormat('d MMM yyyy').format(_at)),
                      ),
                    ),
                    const SizedBox(width: CareSpacing.md),
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const Key('pick-time'),
                        onPressed: _saving ? null : _pickTime,
                        icon: const Icon(Icons.schedule),
                        label: Text(DateFormat.jm().format(_at)),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: CareSpacing.lg),
                TextFormField(
                  key: const Key('field-note'),
                  controller: _note,
                  maxLength: 200,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(labelText: s.notesOptional),
                ),
                if (_error != null) ...[
                  const SizedBox(height: CareSpacing.sm),
                  Semantics(
                    liveRegion: true,
                    child: Container(
                      padding: const EdgeInsets.all(CareSpacing.md),
                      decoration: BoxDecoration(
                        color: CareColors.dangerSoft,
                        borderRadius: BorderRadius.circular(CareRadius.tile),
                        border: Border.all(color: CareColors.dangerBorder),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.error_outline, color: CareColors.danger),
                          const SizedBox(width: CareSpacing.sm),
                          Expanded(
                            child: Text(
                              _error!,
                              style: const TextStyle(color: CareColors.danger, fontWeight: FontWeight.w600),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: CareSpacing.lg),
                SizedBox(
                  height: CareSizes.buttonHeight,
                  child: FilledButton(
                    key: const Key('save-reading'),
                    onPressed: _saving ? null : _save,
                    child: _saving
                        ? Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white)),
                              const SizedBox(width: CareSpacing.md),
                              Text(s.savingReading),
                            ],
                          )
                        : Text(s.save),
                  ),
                ),
                const SizedBox(height: CareSpacing.sm),
                Text(
                  s.valuesAsRecorded,
                  textAlign: TextAlign.center,
                  style: text.bodySmall?.copyWith(color: CareColors.textMuted),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
