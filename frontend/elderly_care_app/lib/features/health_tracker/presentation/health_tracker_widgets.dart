import 'dart:math' as math;

import 'package:intl/intl.dart' hide TextDirection;
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/care_tokens.dart';
import '../../../shared/widgets/care/care_card.dart';
import '../domain/health_tracker_models.dart';

// Building blocks of the Health Tracker page. Colours come from CareColors only; colour is never
// the only signal (every value has a label and a unit), and nothing here judges a value as
// normal or abnormal — chips say where a reading came from and when.

/// Icon and tint of each vital, from the app's palette.
class VitalStyle {
  const VitalStyle(this.icon, this.foreground, this.background);

  final IconData icon;
  final Color foreground;
  final Color background;

  static const _amber = Color(0xFFB7791F);
  static const _amberSoft = Color(0xFFFDF3E1);

  static VitalStyle of(TrackerKind kind) => switch (kind) {
    TrackerKind.bloodPressure => const VitalStyle(Icons.favorite_outline, CareColors.danger, CareColors.dangerSoft),
    TrackerKind.bloodGlucose => const VitalStyle(Icons.water_drop_outlined, CareColors.accentBlue, CareColors.accentBlueSoft),
    TrackerKind.heartRate => const VitalStyle(Icons.monitor_heart_outlined, CareColors.primary, CareColors.primarySoft),
    TrackerKind.bodyTemperature => const VitalStyle(Icons.device_thermostat, _amber, _amberSoft),
    TrackerKind.bloodOxygen => const VitalStyle(Icons.air, CareColors.accentViolet, CareColors.accentVioletSoft),
  };
}

String vitalLabel(AppStrings s, TrackerKind kind) => switch (kind) {
  TrackerKind.bloodPressure => s.vitalBloodPressure,
  TrackerKind.bloodGlucose => s.vitalBloodSugar,
  TrackerKind.heartRate => s.vitalHeartRate,
  TrackerKind.bodyTemperature => s.vitalTemperature,
  TrackerKind.bloodOxygen => s.vitalBloodOxygen,
};

/// The unit shown for a kind. Temperature is shown in °F (stored in °C).
String displayUnit(TrackerKind kind) => switch (kind) {
  TrackerKind.bloodPressure => 'mmHg',
  TrackerKind.bloodGlucose => 'mg/dL',
  TrackerKind.heartRate => 'bpm',
  TrackerKind.bodyTemperature => '°F',
  TrackerKind.bloodOxygen => '%',
};

String _n(double v, {int decimals = 0}) => NumberFormat.decimalPatternDigits(locale: 'en_IN', decimalDigits: decimals).format(v);

/// A stored value as shown on screen (temperature converted to °F, one decimal).
String displayValue(TrackerKind kind, double value) =>
    kind == TrackerKind.bodyTemperature ? _n(celsiusToFahrenheit(value), decimals: 1) : _n(value, decimals: value == value.roundToDouble() ? 0 : 1);

String bloodPressureText(double systolic, double diastolic) => '${_n(systolic)}/${_n(diastolic)}';

/// "9:30 AM", "Yesterday, 9:30 AM" or "12 May, 9:30 AM".
String readingTime(AppStrings s, DateTime t, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final day = DateTime(t.year, t.month, t.day);
  final today = DateTime(n.year, n.month, n.day);
  final time = DateFormat.jm().format(t);
  if (day == today) return time;
  if (day == today.subtract(const Duration(days: 1))) return '${s.yesterday}, $time';
  return '${DateFormat('d MMM').format(t)}, $time';
}

String sourceLabel(AppStrings s, ReadingSource source) => switch (source) {
  ReadingSource.manual => s.sourceManual,
  ReadingSource.device => s.sourceWatch,
  ReadingSource.demo => s.sourceDemo,
};

/// Neutral chip: where a reading came from ("Manual", "Watch", "Demo"). Never a health verdict.
class SourceChip extends StatelessWidget {
  const SourceChip({super.key, required this.source});

