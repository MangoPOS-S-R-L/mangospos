---
type: "rule"
date: "2026-10-28T21:45:11.510494+00:00"
question: "Doble toque en el cobro: cómo lo evita la app actual y qué exige la versión nueva"
contributor: "graphify"
outcome: "useful"
source_nodes: ["PaymentSplitDialog", "ConfirmPaymentProgressButton", "OpenCashDialog", "OrderScreen"]
---

# Q: Doble toque en el cobro: cómo lo evita la app actual y qué exige la versión nueva

## Answer

En la app actual, PaymentSplitDialog ignora teclas y toques mientras isBusy y ConfirmPaymentProgressButton se deshabilita al cobrar; OpenCashDialog ignora teclas y botones mientras _isSubmitting. Regla de la versión nueva (mangpos-aws_version, regla 9 del CLAUDE.md, 2026-10-28): la app no admite doble toque; un cajero no puede darle a Pagar dos veces y cobrar dos veces un mismo servicio. Allá cada botón de dinero lleva una bandera antes del primer await, el diálogo no se abre dos veces y el almacén rechaza la misma venta por su id ('Esta venta ya se cobró.').

## Outcome

- Signal: useful

## Source Nodes

- PaymentSplitDialog
- ConfirmPaymentProgressButton
- OpenCashDialog
- OrderScreen