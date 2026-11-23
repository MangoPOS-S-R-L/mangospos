# Guía de Implementación: Notas de Venta en la App Dashboard

Este documento detalla cómo configurar y exponer el módulo de **Notas de Venta** desde la **App Dashboard** para que el sistema **MangoPOS** lo aplique automáticamente en el flujo de ventas y cobros.

---

## 1. Contexto y Arquitectura

* **Control Centralizado en el Dashboard:** La activación y reglas del módulo se manejan exclusivamente desde el Dashboard para evitar manipulación o cambios no autorizados desde los terminales POS.
* **Comportamiento en el POS:**
  * Al cobrar una orden a **Consumidor Final (B02 o E32)** pagada completamente en **efectivo**, el POS preselecciona automáticamente **Nota de Venta** si la función está encendida y hay cupo en el ciclo.
  * Respeta el ciclo configurado: tras emitir la cantidad límite de notas consecutivas, el siguiente cobro obliga a emitir una factura fiscal con NCF y reinicia el ciclo.
  * No consume NCF ni e-NCF, no reporta al 607 de la DGII, pero **sí ingresa dinero a caja e impacta inventario**.

---

## 2. Campos en Base de Datos (`public.business_settings`)

Toda la configuración vive en la tabla `public.business_settings` filtrada por `business_id`:

| Campo | Tipo | Default | Descripción |
| :--- | :--- | :--- | :--- |
| `sales_note_enabled` | `boolean` | `false` | **Switch principal:** Activa/desactiva la nota de venta para el negocio. |
| `sales_note_prefix` | `text` | `'NV-'` | Prefijo de la numeración impresa en tickets (ej. `NV-000123`). |
| `sales_note_limit` | `integer` | `3` | Cantidad de notas de venta consecutivas antes de exigir una factura fiscal. |
| `sales_note_count` | `integer` | `0` | *(Solo lectura)* Contador de notas emitidas en el ciclo actual. Lo maneja el servidor. |
| `sales_note_default` | `boolean` | `false` | Flag de compatibilidad. |

---

## 3. Activación de Triggers de Ciclo en Supabase

Para que el servidor PostgreSQL lleve el conteo automático y reinicie el ciclo al emitir una factura, los triggers de ciclo deben estar activos.

Ejecutar en el SQL Editor de Supabase (o mediante la migración `20261122_0001_restore_sales_note_cycle.sql`):

```sql
begin;

do $$
begin
  if to_regprocedure('public.fn_account_sales_note_cycle()') is not null then
    drop trigger if exists trg_account_sales_note_cycle on public.sales_notes;
    create trigger trg_account_sales_note_cycle after insert on public.sales_notes
      for each row execute function public.fn_account_sales_note_cycle();

    drop trigger if exists trg_account_sales_note_cycle on public.fiscal_documents;
    create trigger trg_account_sales_note_cycle after insert on public.fiscal_documents
      for each row execute function public.fn_account_sales_note_cycle();
  end if;
end $$;

commit;
```

---

## 4. Diseño Recomendado para la UI del Dashboard

Ubicar esta sección dentro de **Ajustes del Negocio** o **Configuración de Ventas / Facturación**:

```
+-------------------------------------------------------------------------+
| [Icono Descripción]  Notas de Venta (Documentos No Fiscales)            |
| Permitir emitir notas de venta numeradas para consumidor final en       |
| efectivo sin consumir secuencias NCF ni declarar a DGII.                |
|                                                                         |
|                                              [ Switch: ON / OFF ]       |
+-------------------------------------------------------------------------+
  | (Visible si está encendido)
  +---> Notas de venta antes de una factura:
        [ 3 ] notas consecutivas.
        "Tras alcanzar el límite, el siguiente cobro en efectivo emitirá
         una factura fiscal con NCF y reiniciará el ciclo."

  +---> Prefijo de la numeración:
        [ NV- ] (Ejemplo en ticket: NV-000123)

  +---> Estado del ciclo actual (Solo lectura):
        Notas emitidas desde la última factura: 1 de 3
+-------------------------------------------------------------------------+
```

---

## 5. Ejemplos de Código para la App Dashboard

### A. Consultar la configuración actual:
```typescript
const { data, error } = await supabase
  .from('business_settings')
  .select('sales_note_enabled, sales_note_prefix, sales_note_limit, sales_note_count')
  .eq('business_id', activeBusinessId)
  .maybeSingle();

const isEnabled = data?.sales_note_enabled ?? false;
const prefix = data?.sales_note_prefix ?? 'NV-';
const limit = data?.sales_note_limit ?? 3;
const currentCount = data?.sales_note_count ?? 0;
```

### B. Guardar cambios desde el Dashboard:
```typescript
async function saveSalesNoteSettings({
  businessId,
  enabled,
  prefix,
  limit,
}: {
  businessId: string;
  enabled: boolean;
  prefix: string;
  limit: number;
}) {
  const cleanPrefix = prefix.trim() || 'NV-';
  const cleanLimit = Math.max(1, Math.floor(limit || 3));

  const { error } = await supabase
    .from('business_settings')
    .upsert({
      business_id: businessId,
      sales_note_enabled: enabled,
      sales_note_prefix: cleanPrefix,
      sales_note_limit: cleanLimit,
    }, { onConflict: 'business_id' });

  if (error) {
    throw new Error(`Error al guardar configuración de notas de venta: ${error.message}`);
  }
}
```

### C. Opcional: Reiniciar el contador de ciclo manualmente:
Si un administrador desea reiniciar el contador a 0 antes de tiempo:
```sql
UPDATE public.business_settings
SET sales_note_count = 0
WHERE business_id = '<business_id>';
```

---

## 6. Verificación en el POS

Una vez guardado desde el Dashboard:
1. En el terminal POS, cerrar y volver a abrir la sesión (o cambiar de vista) para que refresque `business_settings`.
2. Al ir a cobrar una venta con cliente **Consumidor Final (B02/E32)** y seleccionar **Efectivo**:
   * El botón **"Nota de venta"** aparecerá preseleccionado con borde y check naranja.
   * Debajo se observará el indicador: *"Notas de venta utilizadas: X de Y. Después corresponde una factura."*
3. Al alcanzar el límite, el modal advertirá que corresponde factura fiscal y seleccionará el comprobante correspondiente (B02 o E32).