  final ReadingSource source;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final (fg, bg, icon) = switch (source) {
      ReadingSource.manual => (CareColors.primaryDark, CareColors.primarySoft, Icons.edit_note),
      ReadingSource.device => (CareColors.accentBlue, CareColors.accentBlueSoft, Icons.watch_outlined),
      ReadingSource.demo => (const Color(0xFF8A5A00), const Color(0xFFFFF3CD), Icons.science_outlined),
    };
    return TrackerChip(label: sourceLabel(s, source), foreground: fg, background: bg, icon: icon);
  }
}

class TrackerChip extends StatelessWidget {
  const TrackerChip({super.key, required this.label, required this.foreground, required this.background, this.icon});

  final String label;
  final Color foreground;
  final Color background;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(CareRadius.pill)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[Icon(icon, size: 14, color: foreground), const SizedBox(width: 4)],
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: foreground),
          ),
        ),
      ],
    ),
  );
}

/// Rounded pastel icon square used across the page.
class TrackerIcon extends StatelessWidget {
  const TrackerIcon({super.key, required this.style, this.size = 44});

  final VitalStyle style;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(color: style.background, borderRadius: BorderRadius.circular(size * 0.3)),
    child: Icon(style.icon, color: style.foreground, size: size * 0.55),
  );
}

/// One vital: icon, label, latest value with unit, and where/when it was recorded.
class VitalCard extends StatelessWidget {
  const VitalCard({super.key, required this.kind, this.value, this.measuredAt, this.source, this.onTap});

  final TrackerKind kind;

  /// Already formatted ("120/80", "98.4"); null when nothing has been recorded.
  final String? value;
  final DateTime? measuredAt;
  final ReadingSource? source;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final text = Theme.of(context).textTheme;
    final style = VitalStyle.of(kind);
    final label = vitalLabel(s, kind);
    final unit = displayUnit(kind);
    final when = measuredAt == null ? null : readingTime(s, measuredAt!);
    final semantics = value == null
        ? '$label: ${s.noReadingYet}'
        : '$label: $value $unit${source == null ? '' : ', ${sourceLabel(s, source!)}'}${when == null ? '' : ', $when'}';

