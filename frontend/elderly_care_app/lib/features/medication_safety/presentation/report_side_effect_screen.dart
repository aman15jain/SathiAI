import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/services/phone_service.dart';
import '../../../core/services/voice_input_service.dart';
import '../../../core/theme/care_tokens.dart';
import '../../../shared/widgets/big_button.dart';
import '../../../shared/widgets/care/care_states.dart';
import '../application/medication_safety_providers.dart';
import '../data/medication_safety_repository.dart';
import '../domain/medication_safety_models.dart';
import 'safety_widgets.dart';

const _quickSymptoms = ['Dizzy', 'Feeling sick', 'Headache', 'Stomach pain', 'Loose motions', 'Rash or itching', 'Very tired'];

/// The elder describes how they feel. The backend checks for emergency signs FIRST and answers
/// with escalation instructions immediately; otherwise it records the report, alerts the family
/// and lists possible (never proven) links with current medicines.
class ReportSideEffectScreen extends ConsumerStatefulWidget {
  const ReportSideEffectScreen({super.key});

  @override
  ConsumerState<ReportSideEffectScreen> createState() => _ReportSideEffectScreenState();
}

class _ReportSideEffectScreenState extends ConsumerState<ReportSideEffectScreen> {
  final _text = TextEditingController();
  bool _sending = false;
  String? _error;
  SideEffectResult? _result;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  bool _listening = false;

  /// Voice-friendly: dictate on-device (only the words are sent, never audio).
  Future<void> _dictate() async {
    setState(() => _listening = true);
    final heard = await ref.read(voiceInputServiceProvider).listenOnce(localeId: 'en_IN');
    if (!mounted) return;
    setState(() => _listening = false);
    if (heard == null) {
      setState(() => _error = "Sorry, I didn't catch that. Please try again or type it.");
      return;
    }
    final current = _text.text.trim();
    _text.text = current.isEmpty ? heard : '$current. $heard';
    setState(() => _error = null);
  }

  void _addSymptom(String s) {
    final current = _text.text.trim();
    _text.text = current.isEmpty ? 'I feel ${s.toLowerCase()}' : '$current, ${s.toLowerCase()}';
  }

  Future<void> _submit() async {
    final description = _text.text.trim();
    if (description.length < 2) {
      setState(() => _error = 'Please describe how you feel.');
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final result = await ref.read(medicationSafetyRepositoryProvider).reportSideEffect(description);
      refreshMedicationSafety(ref);
      setState(() => _result = result);
    } catch (e) {
      setState(() => _error = AppFailure.fromError(e).message);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final result = _result;
    return Scaffold(
      appBar: AppBar(title: const Text('How are you feeling?')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(CareSpacing.screenH - 4, CareSpacing.sm, CareSpacing.screenH - 4, CareSpacing.xl),
          children: [
            if (result == null) ...[
              Text('Tell us what you are feeling. Your family will be told.', style: text.bodyLarge),
              const SizedBox(height: CareSpacing.md),
              Wrap(
                spacing: CareSpacing.sm,
                runSpacing: CareSpacing.sm,
                children: [for (final s in _quickSymptoms) ActionChip(label: Text(s), onPressed: () => _addSymptom(s))],
              ),
              const SizedBox(height: CareSpacing.md),
              TextField(
                controller: _text,
                maxLines: 4,
                maxLength: 1000,
                decoration: const InputDecoration(labelText: 'Describe how you feel', hintText: 'e.g. I feel dizzy after my morning tablet'),
              ),
              const SizedBox(height: CareSpacing.sm),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(CareSizes.buttonHeight)),
                onPressed: _listening || _sending ? null : _dictate,
                icon: Icon(_listening ? Icons.hearing : Icons.mic),
                label: Text(_listening ? 'Listening…' : 'Speak instead'),
              ),
              if (_error != null) ...[const SizedBox(height: CareSpacing.sm), CareInlineError(message: _error!)],
              const SizedBox(height: CareSpacing.lg),
              BigButton(label: 'Send', icon: Icons.send, isLoading: _sending, onPressed: _submit),
              const SizedBox(height: CareSpacing.md),
              Text('If you have chest pain, trouble breathing or feel very unwell, call 112 now.', style: text.bodyMedium?.copyWith(color: CareColors.danger)),
            ] else if (result.isEmergency) ...[
              EmergencyInstructionsCard(
                instructions: result.emergencyInstructions ?? result.message,
                onCall112: () => ref.read(phoneServiceProvider).call('112'),
                onOpenSos: () => context.push('/emergency'),
              ),
            ] else ...[
              Card(
                margin: EdgeInsets.zero,
                child: Padding(padding: const EdgeInsets.all(CareSpacing.lg), child: Text(result.message, style: text.bodyLarge)),
              ),
              if (result.associations.isNotEmpty) ...[
                const SizedBox(height: CareSpacing.lg),
                Text('Possible links to your medicines', style: text.titleLarge),
                const SizedBox(height: CareSpacing.sm),
                for (final a in result.associations)
                  Card(
                    margin: const EdgeInsets.only(bottom: CareSpacing.sm),
                    child: Padding(
                      padding: const EdgeInsets.all(CareSpacing.lg),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(a.medicineName, style: text.titleMedium),
                          const SizedBox(height: CareSpacing.xs),
                          Text(a.detail, style: text.bodyMedium),
                          CitationLines(citations: a.citations),
                        ],
                      ),
                    ),
                  ),
              ],
              const SizedBox(height: CareSpacing.md),
              Text(result.caveat, style: text.bodySmall),
              const SizedBox(height: CareSpacing.lg),
              BigButton(label: 'Done', icon: Icons.check, onPressed: () => context.pop()),
            ],
          ],
        ),
      ),
    );
  }
}
