import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/format/money.dart';
import '../../../core/network/api_client.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/ui/index.dart';
import '../../catalog/presentation/catalog_providers.dart';
import '../data/analytics_repository.dart';
import '../domain/analytics_models.dart';

/// Analytics (docs/analytics-plan.md, step 1): for a chosen period and product, money paid out to customers vs money
/// collected, collection efficiency, the book, the channel split and a per-product table. Read-only.
class AnalyticsScreen extends ConsumerStatefulWidget {
  const AnalyticsScreen({super.key, this.today});

  /// Fixed "today" for tests; the device date otherwise.
  final DateTime? today;

  @override
  ConsumerState<AnalyticsScreen> createState() => _AnalyticsScreenState();
}

class _AnalyticsScreenState extends ConsumerState<AnalyticsScreen> {
  AnalyticsPreset? _preset = AnalyticsPreset.last30;
  DateTimeRange? _custom;
  String? _productId;

  DateTime get _today {
    final n = widget.today ?? DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  AnalyticsFilter get _filter {
    final r = _custom != null ? (from: _custom!.start, to: _custom!.end) : _preset!.range(_today);
    return (from: isoDay(r.from), to: isoDay(r.to), productId: _productId);
  }

  Future<void> _pickCustom() async {
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2024),
      lastDate: _today,
      initialDateRange: _custom ?? DateTimeRange(start: _today.subtract(const Duration(days: 29)), end: _today),
    );
    if (picked == null) return;
    if (picked.end.difference(picked.start).inDays >= 366) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Choose at most one year.')));
      return;
    }
    setState(() {
      _custom = picked;
      _preset = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final filter = _filter;
    final data = ref.watch(analyticsOverviewProvider(filter));
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final pad = MediaQuery.sizeOf(context).width < 700 ? 16.0 : 24.0;

    return RefreshIndicator(
      onRefresh: () async {
        ref.invalidate(analyticsOverviewProvider(filter));
        await ref.read(analyticsOverviewProvider(filter).future).catchError((_) => _empty);
      },
      child: ListView(
        padding: EdgeInsets.all(pad),
        children: [
          _Header(
            range: '${_day(filter.from)} – ${_day(filter.to)}',
            loading: data.isLoading,
            onRefresh: () => ref.invalidate(analyticsOverviewProvider(filter)),
          ),
          const SizedBox(height: 12),
          _Filters(
            preset: _preset,
            custom: _custom,
            productId: _productId,
            onPreset: (p) => setState(() {
              _preset = p;
              _custom = null;
            }),
            onCustom: _pickCustom,
            onProduct: (id) => setState(() => _productId = id),
          ),
          const SizedBox(height: 16),
          data.when(
            loading: () => const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator())),
            error: (e, _) => AppAlert(
              tone: AppAlertTone.danger,
              title: 'Could not load analytics',
              description: e is ApiException ? e.message : 'Please try again.',
              action: TextButton(onPressed: () => ref.invalidate(analyticsOverviewProvider(filter)), child: const Text('Retry')),
            ),
            data: (o) => _Body(o: o, wide: wide),
          ),
        ],
      ),
    );
  }

  static final _empty = AnalyticsOverview.fromJson(const {});
}

String _day(String iso) => iso.isEmpty ? '' : DateFormat('d MMM yyyy').format(DateTime.parse(iso));

/// ₹950 / ₹12.5K / ₹3.4L / ₹1.2Cr for axes and chart labels.
String shortRupees(int paise) {
  final r = paise / 100;
  String f(double v) => v >= 100 ? v.toStringAsFixed(0) : v.toStringAsFixed(1).replaceAll(RegExp(r'\.0$'), '');
  if (r >= 1e7) return '₹${f(r / 1e7)}Cr';
  if (r >= 1e5) return '₹${f(r / 1e5)}L';
  if (r >= 1e3) return '₹${f(r / 1e3)}K';
  return '₹${r.toStringAsFixed(0)}';
}

