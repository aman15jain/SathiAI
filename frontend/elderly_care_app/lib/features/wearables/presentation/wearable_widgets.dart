import 'dart:math' as math;

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/care_tokens.dart';
import '../domain/wearable_models.dart';

String fmtNumber(double v, {int decimals = 0}) => NumberFormat.decimalPatternDigits(locale: 'en_IN', decimalDigits: decimals).format(v);

String fmtMinutes(double minutes) {
  final h = minutes ~/ 60;
  final m = (minutes % 60).round();
  return h > 0 ? '${h}h ${m}m' : '${m}m';
}

String fmtWhen(DateTime t) {
  final now = DateTime.now();
  final sameDay = t.year == now.year && t.month == now.month && t.day == now.day;
  return sameDay ? 'today ${DateFormat.jm().format(t)}' : DateFormat('d MMM, h:mm a').format(t);
}

/// Shown on every screen and card while the backend is in WEARABLE_DEMO_MODE.
class DemoDataBanner extends StatelessWidget {
  const DemoDataBanner({super.key, required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: label,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: CareSpacing.md, vertical: CareSpacing.sm),
        decoration: BoxDecoration(color: const Color(0xFFFFF3CD), borderRadius: BorderRadius.circular(12), border: Border.all(color: const Color(0xFFE0A100))),
        child: Row(
          children: [
            const Icon(Icons.science_outlined, color: Color(0xFF8A5A00)),
            const SizedBox(width: CareSpacing.sm),
            Expanded(child: Text(label, style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF8A5A00), fontSize: 15))),
          ],
        ),
      ),
    );
  }
}

/// A labelled reading. Missing data says so — it is never drawn as 0.
class MetricTile extends StatelessWidget {
  const MetricTile({super.key, required this.label, this.value, this.unit, this.measuredAt, this.source, this.onTap, this.icon = Icons.monitor_heart_outlined});

  final String label;
  final String? value;
  final String? unit;
  final DateTime? measuredAt;
  final String? source;
  final VoidCallback? onTap;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final missing = value == null;
    return Card(
      margin: const EdgeInsets.only(bottom: CareSpacing.sm),
      child: ListTile(
        onTap: onTap,
        contentPadding: const EdgeInsets.symmetric(horizontal: CareSpacing.lg, vertical: CareSpacing.xs),
        leading: Icon(icon, color: missing ? CareColors.textMuted : CareColors.primary, size: 30),
        title: Text(label, style: text.titleMedium),
        subtitle: Text(
          missing
              ? notAvailableText
              : [
                  measuredAt == null ? 'Recorded today' : 'Measured ${fmtWhen(measuredAt!)}',
                  if (source != null && source!.isNotEmpty) source!,
                ].join(' · '),
          style: text.bodyMedium,
        ),
        trailing: missing
            ? null
            : Text.rich(
                TextSpan(
                  children: [
                    TextSpan(text: value, style: text.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                    if (unit != null) TextSpan(text: ' $unit', style: text.bodyMedium),
                  ],
                ),
              ),
      ),
    );
  }
}

/// Daily bars. A day without data is a dashed placeholder labelled "no data", not a zero bar.
class DailyBarChart extends StatelessWidget {
  const DailyBarChart({super.key, required this.values, required this.labels, this.color = CareColors.primary, this.height = 120});

  final List<double?> values;
  final List<String> labels;
  final Color color;
  final double height;

  @override
  Widget build(BuildContext context) {
    final max = values.whereType<double>().fold<double>(0, math.max);
    final missingDays = values.where((v) => v == null).length;
    return Semantics(
      label: 'Chart of ${values.length} days${missingDays > 0 ? ', $missingDays with no data' : ''}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: height,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final v in values)
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: values.length > 31 ? 0.5 : 2),
                      child: v == null
                          ? Container(height: 6, decoration: BoxDecoration(border: Border.all(color: CareColors.neutral.withValues(alpha: 0.4)), borderRadius: BorderRadius.circular(3)))
                          : FractionallySizedBox(
                              heightFactor: max == 0 ? 0.02 : math.max(0.02, v / max),
                              alignment: Alignment.bottomCenter,
                              child: Container(decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3))),
                            ),
                    ),
                  ),
              ],
            ),
          ),
          if (labels.isNotEmpty) ...[
            const SizedBox(height: 4),
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text(labels.first, style: Theme.of(context).textTheme.bodySmall), Text(labels.last, style: Theme.of(context).textTheme.bodySmall)]),
          ],
          if (missingDays > 0) Text('Outlined bars: no data recorded that day', style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }
}

/// Heart-rate (or any) samples across a day.
class SampleLineChart extends StatelessWidget {
  const SampleLineChart({super.key, required this.points, this.height = 110, this.color = CareColors.danger});
  final List<({DateTime at, double bpm})> points;
  final double height;
  final Color color;

  @override
  Widget build(BuildContext context) {
    if (points.length < 2) return const SizedBox.shrink();
    return Semantics(
      label: 'Heart rate readings today, ${points.length} samples',
      child: SizedBox(height: height, width: double.infinity, child: CustomPaint(painter: _LinePainter(points, color))),
    );
  }
}

class _LinePainter extends CustomPainter {
  _LinePainter(this.points, this.color);
  final List<({DateTime at, double bpm})> points;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final t0 = points.first.at.millisecondsSinceEpoch.toDouble();
    final t1 = points.last.at.millisecondsSinceEpoch.toDouble();
    final lo = points.map((p) => p.bpm).reduce(math.min) - 5;
    final hi = points.map((p) => p.bpm).reduce(math.max) + 5;
    final path = Path();
    for (var i = 0; i < points.length; i++) {
      final x = t1 == t0 ? 0.0 : (points[i].at.millisecondsSinceEpoch - t0) / (t1 - t0) * size.width;
      final y = size.height - (points[i].bpm - lo) / (hi - lo) * size.height;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(path, Paint()
      ..color = color
      ..strokeWidth = 2.5
      ..style = PaintingStyle.stroke);
  }

  @override
  bool shouldRepaint(covariant _LinePainter old) => old.points != points;
}

/// Sleep stages as one proportional bar plus a legend. Unreported stages say so.
class SleepStagesBar extends StatelessWidget {
  const SleepStagesBar({super.key, required this.night});
  final SleepNight night;

  static const _colors = {'Deep': Color(0xFF1F3A93), 'Light': Color(0xFF5C8DEB), 'REM': Color(0xFF8E5CE6), 'Awake': Color(0xFFE6A23C)};

  @override
  Widget build(BuildContext context) {
    final stages = {'Deep': night.deep, 'Light': night.light, 'REM': night.rem, 'Awake': night.awake};
    final known = stages.entries.where((e) => e.value != null && e.value! > 0).toList();
    final total = known.fold<int>(0, (s, e) => s + e.value!);
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (total > 0)
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              height: 22,
              child: Row(children: [for (final e in known) Expanded(flex: e.value!, child: Container(color: _colors[e.key]))]),
            ),
          ),
        const SizedBox(height: CareSpacing.sm),
        Wrap(
          spacing: CareSpacing.md,
          runSpacing: CareSpacing.xs,
          children: [
            for (final e in stages.entries)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(width: 12, height: 12, decoration: BoxDecoration(color: _colors[e.key], shape: BoxShape.circle)),
                  const SizedBox(width: 4),
                  Text('${e.key}: ${e.value == null ? 'not reported' : fmtMinutes(e.value!.toDouble())}', style: text.bodyMedium),
                ],
              ),
          ],
        ),
      ],
    );
  }
}
