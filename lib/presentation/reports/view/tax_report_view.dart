import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:mangopos/app/theme/mango_colors.dart';
import 'package:mangopos/core/theme/app_breakpoints.dart';
import 'package:mangopos/core/theme/app_colors.dart';
import 'package:mangopos/core/theme/app_spacing.dart';
import 'package:mangopos/presentation/reports/viewmodel/reports_viewmodel.dart';
import 'package:mangopos/presentation/reports/widgets/report_scaffold.dart';
import 'package:mangopos/presentation/reports/widgets/report_widgets.dart';

class TaxReportView extends StatelessWidget {
  const TaxReportView({super.key});

  @override
  Widget build(BuildContext context) {
    return ReportScaffold(
      title: 'Impuestos',
      category: ReportCategory.taxes,
      body: (state, viewModel) =>
          _TaxReportBody(state: state, viewModel: viewModel),
    );
  }
}

class _TaxReportBody extends StatelessWidget {
  const _TaxReportBody({required this.state, required this.viewModel});

  final ReportsState state;
  final ReportsViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    final currency = state.currency.formatter;
    final cachedAt = viewModel.taxDataCachedAt;
    // En teléfono las "tablas" de columnas con flex se aplastan; renderizamos
    // cada fila como tarjeta apilada (ReportRecordCard) en su lugar.
    final isMobile = ResponsiveHelper.isMobile(context);
    const taxBlue = Color(0xFF2563EB);

    // All data comes from fiscal_documents
    final fs = state.fiscalSummary ?? const <String, dynamic>{};
    final selectedType = state.fiscalTypeFilter;
    final availableTypes = viewModel.getAvailableFiscalTypes();

    // When a type filter is active, pull totals from the matching by_type bucket
    final byTypeList = (fs['by_type'] as List?) ?? const [];
    final activeTypeBucket = selectedType != null
        ? byTypeList
            .cast<Map>()
            .where((r) => r['ncf_type']?.toString() == selectedType)
            .cast<Map<String, dynamic>>()
            .firstOrNull
        : null;

    final totalItbis = activeTypeBucket != null
        ? (activeTypeBucket['itbis'] as num?)?.toDouble() ?? 0
        : (fs['total_itbis'] as num?)?.toDouble() ?? 0;
    final totalServiceFee = activeTypeBucket != null
        ? (activeTypeBucket['service_fee'] as num?)?.toDouble() ?? 0
        : (fs['total_service_fee'] as num?)?.toDouble() ?? 0;
    final totalSubtotal = activeTypeBucket != null
        ? (activeTypeBucket['subtotal'] as num?)?.toDouble() ?? 0
        : (fs['total_subtotal'] as num?)?.toDouble() ?? 0;
    final totalAmount = activeTypeBucket != null
        ? (activeTypeBucket['amount'] as num?)?.toDouble() ?? 0
        : (fs['total_amount'] as num?)?.toDouble() ?? 0;
    final activeCount = activeTypeBucket != null
        ? (activeTypeBucket['count'] as num?)?.toInt() ?? 0
        : (fs['active_count'] as num?)?.toInt() ?? 0;
    // `voidCount` se mostraba en la card "Anulados" inline (ahora servida
    // por viewModel.getTaxReportMetricCards). Sigue dentro del JSON de
    // fiscalSummary y el método compartido lo lee.

    // Notas de venta: suman a los totales (son venta cobrada) pero no llevan
    // NCF ni van al 607; el hero lo dice para que nadie las declare ahí.
    final salesNoteCount = (fs['sales_note_count'] as num?)?.toInt() ?? 0;
    final salesNoteAmount = (fs['sales_note_amount'] as num?)?.toDouble() ?? 0;