    return CareCard(
      padding: const EdgeInsets.all(CareSpacing.md + 2),
      onTap: onTap,
      semanticLabel: semantics,
      // Tappable: CareCard announces [semantics] as a button. Otherwise the card reads as one label.
      child: Semantics(
        label: onTap == null ? semantics : null,
        excludeSemantics: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                TrackerIcon(style: style, size: 40),
                const SizedBox(width: CareSpacing.sm),
                Expanded(
                  child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis, style: CareText.tileLabel.copyWith(fontSize: 15)),
                ),
              ],
            ),
            const SizedBox(height: CareSpacing.md),
            if (value == null)
              Text(s.noReadingYet, style: text.bodyMedium?.copyWith(color: CareColors.textMuted))
            else
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: value,
                        style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: CareColors.textDark, letterSpacing: -0.4),
                      ),
                      TextSpan(
                        text: ' $unit',
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: CareColors.textMuted),
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: CareSpacing.sm),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (source != null) SourceChip(source: source!),
                if (when != null) Text(when, style: const TextStyle(fontSize: 12.5, color: CareColors.textMuted)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// A line/area chart of daily averages. Days without readings are gaps, never zero. Tap or drag
/// to see a day's values in a tooltip. Blood pressure draws two lines (systolic, diastolic).
class TrendChart extends StatefulWidget {
  const TrendChart({super.key, required this.kind, required this.points, this.height = 220});

  final TrackerKind kind;
  final List<TrendPoint> points;
  final double height;

  @override
  State<TrendChart> createState() => _TrendChartState();
}

class _TrendChartState extends State<TrendChart> {
  int? _selected;

  @override
  void didUpdateWidget(covariant TrendChart old) {
    super.didUpdateWidget(old);
    if (old.kind != widget.kind || old.points.length != widget.points.length) _selected = null;
  }

  List<double?> _series(int i) => [
    for (final p in widget.points)
      i == 0 ? (widget.kind == TrackerKind.bodyTemperature && p.value != null ? celsiusToFahrenheit(p.value!) : p.value) : p.second,
  ];

  void _pick(Offset at, double width) {
    final n = widget.points.length;
    if (n == 0) return;
    final plot = width - _TrendPainter.left - _TrendPainter.right;
    final i = n == 1 ? 0 : ((at.dx - _TrendPainter.left) / plot * (n - 1)).round().clamp(0, n - 1);
    if (i != _selected) setState(() => _selected = i);
  }

  String _tooltip(AppStrings s, int i) {
    final p = widget.points[i];
    final date = DateFormat('d MMM').format(p.date);
    if (p.value == null) return '$date\n${s.noReadingYet}';
    final unit = displayUnit(widget.kind);
    if (widget.kind == TrackerKind.bloodPressure) {
      return '$date\n${p.second == null ? _n(p.value!) : bloodPressureText(p.value!, p.second!)} $unit';
    }
    return '$date\n${displayValue(widget.kind, p.value!)} $unit';
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final bp = widget.kind == TrackerKind.bloodPressure;
    final primary = bp ? CareColors.danger : CareColors.primary;
    final series = [_series(0), if (bp) _series(1)];
    final recorded = widget.points.where((p) => p.value != null).length;
    final label = vitalLabel(s, widget.kind);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          label:
              '$label, ${s.dailyAverage}. $recorded / ${widget.points.length}. '
              '${[for (var i = 0; i < widget.points.length; i++)
                if (widget.points[i].value != null) _tooltip(s, i).replaceAll('\n', ' ')].join('; ')}',
          child: ExcludeSemantics(
            child: LayoutBuilder(
              builder: (context, c) => GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (d) => _pick(d.localPosition, c.maxWidth),
                onHorizontalDragUpdate: (d) => _pick(d.localPosition, c.maxWidth),
                child: SizedBox(
                  key: const Key('health-trend-chart'),
                  height: widget.height,
                  width: c.maxWidth,
                  child: CustomPaint(
                    painter: _TrendPainter(
                      dates: [for (final p in widget.points) p.date],
                      series: series,
                      colors: [primary, if (bp) CareColors.accentBlue],
                      selected: _selected,
                      tooltip: _selected == null ? null : _tooltip(s, _selected!),
                      decimals: widget.kind == TrackerKind.bodyTemperature ? 1 : 0,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        if (bp) ...[
          const SizedBox(height: CareSpacing.sm),
          Wrap(
            spacing: CareSpacing.lg,
            children: [
              _Legend(color: CareColors.danger, label: s.systolicShort),
              _Legend(color: CareColors.accentBlue, label: s.diastolicShort),
            ],
          ),
        ],
      ],
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.color, required this.label});
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 14,
        height: 4,
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2)),
      ),
      const SizedBox(width: 6),
      Text(
        label,
        style: const TextStyle(fontSize: 13, color: CareColors.textMuted, fontWeight: FontWeight.w600),
      ),
    ],
  );
}

class _TrendPainter extends CustomPainter {
  _TrendPainter({required this.dates, required this.series, required this.colors, required this.selected, required this.tooltip, required this.decimals});

  static const left = 40.0;
  static const right = 12.0;
  static const top = 12.0;
  static const bottom = 26.0;

  final List<DateTime> dates;
  final List<List<double?>> series;
  final List<Color> colors;
  final int? selected;
  final String? tooltip;
  final int decimals;

  TextPainter _text(String s, {double size = 11, Color color = CareColors.textMuted, FontWeight weight = FontWeight.w500}) => TextPainter(
    text: TextSpan(
      text: s,
      style: TextStyle(fontSize: size, color: color, fontWeight: weight),
    ),
    textDirection: TextDirection.ltr,
  )..layout();

