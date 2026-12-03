import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../models/financial_analytics.dart';
import '../utils/formatters.dart';
import 'sample_a.dart';

class FinancialPeriodHeader extends StatelessWidget {
  final FinancialDateRange range;
  final DateTime? asOf;
  final bool busy;
  final VoidCallback onPickRange;
  final VoidCallback onRefresh;

  const FinancialPeriodHeader({
    super.key,
    required this.range,
    required this.onPickRange,
    required this.onRefresh,
    this.asOf,
    this.busy = false,
  });

  @override
  Widget build(BuildContext context) => ACard(
    child: Row(
      children: [
        Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: busy ? null : onPickRange,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Kỳ báo cáo',
                    style: TextStyle(
                      fontSize: 12,
                      color: Color(0xFF64748B),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${DateTimeFormatter.formatDate(range.from)} – '
                    '${DateTimeFormatter.formatDate(range.to)}',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  Text(
                    'Gom theo ${_groupLabel(range.groupBy)}'
                    '${asOf == null ? '' : ' · Cập nhật ${formatVietnamDateTime(asOf!)}'}',
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: Color(0xFF64748B),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        IconButton(
          tooltip: 'Chọn khoảng ngày',
          onPressed: busy ? null : onPickRange,
          icon: const Icon(LucideIcons.calendarRange, size: 19),
        ),
        IconButton(
          tooltip: 'Làm mới',
          onPressed: busy ? null : onRefresh,
          icon: busy
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(LucideIcons.refreshCw, size: 19),
        ),
      ],
    ),
  );

  static String _groupLabel(CashflowGroupBy group) => switch (group) {
    CashflowGroupBy.day => 'ngày',
    CashflowGroupBy.week => 'tuần',
    CashflowGroupBy.month => 'tháng',
    CashflowGroupBy.year => 'năm',
  };
}

class FinancialKpi {
  final String label;
  final num value;
  final Color color;
  final String? note;
  const FinancialKpi(this.label, this.value, this.color, {this.note});
}

class FinancialKpiGrid extends StatelessWidget {
  final List<FinancialKpi> items;
  const FinancialKpiGrid({super.key, required this.items});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final columns = constraints.maxWidth >= 720
          ? 4
          : constraints.maxWidth >= 420
          ? 3
          : 2;
      const gap = 10.0;
      final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final item in items)
            SizedBox(
              width: width,
              child: ACard(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: Color(0xFF64748B),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        CurrencyFormatter.format(item.value),
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w900,
                          color: item.color,
                        ),
                      ),
                    ),
                    if (item.note != null) ...[
                      const SizedBox(height: 3),
                      Text(
                        item.note!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 10.5,
                          color: Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
        ],
      );
    },
  );
}

class FinancialErrorPanel extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const FinancialErrorPanel({
    super.key,
    required this.message,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) => ACard(
    color: const Color(0xFFFEF2F2),
    child: Column(
      children: [
        const Icon(LucideIcons.triangleAlert, color: Color(0xFFDC2626)),
        const SizedBox(height: 8),
        Text(message, textAlign: TextAlign.center),
        const SizedBox(height: 8),
        OutlinedButton(onPressed: onRetry, child: const Text('Thử lại')),
      ],
    ),
  );
}

class FinancialSectionTitle extends StatelessWidget {
  final String title;
  final String? subtitle;
  const FinancialSectionTitle(this.title, {super.key, this.subtitle});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 18, bottom: 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
        ),
        if (subtitle != null)
          Text(
            subtitle!,
            style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
          ),
      ],
    ),
  );
}

class FinancialTimelineChart extends StatelessWidget {
  final List<Map<String, dynamic>> points;
  final List<FinancialChartSeries> series;
  const FinancialTimelineChart({
    super.key,
    required this.points,
    required this.series,
  });

  @override
  Widget build(BuildContext context) {
    if (points.isEmpty) {
      return const ACard(
        child: Text(
          'Chưa có dữ liệu biểu đồ trong kỳ.',
          style: SampleA.caption,
        ),
      );
    }
    final values = [
      for (final point in points)
        for (final item in series) _number(point[item.key]),
    ];
    return ACard(
      child: Column(
        children: [
          SizedBox(
            height: 190,
            width: double.infinity,
            child: CustomPaint(
              painter: _FinancialChartPainter(
                points: points,
                series: series,
                maximum: values.fold<num>(0, math.max),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 6,
            children: [
              for (final item in series)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 9,
                      height: 9,
                      decoration: BoxDecoration(
                        color: item.color,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 5),
                    Text(item.label, style: const TextStyle(fontSize: 11.5)),
                  ],
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class FinancialChartSeries {
  final String key;
  final String label;
  final Color color;
  const FinancialChartSeries(this.key, this.label, this.color);
}

class _FinancialChartPainter extends CustomPainter {
  final List<Map<String, dynamic>> points;
  final List<FinancialChartSeries> series;
  final num maximum;
  const _FinancialChartPainter({
    required this.points,
    required this.series,
    required this.maximum,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final plot = Rect.fromLTWH(8, 8, size.width - 16, size.height - 24);
    final gridPaint = Paint()
      ..color = const Color(0xFFE2E8F0)
      ..strokeWidth = 1;
    for (var i = 0; i <= 4; i++) {
      final y = plot.top + plot.height * i / 4;
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), gridPaint);
    }
    if (points.length < 2 || maximum <= 0) return;
    for (final item in series) {
      final path = Path();
      for (var i = 0; i < points.length; i++) {
        final x = plot.left + plot.width * i / (points.length - 1);
        final value = _number(points[i][item.key]);
        final y = plot.bottom - plot.height * value / maximum;
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = item.color
          ..strokeWidth = 2.2
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _FinancialChartPainter oldDelegate) =>
      oldDelegate.points != points || oldDelegate.maximum != maximum;
}

num _number(dynamic value) =>
    value is num ? value : num.tryParse(value?.toString() ?? '') ?? 0;

String formatVietnamDateTime(DateTime value) {
  final vietnam = value.isUtc
      ? value.add(const Duration(hours: 7))
      : value.toUtc().add(const Duration(hours: 7));
  final hour = vietnam.hour.toString().padLeft(2, '0');
  final minute = vietnam.minute.toString().padLeft(2, '0');
  final day = vietnam.day.toString().padLeft(2, '0');
  final month = vietnam.month.toString().padLeft(2, '0');
  return '$hour:$minute $day/$month/${vietnam.year}';
}

String financialErrorMessage(Object error) {
  if (error is FormatException) return error.message;
  final text = error.toString();
  final prefix = text.indexOf('ApiException:');
  return prefix >= 0
      ? text.substring(prefix + 'ApiException:'.length).trim()
      : 'Không thể tải dữ liệu tài chính. Vui lòng thử lại.';
}
