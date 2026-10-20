# Arreglos 2.0.24 → 2.0.29

Revisión del 20-oct de todo lo cambiado desde la 2.0.24 (commits bf720ef8 → 5ce05d33) más la evidencia de producción
(MESA78, Elido1, RAMON3, Pai Campo). Estado: ✅ hecho (sin commit hasta la 2.0.29) · ⏳ pendiente · 🗄️ cambio en la base
(SQL para correr en Supabase).

## A. Cola y sincronización

| # | Problema | Origen | Estado |
|---|---|---|---|
| A1 | Quitar, «−», «+» y notas iban a la cola aun con internet; un rechazo quedaba en silencio y trababa la mesa | 447bc06d | ✅ con red va directo y avisa |
| A2 | Un cambio de productos «Sin resolver» trababa toda la cuenta y se seguía pintando (producto «se queda») | 447bc06d / 623802ca | ✅ ya no traba ni se pinta |
| A3 | Una operación muerta congelaba la pantalla en la copia local | 623802ca | ✅ |
| A4 | 404 / sesión vencida cortaban toda la pasada | 5ce05d33 | ✅ cortan tras 3 seguidos |
| A5 | statement_timeout (57014) se reintenta para siempre y traba su cuenta | 623802ca | ✅ «Sin resolver» a los 20 seguidos |
| A6 | La cola completa se descifra en el hilo de la pantalla muchas veces (lentitud) | anterior | ✅ contador por metadatos + caché de descifrado por fila |
| A7 | «Descartar cuenta»: lista solo cobros del id local, no corre bajo el candado de la cola, deja el respaldo de la mesa, decide por el rol de la sesión | 5ce05d33 | ✅ vista previa real, candado, borra respaldo, PIN de supervisor |
| A8 | Comanda que no salió y tiene más de 30 min queda retenida sin avisar a cocina | 5ce05d33 | ✅ límite 2 h (cortes de 1 h salen solos) |

## B. Cuenta, división y cobro

| # | Problema | Origen | Estado |
|---|---|---|---|
| B1 | «Dividir» reescribe la cuenta al abrir (ids nuevos) y no recargaba al cerrar | bf720ef8 | ✅ abrir no toca la cuenta; parte solo lo repartido al aplicar |
| B2 | Doble toque en «Dividir» y botones de la cuenta (pantalla casi negra) | anterior | ✅ |
| B3 | Subcuentas, zonas, carritos y presentaciones no se mueven con mouse | anterior | ✅ |
| B4 | Arreglo del RD$45 dejaba la mesa siguiente en «Cargando orden» | 5ce05d33 | ✅ |
| B5 | «Pagar» queda apagado sin tope en venta rápida y en la fase previa al cobro | 9119b324 | ✅ tope de 45 s en la preparación (se pausa mientras el cajero decide) |
| B6 | Subcuenta de delivery se cobra sin el envío; subcuenta sin `checks` (offline/Hub) no deja cobrar | 22986db1 | ✅ envío una sola vez (Pagar todo o la subcuenta que cierra); sin red cobra por producto |
| B7 | «Dividir» bloqueado para siempre si hay una subcuenta protegida (pago parcial / comprobante) | bf720ef8 | ✅ sus líneas quedan fijas con candado |
| B8 | Cada «+» con red espera hasta 3 s | 5ce05d33 | ✅ máximo 1,5 s |
| B9 | Salón cuenta doble lo pendiente (altas inciertas, borradores fantasma) | 9563a96b | ✅ altas en proceso no cuentan; limpiar/descartar borran el respaldo |

## C. Impresión y comprobantes

| # | Problema | Origen | Estado |
|---|---|---|---|
| C1 | Reimprimir comprobantes viejos da «Factura inconsistente» | 22986db1 | ✅ la reimpresión imprime lo guardado; la factura nueva sigue validándose |
| C2 | Cola de impresión en la nube: vence a los 10/5 min sin avisar y `updated_at` reinicia el reloj en cada intento | 623802ca / 9563a96b | ✅ el reloj solo se reinicia con «Reintentar»; vencidas en el indicador de impresoras y en la Pre-Cuenta |
| C3 | Descuento impreso inventado cuando el total guardado es menor por otra razón (abono) | 9119b324 | ✅ solo el descuento guardado o el de sus líneas |

## D. Base de datos 🗄️ (SQL para correr; nada se toca sin OK)

| # | Problema | Estado |
|---|---|---|
| D1 | El PIN del supervisor no autoriza en el servidor borrar algo ya enviado (nunca lo hizo; 20261005_0003 solo anota quién autorizó) | ✅ APLICADA: migración 20261020_0002 corrida por el dueño; app en la 2.0.29 |
| D2 | Borrados hechos desde el producto (grupo) no salen en el reporte de Eliminaciones (`is_user_action=false`); la 0027 nunca se aplicó | ✅ APLICADA 20-oct: 20261020_0001 (0027 + grupo, con su ROLLBACK) |
| D3 | 20261016_0001: el trigger de pagos LANZA `FISCAL_DOCUMENT_ITEMS_MISSING` y dejó de prorratear — verificar si está aplicada | ✅ verificado 20-oct: NO está activa (el cobro no puede fallar por esto) |
| D4 | Índice de `order_items.promotion_id` (columna creada a mano el 17-oct) | ✅ APLICADO 20-oct (válido) |

## E. Impresión (20-oct noche, en la 2.0.29)

| # | Problema | Origen | Estado |
|---|---|---|---|
| E1 | Venta rápida imprime la comanda en TODAS las impresoras de un área con 2+ (nunca preguntaba, el equipo no tenía elección fijada) | 2026-10-03 | ✅ al cobrar pregunta una vez por área y la deja fijada (como «Enviar Pedido») |
| E2 | Android marca impresoras «desconectadas» y manda las comandas a la cola en la nube: exige leer la MAC y Android casi nunca puede; el monitor barría la red cada 30 s ocupando el puerto 9100 | 6fc437ac (2.0.13) | ✅ IP configurada que responde se acepta (solo una MAC distinta la descarta); el monitor no barre la red y marca caída tras 3 fallos seguidos |