    final typeRows = viewModel.getFiscalTypeRows();
    // Label del impuesto principal — derivado de tax_breakdown si hay 1 sola
    // tasa configurada (caso típico DR: ITBIS 18%). Si el comercio agrega
    // múltiples impuestos, fallback genérico. Antes era "ITBIS" hardcoded
    // en columnas/descripciones — rompía multi-país.
    final taxBreakdownRows =
        (fs['tax_breakdown'] as List?)?.cast<Map>() ?? const <Map>[];
    final serviceFeeLabel =
        (fs['service_fee_label'] as String?)?.trim().isNotEmpty == true
            ? (fs['service_fee_label'] as String).trim()
            : 'Cargo de servicio';
    final serviceFeeRate =
        (fs['service_fee_rate'] as num?)?.toDouble() ?? 0;
    final serviceFeeRateStr = serviceFeeRate > 0
        ? ' (${serviceFeeRate == serviceFeeRate.truncateToDouble() ? serviceFeeRate.toInt() : serviceFeeRate.toStringAsFixed(2)}%)'
        : '';
    // Nombre real del impuesto principal desde la config del negocio (ITBIS,
    // IVA, IGV…), no un genérico "Impuesto". Se toma el impuesto DECLARADO de
    // mayor monto del desglose (excluye la propina/cargo de servicio, que se
    // muestra en su propia fila). Antes caía a "Impuesto" cuando había más de
    // una fila (p. ej. ITBIS + LEY), que es justo el caso común.
    final declaredTaxRows = taxBreakdownRows
        .where((r) => (r['label']?.toString().trim() ?? '') != serviceFeeLabel)
        .toList(growable: false);
    final primaryTaxLabel = declaredTaxRows.isNotEmpty &&
            (declaredTaxRows.first['label']?.toString().trim() ?? '').isNotEmpty
        ? declaredTaxRows.first['label'].toString().trim()
        : 'Impuesto';
    final primaryTaxRate =
        declaredTaxRows.isNotEmpty ? declaredTaxRows.first['rate'] : null;
    final primaryTaxRateNum = (primaryTaxRate as num?)?.toDouble() ?? 0;
    // Base de cada impuesto: la de sus propias líneas (ya con descuento), así
    // ITBIS y LEY se leen a su tasa; la base total incluye ventas sin LEY
    // (venta rápida) o exentas. Con filtro por tipo no hay desglose por tasa.
    double baseOf(Iterable<Map> rows) => rows.fold<double>(
        0, (s, r) => s + ((r['base'] as num?)?.toDouble() ?? 0));
    final serviceFeeRows = taxBreakdownRows.where(
        (r) => (r['label']?.toString().trim() ?? '') == serviceFeeLabel);
    final itbisBase = activeTypeBucket == null && declaredTaxRows.isNotEmpty
        ? baseOf(declaredTaxRows)
        : totalSubtotal;
    final serviceFeeBase = activeTypeBucket == null && serviceFeeRows.isNotEmpty
        ? baseOf(serviceFeeRows)
        : totalSubtotal;
    final primaryTaxRowLabel = primaryTaxRateNum > 0
        ? '$primaryTaxLabel (${primaryTaxRateNum == primaryTaxRateNum.truncateToDouble() ? primaryTaxRateNum.toInt() : primaryTaxRateNum.toStringAsFixed(2)}%)'
        : primaryTaxLabel;

