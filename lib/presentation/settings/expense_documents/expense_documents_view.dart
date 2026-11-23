// Compras y gastos menores (20261116_0006).
//
// Los comprobantes que el negocio emite cuando COMPRA o GASTA, no cuando vende:
//   - Comprobante de compras (E41 / B11): a quien no da NCF. Sale desde la
//     compra (Compras → detalle → «Emitir comprobante de compras») o suelto
//     desde aquí.
//   - Gastos menores (E43 / B13): parqueos, peajes, taxis. Desde aquí.
// Se listan juntos, con su estado ante la DGII, y se reimprimen.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import 'package:mangopos/app/router/routes.dart';
import 'package:mangopos/app/theme/mango_colors.dart';
import 'package:mangopos/core/business/business_resolver.dart';
import 'package:mangopos/core/currency/business_currency_provider.dart';
import 'package:mangopos/core/fiscal/ncf_types.dart';
import 'package:mangopos/core/theme/app_colors.dart';
import 'package:mangopos/core/utils/app_time.dart';
import 'package:mangopos/core/utils/friendly_error.dart';
import 'package:mangopos/presentation/sales/viewmodel/sales_viewmodel.dart';

import 'expense_document_flow.dart';
import 'expense_document_rules.dart';

class ExpenseDocumentsView extends ConsumerStatefulWidget {
  const ExpenseDocumentsView({super.key, this.businessId = 'auto'});

  final String businessId;

  @override
  ConsumerState<ExpenseDocumentsView> createState() =>
      _ExpenseDocumentsViewState();
}

class _ExpenseDocumentsViewState extends ConsumerState<ExpenseDocumentsView> {
  String? _businessId;
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _docs = const [];

  final _date = DateFormat('dd/MM/yyyy HH:mm');

  @override
  void initState() {
    super.initState();
    Future.microtask(_load);
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final id = await BusinessResolver.ensure(widget.businessId);
      final docs = await ref.read(salesRepositoryProvider).listExpenseDocuments(id);
      if (!mounted) return;
      setState(() {
        _businessId = id;
        _docs = docs;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = FriendlyError.humanize(
          'No se pudieron cargar los comprobantes: $e',
        );
        _loading = false;
      });
    }
  }

  String _money(Object? value) => currentBusinessCurrencyOrFallback(
    ref,
  ).formatter.format((value as num?)?.toDouble() ?? 0);

  String _when(Object? iso) {
    final at = AppTime.tryParseServerToAst(iso);
    return at == null ? '—' : _date.format(at);
  }

  Future<void> _new(ExpenseDocumentKind kind) async {
    final businessId = _businessId;
    if (businessId == null) return;
    final result = await showExpenseDocumentFlow(
      context,
      ref,
      businessId: businessId,
      kind: kind,
      money: _money,
    );
    if (result != null && mounted) _load();
  }

  Future<void> _reprint(Map<String, dynamic> row) async {
    final id = row['id']?.toString() ?? '';
    if (id.isEmpty) return;
    double n(Object? v) => (v as num?)?.toDouble() ?? 0;
    await printExpenseDocument(
      context,
      ref,
      documentId: id,
      onCredit: (row['payment_type'] as num?)?.toInt() == 2,
      itbisWithheld: n(row['itbis_withheld']),
      isrWithheld: n(row['isr_withheld']),
      isReprint: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.black87),
          onPressed: () => context.go(AppRoutes.settings),
        ),
        title: const Text(
          'Compras y gastos menores',
          style: TextStyle(color: Colors.black87, fontWeight: FontWeight.bold),
        ),
        backgroundColor: Colors.white,
        elevation: 0,
        actions: [
          IconButton(
            tooltip: 'Actualizar',
            icon: const Icon(Icons.refresh, color: Colors.black87),
            onPressed: _loading ? null : _load,
          ),
        ],
      ),
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : RefreshIndicator(
                onRefresh: _load,
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    _IntroCard(
                      onNewPurchase: _businessId == null
                          ? null
                          : () => _new(ExpenseDocumentKind.purchase),
                      onNewMinorExpense: _businessId == null
                          ? null
                          : () => _new(ExpenseDocumentKind.minorExpense),
                      onSequences: () =>
                          context.go(AppRoutes.settingsFiscalReceipts),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      _Banner(message: _error!),
                    ],
                    const SizedBox(height: 20),
                    Text(
                      'Emitidos (${_docs.length})',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 16,
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (_docs.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 24),
                        child: Center(
                          child: Text(
                            'Todavía no hay comprobantes de compras ni de '
                            'gastos menores.',
                            style: TextStyle(color: MangoColors.muted),
                          ),
                        ),
                      ),
                    for (final row in _docs)
                      _DocTile(
                        type: row['ncf_type']?.toString() ?? '',
                        ncf: row['ncf_number']?.toString() ?? '—',
                        party: row['customer_name']?.toString(),
                        when: _when(row['issued_at']),
                        total: _money(row['total']),
                        withheld: _withheldLabel(row),
                        status: expenseDocumentStatusLabel(row),
                        statusColor: _statusColor(row),
                        onReprint: () => _reprint(row),
                      ),
                  ],
                ),
              ),
      ),
    );
  }

  String? _withheldLabel(Map<String, dynamic> row) {
    final itbis = (row['itbis_withheld'] as num?)?.toDouble() ?? 0;
    final isr = (row['isr_withheld'] as num?)?.toDouble() ?? 0;
    if (itbis <= 0 && isr <= 0) return null;
    return [
      if (itbis > 0) 'ITBIS ret. ${_money(itbis)}',
      if (isr > 0) 'ISR ret. ${_money(isr)}',
    ].join(' · ');
  }

  static Color _statusColor(Map<String, dynamic> row) {
    if (row['status']?.toString() == 'cancelled') return MangoColors.muted;
    if (row['is_electronic'] != true) return MangoColors.darkGray;
    switch (row['ecf_status']?.toString()) {
      case 'accepted':
        return AppColors.success;
      case 'rejected':
        return AppColors.destructive;
      default:
        return AppColors.warning;
    }
  }
}

