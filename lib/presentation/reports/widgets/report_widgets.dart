import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:mangopos/app/theme/mango_colors.dart';
import 'package:mangopos/core/theme/app_breakpoints.dart';
import 'package:mangopos/core/theme/app_colors.dart';
import 'package:mangopos/core/theme/app_radius.dart';
import 'package:mangopos/core/theme/app_shadows.dart';
import 'package:mangopos/core/theme/app_spacing.dart';
import 'package:mangopos/presentation/reports/viewmodel/reports_viewmodel.dart';

const double reportRadius = 10.0;
const EdgeInsets reportSectionPadding = EdgeInsets.fromLTRB(
  AppSpacing.containerPadding,
  0,
  AppSpacing.containerPadding,
  AppSpacing.containerPadding,
);

/// Padding lateral del cuerpo del reporte. En móvil reducimos a 12
/// para aprovechar el ancho del viewport.
EdgeInsets reportBodyPadding(BuildContext context) {
  final mobile = ResponsiveHelper.isMobile(context);
  final pad = mobile ? 12.0 : AppSpacing.containerPadding;
  return EdgeInsets.fromLTRB(pad, 0, pad, pad);
}

/// Formatea el período seleccionado del reporte para mostrarlo como hint
/// dentro del [ReportHeroCard]. Convierte el `salesTo` exclusivo (00:00 del
/// día siguiente al último día incluido) a inclusivo (último día real).
///
/// - Mismo día: "27 May 2026"
/// - Rango: "26 May 2026 – 27 May 2026"
String formatReportPeriod(ReportsState state) {
  final fmt = DateFormat('dd MMM yyyy');
  final from = state.salesFrom;
  // Rango con horas (turno que cruza la medianoche, ver
  // `setSalesRangeWithHours`): se muestran las horas y NO se resta un día —
  // el límite superior no es medianoche.
  if (_hasTimeOfDay(from) || _hasTimeOfDay(state.salesTo)) {
    final withTime = DateFormat('dd MMM h:mm a');
    return '${withTime.format(from)} – ${withTime.format(state.salesTo)}';
  }
  // salesTo es exclusive (start of next day). Restamos 1 día para mostrar
  // al usuario el último día incluido (humano-legible).
  final inclusiveTo = state.salesTo.subtract(const Duration(days: 1));
  final sameDay = from.year == inclusiveTo.year &&
      from.month == inclusiveTo.month &&
      from.day == inclusiveTo.day;
  if (sameDay) return fmt.format(from);
  return '${fmt.format(from)} – ${fmt.format(inclusiveTo)}';
}

bool _hasTimeOfDay(DateTime d) =>
    d.hour != 0 || d.minute != 0 || d.second != 0;

/// Período de Impuestos / Comprobantes: el rango con la hora de corte
/// aplicada ([ReportsViewModel.fiscalRangeOf]), con horas para que se vea
/// exactamente qué se está sumando. Con corte 0 es [formatReportPeriod].
String formatFiscalReportPeriod(ReportsState state) {
  if (state.fiscalCutoffHour == 0) return formatReportPeriod(state);
  final range = ReportsViewModel.fiscalRangeOf(state);
  final withTime = DateFormat('dd MMM yyyy h:mm a');
  return '${withTime.format(range.from)} – ${withTime.format(range.to)}';
}

/// "5:00 a. m." para la hora de corte [hour] (0–23).
String formatCutoffHour(int hour) =>
    DateFormat('h:mm a').format(DateTime(2000, 1, 1, hour));

ButtonStyle reportOutlineButtonStyle() {
  return OutlinedButton.styleFrom(
    foregroundColor: MangoColors.primaryOrange,
    backgroundColor: Colors.white,
    side: const BorderSide(color: MangoColors.primaryOrange),
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(reportRadius),
    ),
    textStyle: const TextStyle(fontWeight: FontWeight.w700),
  );
}

// ---------------------------------------------------------------------------
// Metrics wrap builder
// ---------------------------------------------------------------------------

