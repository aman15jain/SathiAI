import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/care_tokens.dart';
import '../../../shared/widgets/care/care_states.dart';
import '../application/wearables_providers.dart';
import '../domain/wearable_models.dart';
import 'wearable_widgets.dart';
import 'wearables_screen.dart';

/// Every stored reading of one metric, newest first, with measurement time, source and device.
class MetricHistoryScreen extends ConsumerStatefulWidget {
  const MetricHistoryScreen({super.key, required this.metric, this.elderId});
  final String metric;
  final String? elderId;

  @override
  ConsumerState<MetricHistoryScreen> createState() => _MetricHistoryScreenState();
}

class _MetricHistoryScreenState extends ConsumerState<MetricHistoryScreen> {
  int _days = 7;
  int _shown = 50;

  @override
  Widget build(BuildContext context) {
    final history = ref.watch(metricHistoryProvider((metric: widget.metric, elderId: widget.elderId, days: _days)));
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: Text(history.value?.label ?? 'Health history')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(CareSpacing.screenH - 4, CareSpacing.sm, CareSpacing.screenH - 4, CareSpacing.xl),
          children: [
            SegmentedButton<int>(
              segments: const [ButtonSegment(value: 1, label: Text('Day')), ButtonSegment(value: 7, label: Text('Week')), ButtonSegment(value: 30, label: Text('Month')), ButtonSegment(value: 90, label: Text('3 mo'))],
              selected: {_days},
              onSelectionChanged: (v) => setState(() {
                _days = v.first;
                _shown = 50;
              }),
            ),
            const SizedBox(height: CareSpacing.lg),
            ...history.when(
              loading: () => [const CareInlineLoading()],
              error: (e, _) => [CareErrorState(message: wearableErrorMessage(e))],
              data: (h) => [
                if (h.demoMode) ...[const DemoDataBanner(label: 'DEMO DATA – NOT REAL HEALTH READINGS'), const SizedBox(height: CareSpacing.md)],
                if (h.records.isEmpty)
                  Text('$notAvailableText for this period.', style: text.bodyLarge)
                else ...[
                  Text('${h.records.length} reading${h.records.length == 1 ? '' : 's'}', style: text.titleMedium),
                  for (final r in h.records.take(_shown))
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text('${fmtNumber(r.value, decimals: r.value % 1 == 0 ? 0 : 1)} ${r.unit}', style: text.titleMedium),
                      subtitle: Text(
                        [
                          r.start == r.end ? DateFormat('d MMM, h:mm a').format(r.start) : '${DateFormat('d MMM, h:mm a').format(r.start)} – ${DateFormat.jm().format(r.end)}',
                          if (r.source != null) r.source!,
                          if (r.device != null) r.device!,
                        ].join(' · '),
                      ),
                    ),
                  if (h.records.length > _shown) TextButton(onPressed: () => setState(() => _shown += 50), child: const Text('Show more')),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