class _Header extends StatelessWidget {
  const _Header({required this.range, required this.loading, required this.onRefresh});
  final String range;
  final bool loading;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Row(children: [
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Analytics', style: t.titleLarge),
          const SizedBox(height: 2),
          Text(range, style: t.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
        ]),
      ),
      AppButton(label: 'Refresh', icon: LucideIcons.refreshCw, variant: AppButtonVariant.secondary, isLoading: loading, onPressed: loading ? null : onRefresh),
    ]);
  }
}

class _Filters extends ConsumerWidget {
  const _Filters({required this.preset, required this.custom, required this.productId, required this.onPreset, required this.onCustom, required this.onProduct});
  final AnalyticsPreset? preset;
  final DateTimeRange? custom;
  final String? productId;
  final ValueChanged<AnalyticsPreset> onPreset;
  final VoidCallback onCustom;
  final ValueChanged<String?> onProduct;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final products = ref.watch(productsProvider).value ?? const [];
    final fmt = DateFormat('d MMM');
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final p in AnalyticsPreset.values) ChoiceChip(label: Text(p.label), selected: preset == p, onSelected: (_) => onPreset(p)),
        ChoiceChip(
          avatar: const Icon(LucideIcons.calendarRange, size: 16),
          label: Text(custom == null ? 'Custom' : '${fmt.format(custom!.start)} – ${fmt.format(custom!.end)}'),
          selected: custom != null,
          onSelected: (_) => onCustom(),
        ),
      ]),
      const SizedBox(height: 12),
      ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: DropdownButtonFormField<String?>(
          isExpanded: true,
          initialValue: productId,
          decoration: const InputDecoration(labelText: 'Product', prefixIcon: Icon(LucideIcons.package, size: 18)),
          items: [
            const DropdownMenuItem<String?>(value: null, child: Text('All products')),
            for (final p in products) DropdownMenuItem<String?>(value: p.productId, child: Text(p.title, overflow: TextOverflow.ellipsis)),
          ],
          onChanged: onProduct,
        ),
      ),
    ]);
  }
}

class _Body extends StatelessWidget {
  const _Body({required this.o, required this.wide});
  final AnalyticsOverview o;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final chart = _MoneyChart(o: o);
    final channels = _ChannelSplit(o: o);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _Tiles(o: o),
      const SizedBox(height: 16),
      if (wide)
        IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(flex: 3, child: chart),
            const SizedBox(width: 16),
            Expanded(flex: 2, child: channels),
          ]),
        )
      else ...[
        chart,
        const SizedBox(height: 16),
        channels,
      ],
      const SizedBox(height: 16),
      _CollectionsDetail(o: o),
      const SizedBox(height: 16),
      _ProductTable(rows: o.byProduct),
    ]);
  }
}

// ─── headline tiles ───

class _Tiles extends StatelessWidget {
  const _Tiles({required this.o});
  final AnalyticsOverview o;