Widget buildMetricsWrap(List<SalesMetricCardData> metrics) {
  return LayoutBuilder(
    builder: (context, constraints) {
      final isMobile = ResponsiveHelper.isMobile(context);
      final availableWidth = constraints.maxWidth;
      // En móvil ponemos 2 columnas de cards más estrechas; en desktop
      // mantenemos el cálculo por ancho mínimo.
      final gap = isMobile ? 8.0 : AppSpacing.itemGap;
      final int cols;
      if (isMobile) {
        cols = 2.clamp(1, metrics.length);
      } else {
        const cardMinWidth = 220.0;
        cols = (availableWidth / (cardMinWidth + gap))
            .floor()
            .clamp(1, metrics.length);
      }
      final cardWidth = (availableWidth - (cols - 1) * gap) / cols;

      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: metrics
            .map(
              (metric) => SizedBox(
                width: cardWidth,
                child: ReportMetricCard(
                  title: metric.title,
                  value: metric.value,
                  subtitle: metric.subtitle,
                  icon: metric.icon,
                  color: metric.color,
                ),
              ),
            )
            .toList(),
      );
    },
  );
}

// ---------------------------------------------------------------------------
// MetricCard
// ---------------------------------------------------------------------------

class ReportMetricCard extends StatefulWidget {
  const ReportMetricCard({
    super.key,
    required this.title,
    required this.value,
    required this.subtitle,
    required this.icon,
    required this.color,
  });

  final String title;
  final String value;
  final String subtitle;
  final IconData icon;
  final Color color;

  @override
  State<ReportMetricCard> createState() => _ReportMetricCardState();
}

