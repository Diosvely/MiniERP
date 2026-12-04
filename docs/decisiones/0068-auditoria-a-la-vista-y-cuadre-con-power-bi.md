# ADR 0068 · Auditoría a la vista y el cuadre con Power BI

- **Fecha:** 2026-12-02
- **Versión:** v0.61.2
- **Estado:** aceptada (Diosvely, 02-12-2026: F1 a F4 del diseño). Tercera parte de la experiencia visual (fase 2), con
  las fichas AF-41, AF-43, AF-44 y AF-46 de Control.

## Contexto

El tablero de Power BI de Diosvely tiene dos páginas que el Mini ERP aún no llevaba a su manera:

- **«Alertas»:** una tabla de saldos al revés, primero los errores, con lo que debería ser y dónde va cada uno;
- **«Cuadre»:** el informe frente a las cifras de control del ERP y **las reglas que sigue el informe**, R1 a R8.

Para cuadrar desde Power BI, `bi.control_estados` (ADR 0050) ya traía el Balance y la PyG a cada fin de mes, pero los
ratios **solo al cierre** y nada de los saldos al revés.

## Decisión

1. **«Saldos al revés» en tabla** (F1), como vista por defecto: gravedad (✕ error, ! aviso), subcuenta, saldo con su lado
   (D o H), lo que debería ser, la partida en la que la presenta el Balance, por qué y el enlace al Mayor. Las tarjetas
   siguen a un clic. Al lado, el bloque «¿Me puedo fiar?» de la v0.61.0, con la alarma de la prueba ácida.
2. **«Reglas que sigue este informe»** (F2), plegadas al pie del Balance (R1 a R7), de la PyG (R2, R3, R5 y R7) y de
   Ratios (R1 y R8). Cada regla, en una frase y con su fuente cuando la hay (Marco Conceptual del PGC, RD 1514/2007 y
   1515/2007; la NIC 34, párrafo 20, solo como criterio del ERP para la comparación de la PyG, porque el PGC regula la
   comparación en las cuentas anuales, NECA 8.ª). Son las reglas que el ERP ya cumplía; ahora se pueden leer.
3. **Dos vistas de control para Power BI** (F4: solo empresas demo y solo lectura para `powerbi_reader`, como todo `bi`):
   - `bi.control_tablero`: las cifras y los ratios del «Resumen de dirección» a cada fin de mes
     (`erp.dash_metric_values`);
   - `bi.control_saldos_reves`: las subcuentas con saldo al revés a cada fin de mes (`erp.balance_anomalies`).
4. **Fichas de Control:**
   - **AF-41** (texto): el periodo medio de pago usa toda la partida «Proveedores» (ADR 0018);
   - **AF-43** (texto): las provisiones se registran sin descontar; no hay actualización financiera de las de largo plazo
     (ADR 0035 y la ayuda de Provisiones). El glosario no tenía la entrada «Provisión»: no se añade (cada término del
     glosario necesita su concepto en la base de datos);
   - **AF-44** (texto): la partida 4 incluye también el deterioro de existencias (ADR 0066) y la variación es de 610 a
     612 (ayuda de `INVVAR`);
   - **AF-46** (F3, código): `erp.tax_settlement_calc` devuelve, además del neto, la diferencia del devengado y la del
     deducible con el libro registro; la liquidación avisa si cualquiera no es cero. El neto (`difference`) no cambia,
     ni lo ya liquidado.

## Consecuencias

- Ninguna cifra de los informes cambia.
- Una página de cuadre en Power BI puede comparar los ratios y los saldos al revés a **cualquier fin de mes**, leyendo
  las cifras del ERP en vez de teclearlas (`docs/powerbi/GUIA.md`, apartado 7 bis).
- Pruebas: fase 86 (las dos vistas iguales que el Balance, la PyG y `balance_anomalies`, mes a mes; solo la demo;
  `powerbi_reader` las lee y la web no; el tablero de saldos al revés con su alarma) y fase 7 (la regresión de AF-46: dos
  apuntes opuestos de 7, el neto da 0 y los dos lados avisan). Web: las reglas de cada informe y sus textos en los dos
  idiomas.

## Alternativas descartadas

- **Una página «Cuadre» en el Mini ERP:** el ERP es el propio control; lo útil son las reglas y las vistas para que
  otro informe cuadre con él.
- **Calcular los ratios de `control_estados` a cada fin de mes:** cambiaría una vista que ya usan informes hechos; una
  vista nueva no rompe nada (GUIA, apartado 8).
- **AF-46 bloqueando la liquidación** si un lado no cuadra: el neto es lo que se declara; basta con avisar para que se
  revise.

## Cómo explicarlo

- **Primero los errores.** Una caja en negativo no puede existir: se corrige. Un proveedor con saldo deudor puede ser un
  anticipo: se revisa. La tabla los separa con ✕ y !, y cada fila lleva a su Mayor.
- **Un informe que dice sus reglas se puede auditar.** Si alguien pregunta por qué un banco en descubierto está en el
  pasivo, la respuesta está al pie del Balance: R1, no se compensa.
- **El cuadre de Power BI sin teclear cifras.** Antes había que copiar las cifras del ERP para compararlas; ahora Power BI
  las lee de `bi` a cualquier fin de mes.
- **Dos errores que se anulan siguen siendo dos errores.** Si se apuntan 7 € de más en el IVA soportado y 7 € de más en
  el repercutido, el neto cuadra; por separado, no. La liquidación ahora lo dice.
