import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../shared/widgets/components.dart';

/// How a [SeriesChart] draws its series.
enum SeriesChartKind {
  /// One column per series, side by side within an interval.
  column,
  line,

  /// One column per interval, with the series on top of each other.
  stacked,
}

class ChartSeries {
  const ChartSeries({
    required this.label,
    required this.color,
    required this.values,
    this.dashed = false,
  });

  final String label;
  final Color color;

  /// One value per interval. Values below zero are drawn as zero.
  final List<int> values;

  /// Drawn with a dashed line, for a period that is only compared with.
  final bool dashed;
}

/// Columns, lines or stacked columns over the same intervals, with a value
/// axis and interval labels that thin out when space is short. Tapping
/// selects an interval; the caller shows what it holds.
class SeriesChart extends StatelessWidget {
  const SeriesChart({
    super.key,
    required this.kind,
    required this.labels,
    required this.series,
    required this.formatValue,
    required this.semanticLabel,
    this.selectedIndex,
    this.onSelected,
    this.wholeNumbers = false,
    this.height = 200,
  });

  final SeriesChartKind kind;

  /// One label per interval.
  final List<String> labels;
  final List<ChartSeries> series;

  /// Wording of a value on the axis.
  final String Function(int value) formatValue;

  /// What the chart shows, for screen readers.
  final String semanticLabel;
  final int? selectedIndex;
  final ValueChanged<int>? onSelected;

  /// Keeps the axis on whole numbers, for counts.
  final bool wholeNumbers;
  final double height;

  int get _peak {
    var peak = 0;
    for (var index = 0; index < labels.length; index++) {
      var stack = 0;
      for (final item in series) {
        final value = index < item.values.length
            ? math.max(item.values[index], 0)
            : 0;
        stack += value;
        if (kind != SeriesChartKind.stacked) peak = math.max(peak, value);
      }
      if (kind == SeriesChartKind.stacked) peak = math.max(peak, stack);
    }
    return peak;
  }

