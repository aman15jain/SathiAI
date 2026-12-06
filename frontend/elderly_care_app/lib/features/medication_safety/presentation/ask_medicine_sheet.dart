import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/care_tokens.dart';
import '../../../shared/widgets/care/care_states.dart';
import '../../ai/data/ai_repository.dart';
import '../../medicines/domain/medicine_models.dart';
import 'safety_dashboard_widgets.dart';
import 'safety_widgets.dart';

/// Ask the medicine assistant (Flutter → Node → AI service); a caregiver passes [elderId]. Answers come from the
/// knowledge base with citations; the backend's guardrails (no dosing advice from unverified
/// sources, never "stop" or "double up", emergencies escalated) apply before the app sees them.
Future<void> showAskMedicineSheet(BuildContext context, Medicine medicine, {String? elderId}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: _AskMedicineSheet(medicine: medicine, elderId: elderId),
    ),
  );
}

/// The knowledge base recognises generic names and ingredients best, so questions use them when
/// recorded (e.g. "Glycomet" → "metformin").
String medicineTermFor(Medicine m) => m.genericName ?? (m.ingredients.isNotEmpty ? m.ingredients.first.name : m.name);

class _AskMedicineSheet extends ConsumerStatefulWidget {
  const _AskMedicineSheet({required this.medicine, this.elderId});
  final Medicine medicine;
  final String? elderId;

  @override
  ConsumerState<_AskMedicineSheet> createState() => _AskMedicineSheetState();
}

class _AskMedicineSheetState extends ConsumerState<_AskMedicineSheet> {
  final _question = TextEditingController();
  bool _asking = false;
  String? _error;
  MedicineAnswer? _answer;

  @override
  void dispose() {
    _question.dispose();
    super.dispose();
  }

  Future<void> _ask(String query) async {
    if (query.trim().isEmpty) return;
    setState(() {
      _asking = true;
      _error = null;
      _answer = null;
    });
    try {
      final answer = await ref
          .read(aiRepositoryProvider)
          .askMedicineQuestion(query.trim(), elderId: widget.elderId, medicineName: medicineTermFor(widget.medicine));
      if (!mounted) return;
      setState(() => _answer = answer);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = "Sathi AI can't answer right now. ${safetyErrorMessage(e)}");
    } finally {
      if (mounted) setState(() => _asking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final term = medicineTermFor(widget.medicine);
    final text = Theme.of(context).textTheme;
    final quick = {
      'What is it for?': 'What is $term used for?',
      'Side effects': 'What are the side effects of $term?',
      'Precautions': 'What are the warnings and precautions for $term?',
    };
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(CareSpacing.screenH, 0, CareSpacing.screenH, CareSpacing.xl),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Ask about ${widget.medicine.name}', style: text.titleLarge),
            const SizedBox(height: CareSpacing.md),
            Wrap(
              spacing: CareSpacing.sm,
              runSpacing: CareSpacing.sm,
              children: [for (final q in quick.entries) ActionChip(label: Text(q.key), onPressed: _asking ? null : () => _ask(q.value))],
            ),
            const SizedBox(height: CareSpacing.md),
            TextField(
              controller: _question,
              textInputAction: TextInputAction.send,
              onSubmitted: _ask,
              decoration: InputDecoration(
                labelText: 'Your question',
                hintText: 'e.g. Can $term cause dizziness?',
                suffixIcon: IconButton(tooltip: 'Ask', icon: const Icon(Icons.send), onPressed: _asking ? null : () => _ask(_question.text)),
              ),
            ),
            const SizedBox(height: CareSpacing.lg),
            if (_asking) const CareInlineLoading(),
            if (_error != null) CareInlineError(message: _error!),
            if (_answer != null) ...[
              Text(_answer!.response, style: text.bodyLarge),
              for (final c in _answer!.conflicts)
                Padding(
                  padding: const EdgeInsets.only(top: CareSpacing.xs),
                  child: Text('Sources disagree: $c', style: text.bodyMedium?.copyWith(color: CareColors.warning)),
                ),
              CitationLines(citations: _answer!.citations),
              if (_answer!.confidence != null)
                Padding(
                  padding: const EdgeInsets.only(top: CareSpacing.xs),
                  child: Text('How sure: ${_answer!.confidence}', style: text.bodySmall),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