  @override
  Widget build(BuildContext context) {
    final eff = o.efficiencyBps;
    return AppTileGrid(columns: 3, compactColumns: 2, children: [
      _Tile(
        title: 'PAID TO CUSTOMERS',
        value: formatPaise(o.out.netPaidPaise),
        detail: '${o.out.loansDisbursed} loans · principal ${shortRupees(o.out.principalPaise)}',
        change: changePercent(o.out.netPaidPaise, o.outPrevious.netPaidPaise),
        icon: LucideIcons.arrowUpRight,
        color: AppColors.secondary,
        bg: AppColors.secondaryContainer,
      ),
      _Tile(
        title: 'COLLECTED',
        value: formatPaise(o.moneyIn.collectedPaise),
        detail: '${o.moneyIn.payments} payments',
        change: changePercent(o.moneyIn.collectedPaise, o.inPrevious.collectedPaise),
        icon: LucideIcons.arrowDownLeft,
        color: AppColors.primary,
        bg: AppColors.primaryContainer,
      ),
      _Tile(
        title: 'COLLECTION EFFICIENCY',
        value: eff == null ? '—' : formatBps(eff),
        detail: eff == null ? 'Nothing fell due in this period' : '${shortRupees(o.duePaidPaise)} of ${shortRupees(o.duePaise)} due',
        icon: LucideIcons.gauge,
        color: eff == null || eff >= 9000 ? AppColors.primary : (eff >= 7500 ? AppColors.warning : AppColors.danger),
        bg: eff == null || eff >= 9000 ? AppColors.primaryContainer : (eff >= 7500 ? AppColors.warningContainer : AppColors.dangerContainer),
      ),
      _Tile(
        title: 'NET CASH FLOW',
        value: '${o.netCashFlowPaise < 0 ? '−' : '+'}${formatPaise(o.netCashFlowPaise.abs())}',
        detail: 'Collected minus paid out',
        icon: LucideIcons.arrowLeftRight,
        color: o.netCashFlowPaise < 0 ? AppColors.warning : AppColors.primary,
        bg: o.netCashFlowPaise < 0 ? AppColors.warningContainer : AppColors.primaryContainer,
      ),
      _Tile(
        title: 'OUTSTANDING BOOK',
        value: formatPaise(o.outstandingPaise),
        detail: '${o.activeLoans} active loans (today)',
        icon: LucideIcons.wallet,
        color: AppColors.secondary,
        bg: AppColors.secondaryContainer,
      ),
      _Tile(
        title: 'OVERDUE · PAR',
        value: formatPaise(o.overdueOutstandingPaise),
        detail: '${o.overdueLoans} loans · PAR ${formatBps(o.parBps)}',
        icon: LucideIcons.triangleAlert,
        color: AppColors.danger,
        bg: AppColors.dangerContainer,
      ),
    ]);
  }
}

class _Tile extends StatelessWidget {
  const _Tile({required this.title, required this.value, required this.detail, required this.icon, required this.color, required this.bg, this.change});
  final String title;
  final String value;
  final String detail;
  final IconData icon;
  final Color color;
  final Color bg;

  /// Percent change vs the previous period of the same length (null: nothing to compare).
  final double? change;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final c = change;
    return Semantics(
      label: '$title $value, $detail${c == null ? '' : ', ${c >= 0 ? 'up' : 'down'} ${c.abs().toStringAsFixed(0)} percent'}',
      excludeSemantics: true,
      child: AppCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10)),
              child: Icon(icon, size: 16, color: color),
            ),
            const Spacer(),
            if (c != null)
              Text(
                '${c >= 0 ? '▲' : '▼'} ${c.abs().toStringAsFixed(c.abs() < 10 ? 1 : 0)}%',
                style: theme.textTheme.labelSmall?.copyWith(color: c >= 0 ? AppColors.primary : AppColors.danger, fontWeight: FontWeight.w700),
              ),
          ]),
          const SizedBox(height: 12),
          Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelSmall?.copyWith(color: muted, letterSpacing: 0.6)),
          const SizedBox(height: 4),
          FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(value, style: theme.textTheme.titleLarge?.copyWith(color: color))),
          const SizedBox(height: 4),
          Text(detail, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: muted)),
        ]),
      ),
    );
  }
}

// ─── money out vs money in ───

class _MoneyChart extends StatelessWidget {
  const _MoneyChart({required this.o});
  final AnalyticsOverview o;

  String _label(String start) {
    final d = DateTime.parse(start);
    return switch (o.bucket) { 'month' => DateFormat('MMM').format(d), 'week' => DateFormat('d MMM').format(d), _ => DateFormat('d').format(d) };
  }