  /// The next round number at or above [value].
  static int roundUp(int value, {bool wholeNumbers = false}) {
    if (value <= 0) return wholeNumbers ? 2 : 1;
    final magnitude = math
        .pow(10, (math.log(value) / math.ln10).floor())
        .toDouble();
    final steps = wholeNumbers
        ? const [2, 4, 6, 8, 10, 20]
        : const [1, 2, 3, 4, 5, 6, 8, 10];
    for (final step in steps) {
      final candidate = (step * magnitude).ceil();
      if (candidate >= value) return candidate;
    }
    return (10 * magnitude).ceil();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final labelStyle = theme.textTheme.labelSmall!.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final top = roundUp(_peak, wholeNumbers: wholeNumbers);
    return Semantics(
      label: semanticLabel,
      container: true,
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final geometry = _SeriesGeometry(
              size: Size(constraints.maxWidth, height),
              count: labels.length,
              top: top,
              ticks: [
                for (final tick in [0, top ~/ 2, top])
                  _text(formatValue(tick), labelStyle),
              ],
              labelHeight: _text('0', labelStyle).height,
            );
            return RepaintBoundary(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: onSelected == null
                    ? null
                    : (details) {
                        final index = geometry.indexAt(details.localPosition);
                        if (index != null) onSelected!(index);
                      },
                child: ExcludeSemantics(
                  child: CustomPaint(
                    painter: _SeriesPainter(
                      geometry: geometry,
                      kind: kind,
                      labels: labels,
                      series: series,
                      selectedIndex: selectedIndex,
                      labelStyle: labelStyle,
                      gridColor: theme.colorScheme.outlineVariant,
                      guideColor: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

TextPainter _text(String text, TextStyle style) => TextPainter(
  text: TextSpan(text: text, style: style),
  textDirection: TextDirection.ltr,
  maxLines: 1,
)..layout();

class _SeriesGeometry {
  _SeriesGeometry({
    required Size size,
    required this.count,
    required this.top,
    required this.ticks,
    required double labelHeight,
  }) {
    final gutter = ticks.fold(0.0, (w, tick) => math.max(w, tick.width)) + 8;
    plot = Rect.fromLTRB(
      math.min(gutter, size.width / 2),
      labelHeight / 2 + 2,
      size.width,
      math.max(size.height - labelHeight - 6, labelHeight),
    );
    slot = count == 0 ? plot.width : plot.width / count;
  }

  final int count;
  final int top;

  /// Labels of the value axis, lowest first.
  final List<TextPainter> ticks;
  late final Rect plot;

  /// Width of one interval.
  late final double slot;

  double x(int index) => plot.left + slot * (index + 0.5);

  double y(num value) =>
      plot.bottom - plot.height * (value / top).clamp(0.0, 1.0);

  int? indexAt(Offset position) => count == 0
      ? null
      : ((position.dx - plot.left) / slot).floor().clamp(0, count - 1);
}

class _SeriesPainter extends CustomPainter {
  _SeriesPainter({
    required this.geometry,
    required this.kind,
    required this.labels,
    required this.series,
    required this.selectedIndex,
    required this.labelStyle,
    required this.gridColor,
    required this.guideColor,
  });

  static const double _maxColumn = 44;

  final _SeriesGeometry geometry;
  final SeriesChartKind kind;
  final List<String> labels;
  final List<ChartSeries> series;
  final int? selectedIndex;
  final TextStyle labelStyle;
  final Color gridColor;
  final Color guideColor;

  int _value(ChartSeries item, int index) =>
      index < item.values.length ? math.max(item.values[index], 0) : 0;

  Color _shade(Color color, int index) =>
      selectedIndex == null || selectedIndex == index
      ? color
      : color.withValues(alpha: 0.4);

  @override
  void paint(Canvas canvas, Size size) {
    final plot = geometry.plot;
    final grid = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    for (final (position, tick) in geometry.ticks.indexed) {
      final y = plot.bottom - plot.height * position / 2;
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), grid);
      tick.paint(
        canvas,
        Offset(plot.left - tick.width - 8, y - tick.height / 2),
      );
    }
    if (geometry.count == 0) return;

    switch (kind) {
      case SeriesChartKind.column:
        _paintColumns(canvas);
      case SeriesChartKind.stacked:
        _paintStacks(canvas);
      case SeriesChartKind.line:
        _paintLines(canvas);
    }
    _paintLabels(canvas, size);
  }

  void _column(Canvas canvas, Rect rect, Color color) {
    final radius = Radius.circular(math.min(4, rect.width / 2));
    canvas.drawRRect(
      RRect.fromRectAndCorners(rect, topLeft: radius, topRight: radius),
      Paint()..color = color,
    );
  }

  void _paintColumns(Canvas canvas) {
    if (series.isEmpty) return;
    final group = math.min(
      geometry.slot * 0.72,
      _maxColumn * series.length.toDouble(),
    );
    final width = group / series.length;
    for (var index = 0; index < geometry.count; index++) {
      final left = geometry.x(index) - group / 2;
      for (final (position, item) in series.indexed) {
        final value = _value(item, index);
        if (value == 0) continue;
        _column(
          canvas,
          Rect.fromLTRB(
            left + width * position + (series.length > 1 ? 0.5 : 0),
            geometry.y(value),
            left + width * (position + 1) - (series.length > 1 ? 0.5 : 0),
            geometry.plot.bottom,
          ),
          _shade(item.color, index),
        );
      }
    }
  }

  void _paintStacks(Canvas canvas) {
    final width = math.min(geometry.slot * 0.72, _maxColumn);
    for (var index = 0; index < geometry.count; index++) {
      var base = 0;
      for (final item in series) {
        final value = _value(item, index);
        if (value == 0) continue;
        canvas.drawRect(
          Rect.fromLTRB(
            geometry.x(index) - width / 2,
            geometry.y(base + value),
            geometry.x(index) + width / 2,
            geometry.y(base),
          ),
          Paint()..color = _shade(item.color, index),
        );
        base += value;
      }
    }
  }

  void _paintLines(Canvas canvas) {
    final selected = selectedIndex;
    if (selected != null && selected < geometry.count) {
      canvas.drawLine(
        Offset(geometry.x(selected), geometry.plot.top),
        Offset(geometry.x(selected), geometry.plot.bottom),
        Paint()
          ..color = guideColor.withValues(alpha: 0.5)
          ..strokeWidth = 1,
      );
    }
    for (final item in series) {
      final points = [
        for (var index = 0; index < geometry.count; index++)
          if (index < item.values.length)
            Offset(geometry.x(index), geometry.y(_value(item, index))),
      ];
      if (points.isEmpty) continue;
      final stroke = Paint()
        ..color = item.color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round;
      final path = Path()..moveTo(points.first.dx, points.first.dy);
      for (final point in points.skip(1)) {
        path.lineTo(point.dx, point.dy);
      }
      if (item.dashed) {
        for (final metric in path.computeMetrics()) {
          for (var start = 0.0; start < metric.length; start += 9) {
            canvas.drawPath(
              metric.extractPath(start, math.min(start + 5, metric.length)),
              stroke,
            );
          }
        }
      } else {
        canvas.drawPath(path, stroke);
      }
      // Dots only where they do not run into each other.
      final dots = geometry.slot >= 12 || points.length == 1;
      for (final (index, point) in points.indexed) {
        if (index == selected) {
          canvas.drawCircle(point, 4.5, Paint()..color = item.color);
        } else if (dots && !item.dashed) {
          canvas.drawCircle(point, 2.5, Paint()..color = item.color);
        }
      }
    }
  }

  void _paintLabels(Canvas canvas, Size size) {
    final painters = [for (final label in labels) _text(label, labelStyle)];
    final widest = painters.fold(0.0, (w, label) => math.max(w, label.width));
    final step = math.max(1, ((widest + 10) / geometry.slot).ceil());
    // Counting from the end keeps the latest interval labelled.
    for (var index = painters.length - 1; index >= 0; index -= step) {
      final label = painters[index];
      final selected = index == selectedIndex;
      final painter = selected
          ? _text(
              labels[index],
              labelStyle.copyWith(fontWeight: FontWeight.w700),
            )
          : label;
      final left = (geometry.x(index) - painter.width / 2)
          .clamp(0.0, math.max(0.0, size.width - painter.width))
          .toDouble();
      painter.paint(canvas, Offset(left, size.height - painter.height));
    }
  }

  @override
  bool shouldRepaint(_SeriesPainter oldDelegate) => true;
}

/// What the colours of a chart with several series stand for.
class ChartLegend extends StatelessWidget {
  const ChartLegend({super.key, required this.series});

  final List<ChartSeries> series;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelMedium;
    return Wrap(
      spacing: 14,
      runSpacing: 4,
      children: [
        for (final item in series)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: item.dashed ? 14 : 10,
                height: item.dashed ? 3 : 10,
                decoration: BoxDecoration(
                  color: item.color,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  item.label,
                  style: style,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
      ],
    );
  }
}

class DonutSlice {
  const DonutSlice({required this.value, required this.color});

  final int value;
  final Color color;
}

/// Shares of a whole as a ring. Colour is never the only key: the caller
/// lists names, amounts and shares next to it.
class DonutChart extends StatelessWidget {
  const DonutChart({
    super.key,
    required this.slices,
    required this.semanticLabel,
    this.selectedIndex,
    this.onSelected,
    this.center,
    this.size = 180,
  });

  final List<DonutSlice> slices;
  final String semanticLabel;
  final int? selectedIndex;

  /// Called with the tapped slice, or null for a tap beside the ring.
  final ValueChanged<int?>? onSelected;

  /// Shown in the hole of the ring.
  final Widget? center;
  final double size;

  @override
  Widget build(BuildContext context) {
    final painter = _DonutPainter(
      slices: slices,
      selectedIndex: selectedIndex,
      trackColor: Theme.of(context).colorScheme.surfaceContainerHighest,
    );
    return Semantics(
      label: semanticLabel,
      container: true,
      child: SizedBox.square(
        dimension: size,
        child: Stack(
          alignment: Alignment.center,
          children: [
            RepaintBoundary(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: onSelected == null
                    ? null
                    : (details) => onSelected!(
                        painter.indexAt(
                          details.localPosition,
                          Size.square(size),
                        ),
                      ),
                child: ExcludeSemantics(
                  child: CustomPaint(size: Size.square(size), painter: painter),
                ),
              ),
            ),
            if (center != null)
              IgnorePointer(
                child: SizedBox.square(
                  dimension: size * 0.56,
                  child: FittedBox(fit: BoxFit.scaleDown, child: center),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _DonutPainter extends CustomPainter {
  _DonutPainter({
    required this.slices,
    required this.selectedIndex,
    required this.trackColor,
  });

  static const double _gap = 0.035;

  final List<DonutSlice> slices;
  final int? selectedIndex;
  final Color trackColor;

  int get _total =>
      slices.fold(0, (sum, slice) => sum + math.max(slice.value, 0));

  static double _thickness(Size size) => size.shortestSide * 0.15;

  /// Start angle and sweep of every slice, clockwise from the top.
  List<(double, double)> get _arcs {
    final total = _total;
    final arcs = <(double, double)>[];
    var start = -math.pi / 2;
    for (final slice in slices) {
      final sweep = total == 0
          ? 0.0
          : math.max(slice.value, 0) / total * 2 * math.pi;
      arcs.add((start, sweep));
      start += sweep;
    }
    return arcs;
  }

  int? indexAt(Offset position, Size size) {
    final offset = position - size.center(Offset.zero);
    final thickness = _thickness(size);
    final radius = size.shortestSide / 2 - thickness / 2 - 4;
    if ((offset.distance - radius).abs() > thickness) return null;
    final angle =
        (math.atan2(offset.dy, offset.dx) + math.pi / 2) % (2 * math.pi);
    for (final (index, (start, sweep)) in _arcs.indexed) {
      final from = start + math.pi / 2;
      if (sweep > 0 && angle >= from && angle < from + sweep) return index;
    }
    return null;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final thickness = _thickness(size);
    final rect = Rect.fromCircle(
      center: size.center(Offset.zero),
      radius: size.shortestSide / 2 - thickness / 2 - 4,
    );
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = thickness;
    if (_total == 0) {
      canvas.drawArc(rect, 0, 2 * math.pi, false, paint..color = trackColor);
      return;
    }
    final several = slices.where((slice) => slice.value > 0).length > 1;
    for (final (index, (start, sweep)) in _arcs.indexed) {
      if (sweep <= 0) continue;
      final gap = several ? math.min(_gap, sweep / 3) : 0.0;
      final selected = index == selectedIndex;
      canvas.drawArc(
        rect,
        start + gap / 2,
        sweep - gap,
        false,
        paint
          ..strokeWidth = selected ? thickness + 6 : thickness
          ..color = selectedIndex == null || selected
              ? slices[index].color
              : slices[index].color.withValues(alpha: 0.4),
      );
    }
  }

  @override
  bool shouldRepaint(_DonutPainter oldDelegate) => true;
}

class RankedBar {
  const RankedBar({
    required this.id,
    required this.label,
    required this.color,
    required this.value,
    required this.fraction,
    this.icon,
    this.hint,
  });

  final String id;
  final String label;
  final Color color;

  /// The figures of the row, such as `₹800 · 29%`.
  final String value;

  /// Length of the bar, 0 to 1.
  final double fraction;
  final IconData? icon;

  /// A second line under the label.
  final String? hint;
}

/// A ranked horizontal bar chart: name and exact figures in words, with a
/// bar for comparing at a glance.
class RankedBars extends StatelessWidget {
  const RankedBars({
    super.key,
    required this.bars,
    this.onTap,
    this.selectedId,
  });

  final List<RankedBar> bars;
  final ValueChanged<String>? onTap;
  final String? selectedId;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      children: [
        for (final bar in bars)
          Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: onTap == null ? null : () => onTap!(bar.id),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  color: bar.id == selectedId
                      ? scheme.secondaryContainer.withValues(alpha: 0.6)
                      : null,
                ),
                child: Row(
                  children: [
                    if (bar.icon != null) ...[
                      Icon(bar.icon, color: bar.color, size: 22),
                      const SizedBox(width: 12),
                    ] else ...[
                      Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: bar.color,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 10),
                    ],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  bar.label,
                                  style: theme.textTheme.bodyMedium,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                bar.value,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                          if (bar.hint != null)
                            Text(
                              bar.hint!,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          const SizedBox(height: 6),
                          AnimatedBar(
                            fraction: bar.fraction,
                            color: bar.color,
                            height: 6,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