  @override
  void paint(Canvas canvas, Size size) {
    final n = dates.length;
    if (n == 0) return;
    final values = [for (final s in series) ...s.whereType<double>()];
    final plotW = size.width - left - right;
    final plotH = size.height - top - bottom;
    var lo = values.isEmpty ? 0.0 : values.reduce(math.min);
    var hi = values.isEmpty ? 1.0 : values.reduce(math.max);
    final pad = math.max((hi - lo) * 0.15, decimals > 0 ? 0.5 : 4.0);
    lo -= pad;
    hi += pad;
    double x(int i) => left + (n == 1 ? plotW / 2 : i * plotW / (n - 1));
    double y(double v) => top + plotH - (v - lo) / (hi - lo) * plotH;

    // Grid and y labels.
    final grid = Paint()
      ..color = CareColors.neutralSoft
      ..strokeWidth = 1;
    for (var g = 0; g <= 3; g++) {
      final v = lo + (hi - lo) * g / 3;
      final gy = y(v);
      canvas.drawLine(Offset(left, gy), Offset(size.width - right, gy), grid);
      final t = _text(v.toStringAsFixed(decimals));
      t.paint(canvas, Offset(left - t.width - 6, gy - t.height / 2));
    }

    // X labels: as many dates as fit.
    final step = math.max(1, (n * 46 / plotW).ceil());
    for (var i = 0; i < n; i += step) {
      final t = _text(DateFormat('d MMM').format(dates[i]));
      final tx = (x(i) - t.width / 2).clamp(0.0, size.width - t.width);
      t.paint(canvas, Offset(tx, size.height - bottom + 8));
    }

    // Lines: only between consecutive days that both have a reading (gaps stay gaps).
    for (var s = 0; s < series.length; s++) {
      final data = series[s];
      final line = Paint()
        ..color = colors[s]
        ..strokeWidth = 2.6
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      var i = 0;
      while (i < n) {
        if (data[i] == null) {
          i++;
          continue;
        }
        var j = i;
        while (j + 1 < n && data[j + 1] != null) {
          j++;
        }
        if (j > i) {
          final path = Path()..moveTo(x(i), y(data[i]!));
          for (var k = i + 1; k <= j; k++) {
            path.lineTo(x(k), y(data[k]!));
          }
          if (s == 0) {
            final area = Path.from(path)
              ..lineTo(x(j), top + plotH)
              ..lineTo(x(i), top + plotH)
              ..close();
            canvas.drawPath(
              area,
              Paint()
                ..shader = LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [colors[0].withValues(alpha: 0.22), colors[0].withValues(alpha: 0.02)],
                ).createShader(Rect.fromLTWH(left, top, plotW, plotH)),
            );
          }
          canvas.drawPath(path, line);
        }
        for (var k = i; k <= j; k++) {
          canvas.drawCircle(Offset(x(k), y(data[k]!)), 3.2, Paint()..color = colors[s]);
          canvas.drawCircle(Offset(x(k), y(data[k]!)), 1.6, Paint()..color = Colors.white);
        }
        i = j + 1;
      }
    }

    // Selection and tooltip.
    final sel = selected;
    if (sel != null && sel < n) {
      final sx = x(sel);
      canvas.drawLine(
        Offset(sx, top),
        Offset(sx, top + plotH),
        Paint()
          ..color = CareColors.textMuted.withValues(alpha: 0.4)
          ..strokeWidth = 1.2,
      );
      for (var s = 0; s < series.length; s++) {
        final v = series[s][sel];
        if (v == null) continue;
        canvas.drawCircle(Offset(sx, y(v)), 6.5, Paint()..color = Colors.white);
        canvas.drawCircle(Offset(sx, y(v)), 5, Paint()..color = colors[s]);
      }
      if (tooltip != null) {
        final lines = tooltip!.split('\n');
        final t1 = _text(lines.first, size: 12, color: Colors.white70);
        final t2 = _text(lines.length > 1 ? lines[1] : '', size: 14, color: Colors.white, weight: FontWeight.w800);
        final w = math.max(t1.width, t2.width) + 20;
        final h = t1.height + t2.height + 14;
        final anchorY = series.first[sel] == null ? top + plotH / 2 : y(series.first[sel]!);
        final tx = (sx - w / 2).clamp(0.0, size.width - w);
        final ty = (anchorY - h - 12).clamp(0.0, size.height - h);
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(tx, ty, w, h), const Radius.circular(10)), Paint()..color = CareColors.primaryDeepest);
        t1.paint(canvas, Offset(tx + 10, ty + 6));
        t2.paint(canvas, Offset(tx + 10, ty + 8 + t1.height));
      }
    }
  }

  @override
  bool shouldRepaint(covariant _TrendPainter old) =>
      old.selected != selected || old.tooltip != tooltip || old.series != series || old.dates != dates || old.colors != colors;
}