  @override
  Widget build(BuildContext context) {
    final s = o.series;
    final top = s.fold<int>(0, (m, p) => math.max(m, math.max(p.netPaidPaise, p.collectedPaise)));
    final empty = top == 0;
    final every = (s.length / 8).ceil().clamp(1, 1000); // at most ~8 axis labels
    final barWidth = s.length > 20 ? 4.0 : (s.length > 10 ? 7.0 : 12.0);
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return AppPanel(
      title: 'Money out vs money in',
      icon: LucideIcons.chartColumn,
      margin: EdgeInsets.zero,
      trailing: Text(switch (o.bucket) { 'month' => 'per month', 'week' => 'per week', _ => 'per day' }, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: muted)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Wrap(spacing: 16, children: [
          _Legend(color: AppColors.secondary, label: 'Paid to customers'),
          _Legend(color: AppColors.primary, label: 'Collected'),
        ]),
        const SizedBox(height: 12),
        SizedBox(
          height: 220,
          child: empty
              ? Center(child: Text('No money moved in this period.', style: TextStyle(color: muted)))
              : BarChart(
                  BarChartData(
                    maxY: top * 1.15,
                    alignment: BarChartAlignment.spaceAround,
                    gridData: FlGridData(drawVerticalLine: false, horizontalInterval: top * 1.15 / 4, getDrawingHorizontalLine: (_) => const FlLine(color: AppColors.surfaceContainerHigh, strokeWidth: 1)),
                    borderData: FlBorderData(show: false),
                    titlesData: FlTitlesData(
                      topTitles: const AxisTitles(),
                      rightTitles: const AxisTitles(),
                      leftTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          reservedSize: 52,
                          interval: top * 1.15 / 4,
                          getTitlesWidget: (v, meta) => v == meta.max ? const SizedBox.shrink() : Text(shortRupees(v.round()), style: TextStyle(fontSize: 10, color: muted)),
                        ),
                      ),
                      bottomTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          reservedSize: 24,
                          getTitlesWidget: (v, meta) {
                            final i = v.toInt();
                            if (i < 0 || i >= s.length || i % every != 0) return const SizedBox.shrink();
                            return Padding(padding: const EdgeInsets.only(top: 6), child: Text(_label(s[i].start), style: TextStyle(fontSize: 10, color: muted)));
                          },
                        ),
                      ),
                    ),
                    barTouchData: BarTouchData(
                      touchTooltipData: BarTouchTooltipData(
                        getTooltipColor: (_) => AppColors.secondaryDark,
                        getTooltipItem: (group, _, rod, rodIndex) => BarTooltipItem(
                          '${_label(s[group.x].start)}\n${rodIndex == 0 ? 'Paid out' : 'Collected'} ${formatPaise(rod.toY.round())}',
                          const TextStyle(color: Colors.white, fontSize: 12),
                        ),
                      ),
                    ),
                    barGroups: [
                      for (var i = 0; i < s.length; i++)
                        BarChartGroupData(x: i, barsSpace: 2, barRods: [
                          BarChartRodData(toY: s[i].netPaidPaise.toDouble(), color: AppColors.secondary, width: barWidth, borderRadius: BorderRadius.circular(2)),
                          BarChartRodData(toY: s[i].collectedPaise.toDouble(), color: AppColors.primary, width: barWidth, borderRadius: BorderRadius.circular(2)),
                        ]),
                    ],
                  ),
                ),
        ),
      ]),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.color, required this.label, this.value});
  final Color color;
  final String label;
  final String? value;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 10, height: 10, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3))),
        const SizedBox(width: 6),
        Flexible(child: Text(label, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall)),
        if (value != null) ...[const SizedBox(width: 6), Text(value!, style: Theme.of(context).textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w700))],
      ]);
}

// ─── channel split ───

const _channelColors = [AppColors.primary, AppColors.secondary, AppColors.accentLight, AppColors.warning, AppColors.secondaryLight, AppColors.danger, AppColors.surfaceContainerHighest];

class _ChannelSplit extends StatelessWidget {
  const _ChannelSplit({required this.o});
  final AnalyticsOverview o;

