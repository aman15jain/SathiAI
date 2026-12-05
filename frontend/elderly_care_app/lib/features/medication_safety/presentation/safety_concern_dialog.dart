import 'package:material_ui/material_ui.dart';

import '../domain/medication_safety_models.dart';
import 'safety_widgets.dart';

/// After a change is saved, shows any warning/urgent concern the backend's safety check found.
/// The change itself is already saved: the elder records what they actually take, and the family
/// is alerted — the app never blocks or "approves" a medicine.
Future<void> showSafetyConcernsIfAny(BuildContext context, SafetyCheckSnapshot? safety) async {
  final notable = safety?.notable ?? const <MedicationConcern>[];
  if (notable.isEmpty) return;
  await showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      icon: Icon(
        safety!.status == SafetyStatus.urgent ? Icons.report_outlined : Icons.warning_amber_rounded,
        color: severityStyle(notable.first.severity).fg,
        size: 36,
      ),
      title: const Text('Saved — please check this'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final c in notable) ...[
              Text(c.title, style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 4),
              Text(c.detail),
              const SizedBox(height: 12),
            ],
            Text('Your family has been told. Please talk to your doctor or pharmacist.', style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
      actions: [FilledButton(onPressed: () => Navigator.pop(context), child: const Text('OK'))],
    ),
  );
}