/// One Recent Health Logs row: icon, kind, value, source chip, time, and ⋮ when editable.
class HealthLogTile extends StatelessWidget {
  const HealthLogTile({super.key, required this.log, this.onEdit, this.onDelete, this.showDate = false});

  final HealthLog log;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;
  final bool showDate;

  String _value() {
    if (log.kind == TrackerKind.bloodPressure && log.systolic != null && log.diastolic != null) {
      return '${bloodPressureText(log.systolic!, log.diastolic!)} ${displayUnit(log.kind)}';
    }
    return log.value == null ? '—' : '${displayValue(log.kind, log.value!)} ${displayUnit(log.kind)}';
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final style = VitalStyle.of(log.kind);
    final when = showDate ? readingTime(s, log.measuredAt) : DateFormat.jm().format(log.measuredAt);
    final by = log.enteredBy?.isCaregiver == true && (log.enteredBy?.name?.isNotEmpty ?? false) ? s.addedByName(log.enteredBy!.name!) : null;
    final canChange = log.editable && (onEdit != null || onDelete != null);
    final note = log.note?.trim().isEmpty ?? true ? null : log.note!.trim();

    return Semantics(
      container: true,
      label: '${vitalLabel(s, log.kind)}, ${_value()}, ${sourceLabel(s, log.source)}, $when${by == null ? '' : ', $by'}${note == null ? '' : ', $note'}',
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: CareSpacing.sm),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ExcludeSemantics(child: TrackerIcon(style: style, size: 40)),
            const SizedBox(width: CareSpacing.md),
            Expanded(
              child: ExcludeSemantics(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(vitalLabel(s, log.kind), style: CareText.tileLabel),
                    const SizedBox(height: 2),
                    Text(
                      _value(),
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: CareColors.textDark),
                    ),
                    if (note != null || by != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        [?note, ?by].join(' · '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13.5, color: CareColors.textMuted),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(width: CareSpacing.sm),
            ExcludeSemantics(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  SourceChip(source: log.source),
                  const SizedBox(height: 6),
                  Text(when, style: const TextStyle(fontSize: 13, color: CareColors.textMuted)),
                ],
              ),
            ),
            if (canChange)
              PopupMenuButton<String>(
                key: Key('log-menu-${log.id}'),
                tooltip: s.moreOptions,
                icon: const Icon(Icons.more_vert, color: CareColors.textMuted),
                onSelected: (v) => v == 'edit' ? onEdit?.call() : onDelete?.call(),
                itemBuilder: (_) => [
                  if (onEdit != null) PopupMenuItem(value: 'edit', child: Text(s.edit)),
                  if (onDelete != null)
                    PopupMenuItem(
                      value: 'delete',
                      child: Text(s.deleteReading, style: const TextStyle(color: CareColors.danger)),
                    ),
                ],
              )
            else
              const SizedBox(width: CareSpacing.sm),
          ],
        ),
      ),
    );
  }
}

/// A heading inside a page section: title with an optional trailing widget.
class TrackerSectionTitle extends StatelessWidget {
  const TrackerSectionTitle({super.key, required this.title, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: CareSizes.minTouch),
    child: Row(
      children: [
        Expanded(
          child: Semantics(header: true, child: Text(title, style: CareText.cardTitle)),
        ),
        ?trailing,
      ],
    ),
  );
}