  @override
  Widget build(BuildContext context) {
    final entries = o.moneyIn.byChannel.entries.where((e) => e.value > 0).toList()..sort((a, b) => b.value.compareTo(a.value));
    final total = o.moneyIn.collectedPaise;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return AppPanel(
      title: 'How customers paid',
      icon: LucideIcons.chartPie,
      margin: EdgeInsets.zero,
      child: entries.isEmpty
          ? SizedBox(height: 120, child: Center(child: Text('No payments in this period.', style: TextStyle(color: muted))))
          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(
                height: 160,
                child: PieChart(PieChartData(
                  centerSpaceRadius: 44,
                  sectionsSpace: 2,
                  sections: [
                    for (var i = 0; i < entries.length; i++)
                      PieChartSectionData(
                        value: entries[i].value.toDouble(),
                        color: _channelColors[i % _channelColors.length],
                        radius: 26,
                        showTitle: false,
                      ),
                  ],
                )),
              ),
              const SizedBox(height: 12),
              for (var i = 0; i < entries.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: _Legend(
                    color: _channelColors[i % _channelColors.length],
                    label: '${channelLabels[entries[i].key] ?? entries[i].key} · ${(entries[i].value * 100 / total).toStringAsFixed(0)}%',
                    value: formatPaise(entries[i].value),
                  ),
                ),
            ]),
    );
  }
}

// ─── collections detail ───

class _CollectionsDetail extends StatelessWidget {
  const _CollectionsDetail({required this.o});
  final AnalyticsOverview o;

  @override
  Widget build(BuildContext context) {
    final eff = o.efficiencyBps;
    return AppPanel(
      title: 'Collections',
      icon: LucideIcons.handCoins,
      margin: EdgeInsets.zero,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (eff != null) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(value: (eff / 10000).clamp(0, 1).toDouble(), minHeight: 8, backgroundColor: AppColors.surfaceContainer, color: AppColors.primary),
          ),
          const SizedBox(height: 12),
        ],
        Wrap(spacing: 24, runSpacing: 12, children: [
          _Figure('Due in period', formatPaise(o.duePaise)),
          _Figure('Paid on those dues', formatPaise(o.duePaidPaise)),
          _Figure('Interest collected (est.)', formatPaise(o.moneyIn.interestPaise)),
          _Figure('Principal collected (est.)', formatPaise(o.moneyIn.principalPaise)),
          _Figure('Upfront charges earned', formatPaise(o.out.chargesPaise)),
          _Figure('Due next 7 days', formatPaise(o.upcoming7Paise)),
          _Figure('Due next 30 days', formatPaise(o.upcoming30Paise)),
          _Figure('Average loan', formatPaise(o.out.avgTicketPaise)),
        ]),
      ]),
    );
  }
}

class _Figure extends StatelessWidget {
  const _Figure(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 150,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
          const SizedBox(height: 2),
          Text(value, style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
        ]),
      );
}

// ─── by product ───

class _ProductTable extends StatelessWidget {
  const _ProductTable({required this.rows});
  final List<ProductRow> rows;

  @override
  Widget build(BuildContext context) => AppPanel(
        title: 'By product',
        icon: LucideIcons.package,
        margin: EdgeInsets.zero,
        child: rows.isEmpty
            ? Padding(padding: const EdgeInsets.all(8), child: Text('No loans in this period.', style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)))
            : SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  columnSpacing: 24,
                  headingRowHeight: 40,
                  columns: const [
                    DataColumn(label: Text('Product')),
                    DataColumn(label: Text('Loans'), numeric: true),
                    DataColumn(label: Text('Paid out'), numeric: true),
                    DataColumn(label: Text('Collected'), numeric: true),
                    DataColumn(label: Text('Outstanding'), numeric: true),
                  ],
                  rows: [
                    for (final r in rows)
                      DataRow(cells: [
                        DataCell(Text(r.title)),
                        DataCell(Text('${r.loansDisbursed}')),
                        DataCell(Text(formatPaise(r.netPaidPaise))),
                        DataCell(Text(formatPaise(r.collectedPaise))),
                        DataCell(Text(formatPaise(r.outstandingPaise))),
                      ]),
                  ],
                ),
              ),
      );
}