    return ListView(
      padding: reportBodyPadding(context),
      children: [
        // Hero card
        ReportHeroCard(
          title: 'Reporte de Impuestos',
          subtitle: salesNoteCount > 0
              ? 'Comprobantes fiscales y notas de venta emitidos. Incluye '
                  '$salesNoteCount notas de venta por '
                  '${currency.format(salesNoteAmount)}: no llevan NCF y no van '
                  'al 607.'
              : 'Basado en comprobantes fiscales emitidos. Fuente oficial para DGII.',
          period: formatFiscalReportPeriod(state),
          accentColor: MangoColors.primaryOrange,
          trailing: [
            ReportHeroStat(
              label: salesNoteCount > 0
                  ? 'Documentos activos'
                  : 'Comprobantes activos',
              value: '$activeCount',
            ),
            ReportHeroStat(
              // Label dinámico desde tax_breakdown del comercio (ITBIS, IVA,
              // IGV…). Antes hardcoded "Total ITBIS" → rompía multi-país.
              label: 'Total $primaryTaxLabel',
              value: currency.format(totalItbis),
            ),
          ],
        ),

        if (state.error != null) ...[
          const SizedBox(height: AppSpacing.itemGap),
          Text(state.error!,
              style: const TextStyle(color: AppColors.destructive)),
        ],

        if (cachedAt != null) ...[
          const SizedBox(height: AppSpacing.itemGap),
          OfflineDataBanner(cachedAt: cachedAt),
        ],

        const SizedBox(height: AppSpacing.xl),

        // NCF type filter chips
        if (availableTypes.isNotEmpty)
          ReportSurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const ReportSectionLabel(
                  title: 'Filtrar por tipo de comprobante',
                  subtitle: 'Los totales se actualizan al seleccionar un tipo.',
                ),
                const SizedBox(height: AppSpacing.lg),
                Wrap(
                  spacing: AppSpacing.tightGap,
                  runSpacing: AppSpacing.tightGap,
                  children: [
                    ReportDocumentTypeChip(
                      label: 'Todos',
                      selected: selectedType == null,
                      onTap: () => viewModel.setFiscalTypeFilter(null),
                    ),
                    ...availableTypes.map(
                      (type) => ReportDocumentTypeChip(
                        label: type,
                        selected: selectedType == type,
                        onTap: () => viewModel.setFiscalTypeFilter(type),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

        const SizedBox(height: AppSpacing.itemGap),

        // Métricas. Single source of truth: getTaxReportMetricCards() en el
        // viewmodel — el mismo método lo usan el PDF y CSV export. Antes acá
        // había 5 cards inline con `'18% sobre base gravable'` hardcoded y
        // los exports usaban OTRO cálculo (taxSummary Dart con threshold 27.9)
        // → divergencia confirmada del 30% entre pantalla y PDF. Ahora todo
        // sale del mismo lugar: la tabla fiscal_documents.
        buildMetricsWrap(viewModel.getTaxReportMetricCards()),

        const SizedBox(height: AppSpacing.sectionGap),

        // Chart by NCF type
        if (typeRows.isNotEmpty)
          ReportChartCard(
            title: 'Total facturado por tipo de comprobante',
            rows: typeRows,
            color: MangoColors.primaryOrange,
          ),

        const SizedBox(height: AppSpacing.itemGap),

        // NCF type breakdown table
        ReportSurfaceCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ReportSectionLabel(
                title: 'Desglose por tipo de comprobante',
                subtitle:
                    'Total facturado e $primaryTaxLabel agrupado por tipo NCF.',
              ),
              const SizedBox(height: AppSpacing.lg),
              if (typeRows.isEmpty)
                const ReportEmptyPlaceholder(
                  icon: Icons.description_outlined,
                  message: 'No hay comprobantes fiscales en el rango.',
                )
              else if (isMobile) ...[
                ...typeRows.map(
                  (row) => ReportRecordCard(
                    title: row.label,
                    fields: [
                      ReportRecordField('Comprobantes', '${row.count}'),
                      ReportRecordField(
                        primaryTaxLabel,
                        currency.format(row.quantity),
                        valueColor: taxBlue,
                      ),
                      ReportRecordField(
                        'Total',
                        currency.format(row.amount),
                        emphasize: true,
                      ),
                    ],
                  ),
                ),
                ReportRecordCard(
                  title: 'TOTAL',
                  highlight: true,
                  fields: [
                    ReportRecordField('Comprobantes', '$activeCount'),
                    ReportRecordField(
                      primaryTaxLabel,
                      currency.format(totalItbis),
                      valueColor: taxBlue,
                      emphasize: true,
                    ),
                    ReportRecordField(
                      'Total',
                      currency.format(totalAmount),
                      emphasize: true,
                    ),
                  ],
                ),
              ] else ...[
                // Header
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    children: [
                      const Expanded(
                          flex: 3,
                          child: _ColHeader('Tipo NCF')),
                      const Expanded(
                          flex: 2,
                          child: _ColHeader('Comprobantes',
                              align: TextAlign.center)),
                      Expanded(
                          flex: 2,
                          child: _ColHeader(primaryTaxLabel,
                              align: TextAlign.right)),
                      const Expanded(
                          flex: 2,
                          child: _ColHeader('Total',
                              align: TextAlign.right)),
                    ],
                  ),
                ),
                const Divider(height: 1),
                ...typeRows.map(
                  (row) => Container(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    decoration: const BoxDecoration(
                      border: Border(
                          bottom: BorderSide(color: MangoColors.cardBorder)),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: Text(
                            row.label,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                        Expanded(
                          flex: 2,
                          child: Text(
                            '${row.count}',
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: MangoColors.muted),
                          ),
                        ),
                        Expanded(
                          flex: 2,
                          child: Text(
                            currency.format(row.quantity),
                            textAlign: TextAlign.right,
                            style: const TextStyle(
                                color: Color(0xFF2563EB),
                                fontWeight: FontWeight.w600),
                          ),
                        ),
                        Expanded(
                          flex: 2,
                          child: Text(
                            currency.format(row.amount),
                            textAlign: TextAlign.right,
                            style: const TextStyle(
                                fontWeight: FontWeight.w800),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                // Totals row
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  color: MangoColors.sidebarBg.withValues(alpha: 0.4),
                  child: Row(
                    children: [
                      const Expanded(
                        flex: 3,
                        child: Text('TOTAL',
                            style: TextStyle(fontWeight: FontWeight.w800)),
                      ),
                      Expanded(
                        flex: 2,
                        child: Text(
                          '$activeCount',
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      Expanded(
                        flex: 2,
                        child: Text(
                          currency.format(totalItbis),
                          textAlign: TextAlign.right,
                          style: const TextStyle(
                              color: Color(0xFF2563EB),
                              fontWeight: FontWeight.w800),
                        ),
                      ),
                      Expanded(
                        flex: 2,
                        child: Text(
                          currency.format(totalAmount),
                          textAlign: TextAlign.right,
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),

        const SizedBox(height: AppSpacing.itemGap),

        // Tax type breakdown — ITBIS and service fee as separate explicit rows
        ReportSurfaceCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ReportSectionLabel(
                title: 'Desglose por tipo de impuesto',
                subtitle:
                    '$primaryTaxLabel y $serviceFeeLabel leídos directamente de los comprobantes fiscales.',
              ),
              const SizedBox(height: AppSpacing.lg),
              if (totalItbis == 0 && totalServiceFee == 0)
                const ReportEmptyPlaceholder(
                  icon: Icons.receipt_outlined,
                  message: 'No hay impuestos registrados en el rango.',
                )
              else if (isMobile) ...[
                if (totalItbis > 0)
                  ReportRecordCard(
                    title: primaryTaxRowLabel,
                    leadingDot: taxBlue,
                    fields: [
                      ReportRecordField(
                          'Base gravable', currency.format(itbisBase)),
                      ReportRecordField(
                        'Monto',
                        currency.format(totalItbis),
                        valueColor: taxBlue,
                        emphasize: true,
                      ),
                    ],
                  ),
                if (totalServiceFee > 0)
                  ReportRecordCard(
                    title: '$serviceFeeLabel$serviceFeeRateStr',
                    leadingDot: const Color(0xFFF97316),
                    fields: [
                      ReportRecordField(
                          'Base gravable', currency.format(serviceFeeBase)),
                      ReportRecordField(
                        'Monto',
                        currency.format(totalServiceFee),
                        valueColor: const Color(0xFFF97316),
                        emphasize: true,
                      ),
                    ],
                  ),
                ReportRecordCard(
                  title: 'TOTAL IMPUESTOS',
                  highlight: true,
                  fields: [
                    ReportRecordField(
                      'Monto',
                      currency.format(totalItbis + totalServiceFee),
                      emphasize: true,
                    ),
                  ],
                ),
              ] else ...[
                // Header
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    children: const [
                      Expanded(flex: 3, child: _ColHeader('Concepto')),
                      Expanded(flex: 2, child: _ColHeader('Base gravable', align: TextAlign.right)),
                      Expanded(flex: 2, child: _ColHeader('Monto', align: TextAlign.right)),
                    ],
                  ),
                ),
                const Divider(height: 1),
                if (totalItbis > 0)
                  _TaxBreakdownRow(
                    label: primaryTaxRowLabel,
                    base: itbisBase,
                    amount: totalItbis,
                    color: const Color(0xFF2563EB),
                    currency: currency,
                  ),
                if (totalServiceFee > 0)
                  _TaxBreakdownRow(
                    label: '$serviceFeeLabel$serviceFeeRateStr',
                    base: serviceFeeBase,
                    amount: totalServiceFee,
                    color: const Color(0xFFF97316),
                    currency: currency,
                  ),
                // Total row
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  color: MangoColors.sidebarBg.withValues(alpha: 0.4),
                  child: Row(
                    children: [
                      const Expanded(
                        flex: 3,
                        child: Text('TOTAL IMPUESTOS',
                            style: TextStyle(fontWeight: FontWeight.w800)),
                      ),
                      const Expanded(flex: 2, child: SizedBox()),
                      Expanded(
                        flex: 2,
                        child: Text(
                          currency.format(totalItbis + totalServiceFee),
                          textAlign: TextAlign.right,
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),

        const SizedBox(height: AppSpacing.sectionGap),
      ],
    );
  }
}

class _TaxBreakdownRow extends StatelessWidget {
  final String label;
  final double base;
  final double amount;
  final Color color;
  final NumberFormat currency;

  const _TaxBreakdownRow({
    required this.label,
    required this.base,
    required this.amount,
    required this.color,
    required this.currency,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: MangoColors.cardBorder)),
      ),
      child: Row(
        children: [
          Expanded(
            flex: 3,
            child: Row(
              children: [
                Container(
                  width: 10,
                  height: 10,
                  margin: const EdgeInsets.only(right: 8),
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                ),
                Text(label,
                    style: const TextStyle(fontWeight: FontWeight.w700)),
              ],
            ),
          ),
          Expanded(
            flex: 2,
            child: Text(
              currency.format(base),
              textAlign: TextAlign.right,
              style: const TextStyle(color: MangoColors.muted),
            ),
          ),
          Expanded(
            flex: 2,
            child: Text(
              currency.format(amount),
              textAlign: TextAlign.right,
              style: TextStyle(fontWeight: FontWeight.w800, color: color),
            ),
          ),
        ],
      ),
    );
  }
}

class _ColHeader extends StatelessWidget {
  final String text;
  final TextAlign align;
  const _ColHeader(this.text, {this.align = TextAlign.left});

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      textAlign: align,
      style: const TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        color: MangoColors.muted,
      ),
    );
  }
}
