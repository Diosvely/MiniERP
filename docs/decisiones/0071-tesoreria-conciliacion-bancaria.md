# ADR 0071 · Tesorería III: la conciliación bancaria

- **Fecha:** 2026-12-04
- **Versión:** v0.62.2
- **Estado:** aceptada (Diosvely, 04-12-2026: diseño v0.62.2, K1 a K5; AF-51 «como mejor sea»). Cierra el módulo de
  Tesorería (v0.62.0 fichas, traspasos y anticipos; v0.62.1 previsión a 13 semanas).

## Contexto

Conciliar el banco es comparar, movimiento a movimiento, el extracto con el Mayor de su 572, y explicar cada diferencia.
Es una tarea de cierre de mes de cualquier departamento financiero, y el Mini ERP no la tenía. Las diferencias tienen
siempre las mismas cuatro causas: tránsito, gastos e ingresos del banco, cobros sin registrar y errores de importe.

## Decisión

1. **Solo extractos de práctica (K1, ADR 0010).** El ERP no lee ficheros de bancos reales. No se importa la Norma 43 (el
   formato de extractos de la banca española); se explica como concepto.
   - `erp.generate_practice_statement`: copia el Mayor de la 572 del período y esconde, con una semilla, cinco
     diferencias: el último pago de los cinco últimos días queda en tránsito; un importe con dos cifras seguidas
     cambiadas (el banco tiene el bueno); una comisión; unos intereses netos; y el cobro de una factura abierta sin
     registrar. Lo que quedó en tránsito en el extracto anterior llega el primer día.
   - `erp.save_statement`: un extracto escrito a mano o con la plantilla CSV propia (fecha; concepto; importe; fecha
     valor; referencia).
   - El saldo inicial es el final del extracto anterior; si no hay, el de la 572. Los períodos de una cuenta no se solapan.
2. **Emparejar** (`erp.bank_matches`): una o varias líneas del extracto con uno o varios apuntes, si las sumas
   coinciden. Sin línea del banco, solo apuntes que se anulan entre sí (un pago mal apuntado y su contraasiento).
   - **Automático (K2):** mismo importe y fecha a ±3 días, solo con un único candidato en los dos lados.
3. **Registrar desde la conciliación (K3)** (`erp.post_bank_line`): una comisión (626 D / 572 H) o unos intereses
   (572 D por el neto + 473 D por la retención / 769 H por el bruto), ya emparejados. Clientes, proveedores, otra 57,
   anticipos e impuestos, no: van por su módulo. La retención de los intereses se calcula con el porcentaje que se
   escriba (19 % por defecto en la pantalla; comprobado en la v0.88.0, AF-55: art. 128.6.a LIS).
4. **El estado de conciliación** (`erp.reconciliation_report`): saldo del banco − lo del banco sin pareja + lo de la
   contabilidad sin pareja = saldo de la 572.
5. **Cerrar (K4)** solo si cuadra y no queda nada del banco sin explicar; cerrada no se toca. Se reabre con motivo y
   queda quién y cuándo. Una conciliación cerrada sigue viendo sus apuntes como los dejó, aunque la siguiente empareje
   el tránsito.
6. **Auditor (K5):** `bank_reconciliation` avisa de un banco con movimientos en los dos últimos meses sin conciliación
   cerrada en ese tiempo. La ficha de cada banco enseña su última conciliación.
7. **AF-51:** el anticipo de una compra de inmovilizado va a la 239 (material) o la 209 (intangible), además de la 407
   (PGC, 5.ª parte); el descuento en la factura final va siempre a **la misma subcuenta** del anticipo.
   `advances_ledger` vigila también la 239 y la 209.
8. **SEG-34:** una factura de anticipo no descuenta otro anticipo, y no guarda `advance_invoice_id`.

## Consecuencias

- Tablas `bank_statements`, `bank_statement_lines`, `bank_matches` y `bank_match_ledger`, de solo lectura para la web;
  se escriben con funciones que comprueban el permiso. El borrado de una empresa las incluye.
- Las empresas con bancos y movimientos recientes verán el aviso `bank_reconciliation` hasta que concilien.
- Pruebas: fase 89 (nueva), fases 31 (24 comprobaciones), 66, 80 (la guardiana con los extractos) y 87.
  Web: `treasury.test.js`.

## Alternativas descartadas

- **Importar la Norma 43 o los ficheros de los bancos:** sería invitar a subir datos reales (ADR 0010).
- **Emparejar solo por importe:** con dos pagos iguales en el mes se equivoca; con la fecha y el candidato único, no.
- **Ajustar la diferencia con un asiento «de cuadre»:** esconde el error en vez de explicarlo.
- **Registrar cobros de clientes desde aquí:** el cobro se aplica a su factura en su módulo, o la partida abierta no se
  cierra.

## Cómo explicarlo

- **El banco y la 572 casi nunca coinciden el último día del mes, y eso no es un error.** El error es no saber explicar
  la diferencia.
- **Cuatro causas, siempre las mismas:** lo que pagaste y el banco aún no ha cargado (tránsito); lo que el banco te
  cobró o te pagó y tú no sabías (comisiones, intereses); lo que te pagaron y no apuntaste; y los errores.
- **Un error de transcripción tiene una pista:** si cambias dos cifras seguidas, la diferencia es múltiplo de 9
  (2.140 − 2.104 = 36).
- **Por qué se concilia antes de cerrar el mes:** las comisiones y los intereses van a la PyG de ese mes.
- **Practicamos con extractos inventados** porque el Mini ERP es un laboratorio: el método es el mismo que con los de
  verdad.

## Actualización v0.88.0 (ADR 0099, 20-12-2026)

- **AF-55 · la retención del 19 % de los intereses, comprobada.** Control lo comprobó: los intereses de una cuenta
  bancaria que cobra una sociedad llevan la retención del 19 % (art. 128.6.a LIS). Se quita
  el «pendiente».
