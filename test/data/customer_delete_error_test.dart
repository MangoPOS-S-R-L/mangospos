// «Eliminar cliente» ahora archiva (mig 20261123_0004): mensajes claros.

import 'package:flutter_test/flutter_test.dart';
import 'package:mangopos/data/repositories/customers_repository.dart';

void main() {
  test('debe créditos: se dice cuánto y qué hacer', () {
    expect(
      customerDeleteErrorMessage(
        'PostgrestException(message: CUSTOMER_HAS_PENDING_CREDIT: «JUAN PEREZ» '
        'debe 1800.00 en 2 crédito(s): cóbralos o cancélalos antes de '
        'eliminarlo, code: P0001, details: null, hint: null)',
      ),
      '«JUAN PEREZ» debe 1800.00 en 2 crédito(s): cóbralos o cancélalos antes '
      'de eliminarlo',
    );
  });

  test('sin permiso y sin la migración', () {
    expect(customerDeleteErrorMessage('CUSTOMER_ARCHIVE_DENIED'),
        'No tienes permiso para eliminar clientes.');
    expect(
      customerDeleteErrorMessage(
        'PostgrestException(message: Could not find the function '
        'public.fn_customer_archive(p_customer_id), code: PGRST202)',
      ),
      contains('20261123_0004'),
    );
  });
}
