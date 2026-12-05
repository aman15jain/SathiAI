import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/care_tokens.dart';
import '../../../shared/widgets/care/care_states.dart';
import '../application/wearables_providers.dart';
import '../domain/wearable_models.dart';
import 'wearable_widgets.dart';
import 'wearables_screen.dart';

/// At-a-glance wearable card for the elder home (elderId null) and the caregiver dashboard.
class WearableSummaryCard extends ConsumerWidget {
  const WearableSummaryCard({super.key, required this.elderId, required this.onOpen});
  final String? elderId;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summary = ref.watch(healthSummaryProvider((elderId: elderId, days: 7)));
    final text = Theme.of(context).textTheme;
    return Card(
      margin: EdgeInsets.zero,
      child: InkWell(
        borderRadius: BorderRadius.circular(CareRadius.card),
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.all(CareSpacing.lg + 2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(Icons.watch, size: 30, color: CareColors.primary),
                  const SizedBox(width: CareSpacing.md),
                  Expanded(child: Text(elderId == null ? 'My Health & Wearables' : 'Wearable health', style: text.titleLarge)),
                  const Icon(Icons.chevron_right, size: 30, color: CareColors.textMuted),
                ],
              ),
              const SizedBox(height: CareSpacing.sm),
              summary.when(
                loading: () => const CareInlineLoading(),
                error: (e, _) => Text(wearableErrorMessage(e), style: text.bodyMedium),
                data: (h) => _body(context, h),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _body(BuildContext context, HealthSummary h) {
    final text = Theme.of(context).textTheme;
    final connected = h.connections.any((c) => c.isConnected);
    if (!connected && h.latest.isEmpty) {
      return Text(elderId == null ? 'Connect your smartwatch to see your heart rate, steps and sleep here.' : 'No wearable is connected yet.', style: text.bodyLarge);
    }
    final hr = h.latest['HEART_RATE'];
    final spo2 = h.latest['BLOOD_OXYGEN'];
    String row(String label, String? value) => '$label: ${value ?? notAvailableText}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (h.demoMode) ...[DemoDataBanner(label: h.demoLabel ?? 'DEMO DATA – NOT REAL HEALTH READINGS'), const SizedBox(height: CareSpacing.sm)],
        Text(row('Heart rate', hr == null ? null : '${fmtNumber(hr.value)} bpm (${fmtWhen(hr.measuredAt)})'), style: text.bodyLarge),
        Text(row('Steps today', h.today['steps'] == null ? null : fmtNumber(h.today['steps']!)), style: text.bodyLarge),
        Text(row('Walking today', h.today['walkingMinutes'] == null ? null : fmtMinutes(h.today['walkingMinutes']!)), style: text.bodyLarge),
        Text(row('Sleep last night', h.lastSleep == null ? null : fmtMinutes(h.lastSleep!.totalMinutes.toDouble())), style: text.bodyLarge),
        Text(row('SpO2', spo2 == null ? null : '${fmtNumber(spo2.value)}%'), style: text.bodyLarge),
        const SizedBox(height: CareSpacing.xs),
        Text('Last sync: ${h.lastSyncAt == null ? 'never' : fmtWhen(h.lastSyncAt!)}', style: text.bodySmall),
        if (h.missingMetrics.isNotEmpty) Text('${h.missingMetrics.length} metrics not available from the connected device', style: text.bodySmall),
      ],
    );
  }
}