/// Estado del comprobante como lo ve el usuario.
String expenseDocumentStatusLabel(Map<String, dynamic> row) {
  if (row['status']?.toString() == 'cancelled') return 'Anulado';
  if (row['is_electronic'] != true) return 'Papel';
  switch (row['ecf_status']?.toString()) {
    case 'accepted':
      return 'Aceptado DGII';
    case 'sent':
      return 'Enviado';
    case 'rejected':
      return 'Rechazado DGII';
    default:
      return 'En cola';
  }
}

class _IntroCard extends StatelessWidget {
  const _IntroCard({
    required this.onNewPurchase,
    required this.onNewMinorExpense,
    required this.onSequences,
  });

  final VoidCallback? onNewPurchase;
  final VoidCallback? onNewMinorExpense;
  final VoidCallback onSequences;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: MangoColors.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Comprobantes que emite el negocio cuando compra o gasta',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
          ),
          const SizedBox(height: 6),
          const Text(
            '• Compras: a quien te vende sin NCF (un informal o una persona '
            'física). Lo ideal es hacerlo desde la compra, en Compras → '
            'detalle: así el NCF queda en la compra.\n'
            '• Gastos menores: parqueos, peajes, taxis y compras chiquitas sin '
            'factura.\n'
            'Cada uno usa su secuencia (E41/B11 y E43/B13).',
            style: TextStyle(color: MangoColors.muted, fontSize: 13),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: MangoColors.primaryOrange,
                  foregroundColor: Colors.white,
                ),
                onPressed: onNewPurchase,
                icon: const Icon(Icons.add_shopping_cart),
                label: const Text('Comprobante de compras'),
              ),
              OutlinedButton.icon(
                onPressed: onNewMinorExpense,
                icon: const Icon(Icons.local_parking),
                label: const Text('Gasto menor'),
              ),
              TextButton(
                onPressed: onSequences,
                child: const Text('Secuencias'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.destructive.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(message, style: const TextStyle(color: AppColors.destructive)),
    );
  }
}

class _DocTile extends StatelessWidget {
  const _DocTile({
    required this.type,
    required this.ncf,
    required this.party,
    required this.when,
    required this.total,
    required this.withheld,
    required this.status,
    required this.statusColor,
    required this.onReprint,
  });

  final String type;
  final String ncf;
  final String? party;
  final String when;
  final String total;
  final String? withheld;
  final String status;
  final Color statusColor;
  final VoidCallback onReprint;

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 0,
      color: Colors.white,
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: MangoColors.cardBorder),
      ),
      child: ListTile(
        title: Text(
          '$ncf · ${ncfTypeName(type)}',
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        subtitle: Text(
          [
            when,
            if ((party ?? '').isNotEmpty && party != 'Gastos menores') party!,
            ?withheld,
          ].join(' · '),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(total, style: const TextStyle(fontWeight: FontWeight.w800)),
                Text(
                  status,
                  style: TextStyle(color: statusColor, fontSize: 12),
                ),
              ],
            ),
            IconButton(
              tooltip: 'Reimprimir',
              icon: const Icon(Icons.print_outlined),
              onPressed: onReprint,
            ),
          ],
        ),
      ),
    );
  }
}