class _ReportMetricCardState extends State<ReportMetricCard> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final isMobile = ResponsiveHelper.isMobile(context);
    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeInOut,
        padding: EdgeInsets.all(isMobile ? 12 : AppSpacing.cardPadding),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(reportRadius),
          border: Border.all(
            color: _isHovered
                ? widget.color.withValues(alpha: 0.3)
                : AppColors.border,
          ),
          boxShadow: _isHovered ? AppShadows.cardInteractive : AppShadows.soft,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: EdgeInsets.all(isMobile ? 7 : 10),
              decoration: BoxDecoration(
                color: widget.color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(reportRadius),
              ),
              child: Icon(
                widget.icon,
                color: widget.color,
                size: isMobile ? 18 : 24,
              ),
            ),
            SizedBox(height: isMobile ? 10 : AppSpacing.lg),
            Text(
              widget.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: AppColors.mutedForeground,
                fontWeight: FontWeight.w600,
                fontSize: isMobile ? 11 : 13,
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              widget.value,
              style: TextStyle(
                fontSize: isMobile ? 17 : 24,
                fontWeight: FontWeight.w800,
                color: AppColors.foreground,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              widget.subtitle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: AppColors.mutedForeground,
                fontSize: isMobile ? 10.5 : 12,
                height: 1.25,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// CommercialStatTile
// ---------------------------------------------------------------------------

class CommercialStatTile extends StatelessWidget {
  const CommercialStatTile({
    super.key,
    required this.label,
    required this.value,
    required this.hint,
  });

  final String label;
  final String value;
  final String hint;

  @override
  Widget build(BuildContext context) {
    final isMobile = ResponsiveHelper.isMobile(context);
    return Container(
      padding: EdgeInsets.all(isMobile ? 12 : AppSpacing.cardPadding),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(reportRadius),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: AppColors.mutedForeground,
              fontSize: isMobile ? 11 : 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: isMobile ? 17 : 20,
              fontWeight: FontWeight.w800,
              color: AppColors.foreground,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            hint,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: AppColors.mutedForeground,
              fontSize: isMobile ? 10.5 : 12,
              height: 1.25,
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// ChartCard (bar chart)
// ---------------------------------------------------------------------------

class ReportChartCard extends StatelessWidget {
  const ReportChartCard({
    super.key,
    required this.title,
    required this.rows,
    required this.color,
  });

  final String title;
  final List<SalesBreakdownRow> rows;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final visibleRows = rows.take(8).toList(growable: false);
    final maxY = visibleRows.isEmpty
        ? 1.0
        : visibleRows
                  .map((e) => e.amount > 0 ? e.amount : e.count.toDouble())
                  .reduce((a, b) => a > b ? a : b) *
              1.2;

    return Container(
      padding: const EdgeInsets.all(AppSpacing.cardPadding),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(reportRadius),
        border: Border.all(color: AppColors.border),
        boxShadow: AppShadows.soft,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: Icon(Icons.bar_chart_rounded, size: 18, color: color),
              ),
              const SizedBox(width: AppSpacing.tightGap),
              Text(
                title,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: AppColors.foreground,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          if (visibleRows.isEmpty)
            const ReportEmptyPlaceholder(
              icon: Icons.bar_chart_outlined,
              message: 'No hay datos suficientes para graficar.',
            )
          else
            SizedBox(
              height: 240,
              child: BarChart(
                BarChartData(
                  alignment: BarChartAlignment.spaceAround,
                  maxY: maxY,
                  gridData: FlGridData(
                    show: true,
                    drawVerticalLine: false,
                    getDrawingHorizontalLine: (value) => FlLine(
                      color: AppColors.border,
                      strokeWidth: 1,
                      dashArray: [4, 4],
                    ),
                  ),
                  borderData: FlBorderData(show: false),
                  titlesData: FlTitlesData(
                    topTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false),
                    ),
                    rightTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false),
                    ),
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 40,
                        getTitlesWidget: (value, meta) => Text(
                          NumberFormat.compact().format(value),
                          style: const TextStyle(
                            fontSize: 10,
                            color: AppColors.mutedForeground,
                          ),
                        ),
                      ),
                    ),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        getTitlesWidget: (value, meta) {
                          final index = value.toInt();
                          if (index < 0 || index >= visibleRows.length) {
                            return const SizedBox.shrink();
                          }
                          final label = visibleRows[index].label;
                          final short = label.length > 10
                              ? '${label.substring(0, 10)}…'
                              : label;
                          return Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(
                              short,
                              style: const TextStyle(
                                fontSize: 10,
                                color: AppColors.mutedForeground,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  barGroups: List.generate(visibleRows.length, (index) {
                    final row = visibleRows[index];
                    final y =
                        row.amount > 0 ? row.amount : row.count.toDouble();
                    return BarChartGroupData(
                      x: index,
                      barRods: [
                        BarChartRodData(
                          toY: y,
                          width: 24,
                          borderRadius:
                              BorderRadius.circular(AppRadius.sm),
                          gradient: LinearGradient(
                            begin: Alignment.bottomCenter,
                            end: Alignment.topCenter,
                            colors: [color, color.withValues(alpha: 0.7)],
                          ),
                        ),
                      ],
                    );
                  }),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// BreakdownCard
// ---------------------------------------------------------------------------

class ReportBreakdownCard extends StatelessWidget {
  const ReportBreakdownCard({
    super.key,
    required this.title,
    required this.children,
    required this.emptyText,
    this.emptyIcon = Icons.info_outline,
  });

  final String title;
  final List<Widget> children;
  final String emptyText;
  final IconData emptyIcon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.cardPadding),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(reportRadius),
        border: Border.all(color: AppColors.border),
        boxShadow: AppShadows.soft,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: AppColors.foreground,
            ),
          ),
          const Divider(height: AppSpacing.sectionGap),
          if (children.isEmpty)
            ReportEmptyPlaceholder(icon: emptyIcon, message: emptyText)
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: children.length,
              separatorBuilder: (_, index) => Divider(
                height: 1,
                color: AppColors.border.withValues(alpha: 0.5),
              ),
              itemBuilder: (_, index) => children[index],
            ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// AmountRow
// ---------------------------------------------------------------------------

class ReportAmountRow extends StatelessWidget {
  const ReportAmountRow({
    super.key,
    required this.label,
    required this.trailing,
  });

  final String label;
  final String trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.tightGap),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(width: AppSpacing.tightGap),
          Flexible(
            child: Text(
              trailing,
              style: const TextStyle(
                color: AppColors.mutedForeground,
                fontSize: 13,
              ),
              textAlign: TextAlign.end,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// EmptyPlaceholder
// ---------------------------------------------------------------------------

class ReportEmptyPlaceholder extends StatelessWidget {
  const ReportEmptyPlaceholder({
    super.key,
    required this.icon,
    required this.message,
  });

  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sectionGap),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(AppSpacing.lg),
              decoration: BoxDecoration(
                color: AppColors.secondary.withValues(alpha: 0.5),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 32, color: AppColors.mutedForeground),
            ),
            const SizedBox(height: AppSpacing.tightGap),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppColors.mutedForeground,
                fontSize: 14,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// SurfaceCard
// ---------------------------------------------------------------------------

class ReportSurfaceCard extends StatelessWidget {
  const ReportSurfaceCard({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.cardPadding),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(reportRadius),
        border: Border.all(color: MangoColors.cardBorder),
        boxShadow: AppShadows.soft,
      ),
      child: child,
    );
  }
}

// ---------------------------------------------------------------------------
// HeroCard
// ---------------------------------------------------------------------------

class ReportHeroCard extends StatelessWidget {
  const ReportHeroCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.accentColor,
    required this.trailing,
    this.period,
  });

  final String title;
  final String subtitle;
  final Color accentColor;
  final List<Widget> trailing;

  /// Período seleccionado para el reporte (ej. "26 May 2026 – 27 May 2026").
  /// Si se pasa, aparece debajo del subtitle como chip con icono de calendario.
  /// Refuerza el contexto: aunque el toolbar tiene el mismo dato, tenerlo
  /// también dentro del body evita que el cajero al exportar/imprimir el
  /// reporte se confunda con "qué rango estoy viendo".
  final String? period;

  @override
  Widget build(BuildContext context) {
    return ReportSurfaceCard(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 760;
          final stats = Wrap(
            spacing: AppSpacing.itemGap,
            runSpacing: AppSpacing.itemGap,
            children: trailing,
          );
          if (compact) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _heroCopy(),
                const SizedBox(height: AppSpacing.lg),
                stats,
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: _heroCopy()),
              const SizedBox(width: AppSpacing.sectionGap),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 360),
                child: stats,
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _heroCopy() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: accentColor.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(reportRadius),
          ),
          child: Icon(Icons.analytics_outlined, color: accentColor),
        ),
        const SizedBox(height: AppSpacing.lg),
        Text(
          title,
          style: const TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w800,
            color: AppColors.foreground,
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(
          subtitle,
          style: const TextStyle(
            fontSize: 14,
            height: 1.4,
            color: AppColors.mutedForeground,
          ),
        ),
        if (period != null) ...[
          const SizedBox(height: AppSpacing.sm),
          Container(
            padding:
                const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: accentColor.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(reportRadius),
              border: Border.all(
                color: accentColor.withValues(alpha: 0.25),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.calendar_today,
                    size: 13, color: accentColor),
                const SizedBox(width: 6),
                Text(
                  period!,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: accentColor,
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// HeroStat
// ---------------------------------------------------------------------------

class ReportHeroStat extends StatelessWidget {
  const ReportHeroStat({
    super.key,
    required this.label,
    required this.value,
  });

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 160,
      padding: const EdgeInsets.all(AppSpacing.cardPadding),
      decoration: BoxDecoration(
        color: MangoColors.bgLight,
        borderRadius: BorderRadius.circular(reportRadius),
        border: Border.all(color: MangoColors.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 12,
              color: AppColors.mutedForeground,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            value,
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: AppColors.foreground,
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// SectionLabel
// ---------------------------------------------------------------------------

class ReportSectionLabel extends StatelessWidget {
  const ReportSectionLabel({
    super.key,
    required this.title,
    required this.subtitle,
  });

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            color: AppColors.foreground,
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          subtitle,
          style: const TextStyle(
            fontSize: 13,
            height: 1.35,
            color: AppColors.mutedForeground,
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// LedgerRow
// ---------------------------------------------------------------------------

class ReportLedgerRow extends StatelessWidget {
  const ReportLedgerRow({
    super.key,
    required this.label,
    required this.primaryValue,
    required this.secondaryValue,
  });

  final String label;
  final String primaryValue;
  final String secondaryValue;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: MangoColors.cardBorder)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                color: AppColors.foreground,
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.itemGap),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                primaryValue,
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  color: AppColors.foreground,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                secondaryValue,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.mutedForeground,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// RecordCard (tabla → tarjeta en móvil)
// ---------------------------------------------------------------------------

/// Un campo (columna) dentro de [ReportRecordCard].
class ReportRecordField {
  const ReportRecordField(
    this.label,
    this.value, {
    this.valueColor,
    this.emphasize = false,
  });

  final String label;
  final String value;
  final Color? valueColor;
  final bool emphasize;
}

/// Representa UNA fila de una tabla como tarjeta apilada, pensada para
/// pantallas angostas (teléfono) donde las filas de `Expanded(flex:)`
/// aplastan el texto y cortan los montos.
///
/// Arriba el [title] (lo que en desktop sería la primera columna) y debajo
/// los [fields] como pares etiqueta → valor. Reutilizado por los reportes
/// de Impuestos, Ventas por mesero y Ofertas para su modo móvil.
class ReportRecordCard extends StatelessWidget {
  const ReportRecordCard({
    super.key,
    required this.title,
    required this.fields,
    this.titleColor,
    this.leadingDot,
    this.highlight = false,
  });

  final String title;
  final List<ReportRecordField> fields;
  final Color? titleColor;

  /// Punto de color a la izquierda del título (ej. leyenda del impuesto).
  final Color? leadingDot;

  /// Resalta la tarjeta como fila de totales (fondo tenue + borde marcado).
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.tightGap),
      padding: const EdgeInsets.all(AppSpacing.cardPadding),
      decoration: BoxDecoration(
        color: highlight
            ? MangoColors.sidebarBg.withValues(alpha: 0.4)
            : AppColors.background,
        borderRadius: BorderRadius.circular(reportRadius),
        border: Border.all(
          color: highlight
              ? MangoColors.primaryOrange.withValues(alpha: 0.3)
              : AppColors.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (leadingDot != null)
                Container(
                  width: 10,
                  height: 10,
                  margin: const EdgeInsets.only(right: 8),
                  decoration: BoxDecoration(
                    color: leadingDot,
                    shape: BoxShape.circle,
                  ),
                ),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    color: titleColor ?? AppColors.foreground,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (final f in fields)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      f.label,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.mutedForeground,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      f.value,
                      textAlign: TextAlign.end,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight:
                            f.emphasize ? FontWeight.w800 : FontWeight.w700,
                        color: f.valueColor ?? AppColors.foreground,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// StatusTag
// ---------------------------------------------------------------------------

class ReportStatusTag extends StatelessWidget {
  const ReportStatusTag({
    super.key,
    required this.label,
    required this.tone,
  });

  final String label;
  final Color tone;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(reportRadius),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: tone,
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// RangeChip
// ---------------------------------------------------------------------------

class ReportRangeChip extends StatefulWidget {
  const ReportRangeChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<ReportRangeChip> createState() => _ReportRangeChipState();
}

class _ReportRangeChipState extends State<ReportRangeChip> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: widget.selected
                ? MangoColors.primaryOrange
                : _isHovered
                    ? MangoColors.primaryOrange.withValues(alpha: 0.08)
                    : Colors.white,
            borderRadius: BorderRadius.circular(reportRadius),
            border: Border.all(
              color: widget.selected
                  ? MangoColors.primaryOrange
                  : _isHovered
                      ? MangoColors.primaryOrange.withValues(alpha: 0.3)
                      : MangoColors.cardBorder,
            ),
          ),
          child: Text(
            widget.label,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 13,
              color:
                  widget.selected ? Colors.white : AppColors.foreground,
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// DocumentTypeChip
// ---------------------------------------------------------------------------

class ReportDocumentTypeChip extends StatelessWidget {
  const ReportDocumentTypeChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(reportRadius),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? MangoColors.primaryOrange : Colors.white,
          borderRadius: BorderRadius.circular(reportRadius),
          border: Border.all(
            color: selected
                ? MangoColors.primaryOrange
                : MangoColors.cardBorder,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontWeight: FontWeight.w700,
            color: selected ? Colors.white : AppColors.foreground,
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// TotalPill
// ---------------------------------------------------------------------------

class ReportTotalPill extends StatelessWidget {
  const ReportTotalPill({
    super.key,
    required this.label,
    required this.value,
  });

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: const TextStyle(
            color: AppColors.mutedForeground,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          value,
          style: const TextStyle(
            color: AppColors.foreground,
            fontSize: 14,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    );
  }
}

/// Aviso de datos offline (F5): el resumen mostrado proviene del cache local
/// porque no hay conexión. Indica cuándo se capturó para que el usuario sepa
/// que puede estar desactualizado. Compartido por los reportes (ventas,
/// finanzas, …).
class OfflineDataBanner extends StatelessWidget {
  const OfflineDataBanner({super.key, required this.cachedAt});

  final DateTime cachedAt;

  @override
  Widget build(BuildContext context) {
    final stamp = DateFormat('dd MMM yyyy · HH:mm').format(cachedAt);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF7ED),
        borderRadius: BorderRadius.circular(reportRadius),
        border: Border.all(color: const Color(0xFFFDBA74)),
      ),
      child: Row(
        children: [
          const Icon(Icons.cloud_off_rounded, size: 18, color: Color(0xFFB45309)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Sin conexión — mostrando datos guardados al $stamp. '
              'Pueden estar desactualizados; se refrescan al reconectar.',
              style: const TextStyle(
                color: Color(0xFF92400E),
                fontSize: 12.5,
                height: 1.3,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
