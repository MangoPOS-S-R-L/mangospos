import 'package:flutter_test/flutter_test.dart';
import 'package:mangopos/presentation/reports/viewmodel/reports_viewmodel.dart';

void main() {
  ReportsState stateFor(
    SalesReportRangePreset preset,
    DateTime from,
    DateTime to, {
    int cutoff = ReportsViewModel.defaultFiscalCutoffHour,
  }) =>
      ReportsState(
        salesRangePreset: preset,
        salesFrom: from,
        salesTo: to,
        fiscalCutoffHour: cutoff,
      );

  test('el corte por defecto es 5 a. m., como la app dashboard', () {
    expect(ReportsViewModel.defaultFiscalCutoffHour, 5);
  });

  test('rango personalizado por días: de 5 a. m. del primero a 5 a. m. del día siguiente al último', () {
    final r = ReportsViewModel.fiscalRangeOf(stateFor(
      SalesReportRangePreset.custom,
      DateTime(2026, 11, 15),
      DateTime(2026, 12, 1), // exclusivo: incluye el 30
    ));
    expect(r.from, DateTime(2026, 11, 15, 5));
    expect(r.to, DateTime(2026, 12, 1, 5));
  });

  test('corte 0 = calendario, sin tocar el rango', () {
    final r = ReportsViewModel.fiscalRangeOf(stateFor(
      SalesReportRangePreset.custom,
      DateTime(2026, 11, 15),
      DateTime(2026, 12, 1),
      cutoff: 0,
    ));
    expect(r.from, DateTime(2026, 11, 15));
    expect(r.to, DateTime(2026, 12, 1));
  });

  test('un rango que ya trae horas se respeta tal cual', () {
    final r = ReportsViewModel.fiscalRangeOf(stateFor(
      SalesReportRangePreset.custom,
      DateTime(2026, 11, 29, 18),
      DateTime(2026, 11, 30, 6),
    ));
    expect(r.from, DateTime(2026, 11, 29, 18));
    expect(r.to, DateTime(2026, 11, 30, 6));
  });

  test('"Hoy" antes del corte sigue siendo el día operativo de ayer', () {
    final r = ReportsViewModel.fiscalRangeOf(
      stateFor(SalesReportRangePreset.today, DateTime(2026, 12, 1),
          DateTime(2026, 12, 2)),
      now: DateTime(2026, 12, 1, 3, 30),
    );
    expect(r.from, DateTime(2026, 11, 30, 5));
    expect(r.to, DateTime(2026, 12, 1, 5));
  });

  test('"Hoy" después del corte es el día operativo de hoy', () {
    final r = ReportsViewModel.fiscalRangeOf(
      stateFor(SalesReportRangePreset.today, DateTime(2026, 11, 30),
          DateTime(2026, 12, 1)),
      now: DateTime(2026, 11, 30, 10, 38),
    );
    expect(r.from, DateTime(2026, 11, 30, 5));
    expect(r.to, DateTime(2026, 12, 1, 5));
  });

  test('"Este mes" el 1ro antes del corte todavía es el mes anterior', () {
    final r = ReportsViewModel.fiscalRangeOf(
      stateFor(SalesReportRangePreset.thisMonth, DateTime(2026, 12, 1),
          DateTime(2026, 12, 2)),
      now: DateTime(2026, 12, 1, 2),
    );
    expect(r.from, DateTime(2026, 11, 1, 5));
    expect(r.to, DateTime(2026, 12, 1, 5));
  });
}
