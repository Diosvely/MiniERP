# ADR 0108 · Presupuesto general por motores: comercio, tienda online, hotel, servicios y obra

- **Fecha:** 2026-12-22
- **Versión:** v0.97.0 (migración 0136, pruebas fase 120)
- **Estado:** aceptada (diseño v0.97.0 «Presupuesto general por motores» de Diosvely). Los criterios marcados abajo están
  **pendientes de validar por Diosvely**.

## Contexto

El presupuesto de la v0.76.0 y la v0.85.0 es el de una fábrica: cajas × ficha de costo. En los cinco casos de negocio quedó
la misma fila «con apaño»: un supermercado, un hotel o una obra no venden cajas. Pero lo que cambia entre negocios es solo
cómo se estiman los ingresos y los costes variables. El resto (costes fijos, tesorería y balance) es igual en todos.

## Decisión

1. **Un modelo con motores** (`erp.budget_models`: empresa, año, motor e hipótesis). Uno por empresa y año. Una hipótesis es
   un número para todo el año o doce, uno por mes. Manda la **ficha del sector**: no deja usar el motor de otro negocio.
2. **Cada motor escribe líneas iguales** (`erp.budget_model_lines`): importe, impuesto, con quién y cuándo se cobra o paga.

   | Motor | Ingresos | Costes variables | Lee del ERP |
   |---|---|---|---|
   | Comercio | ventas de cada familia × crecimiento | coste por su margen, mermas y tarjeta | ventas del año anterior |
   | Tienda online | pedidos × precio − lo que se espera que vuelva | mercancía, comisiones y envíos | pedidos del año anterior |
   | Hotel | noches × precio + comidas y bebidas | cocina, comisiones y acogida | habitaciones de la ficha |
   | Servicios | cuotas + horas × tarifa × realización | (las horas son personal fijo) | facturas periódicas |
   | Obra | lo que falta de cada contrato + obras nuevas | su coste, repartido hasta la fecha de fin | contratos |

3. **La fábrica no se toca.** El motor `factory` llama a la v0.85.0. La fase 120 comprueba que da las mismas cifras.
4. **La tesorería** reutiliza `erp.budget_cash_lines`. Empieza con el saldo real del banco y las facturas abiertas al cierre
   del año anterior. Marca el mes más bajo.
5. **El balance previsto** (`erp.budget_balance`) parte del balance real de cierre. Cada partida se mueve con lo que se
   devenga, se cobra y se paga. Tres comprobaciones tienen que dar cero: el balance de partida, activo = pasivo + patrimonio
   neto, y lo que crece el patrimonio = el resultado del presupuesto.
6. **Si falta dinero, es una necesidad de financiación**, en el pasivo. Nunca una caja negativa.
7. **No crea asientos.** Es una previsión de gestión, no cuentas anuales, y la pantalla lo dice.
8. **Impuesto sobre sociedades:** el del año, al tipo que se escriba (25 % por defecto), queda como deuda en diciembre. Los
   **pagos fraccionados no están** (AF-54) y la pantalla avisa.
9. **Web:** «Costes › Presupuesto» elige el motor y tiene cuatro pestañas: hipótesis, resultado, tesorería y balance previsto.
   Guardar y recalcular piden confirmación.

## Cifras

**Enero de 2027** (§3.1 del diseño): **todas salen exactas**, sin ajustar ninguna.

| Empresa | Ingresos | Resultado de enero | Otras cifras |
|---|---:|---:|---|
| Supermercado | 309.000,00 | 8.432,37 | coste 225.909,90 · mermas 4.532 · tarjeta 825,73 |
| Tienda online | 123.060,00 | 13.444,82 | coste 46.872 · pasarela 1.849,18 · envíos 29.988 |
| Hotel | 453.220,00 | 128.599,85 | 2.666 noches · GOP 179.599,85 (39,63 %) · RevPAR 98,90 |
| Asesoría | 30.790,00 | 4.046,00 | IGIC 2.155,30 |
| Constructora | 98.750,00 | 5.291,66 | costes 86.666,67 · provisión que se recupera 1.250 |

**El año 2027 y la tesorería**

| Empresa | Resultado antes de impuestos | Impuesto (25 %) | Queda | Mes con menos dinero | Dinero en diciembre |
|---|---:|---:|---:|---|---:|
| Supermercado | 147.827,82 | 36.956,96 | 110.870,86 | enero: 224.001,71 | 435.735,27 |
| Tienda online | 204.764,67 | 51.191,17 | 153.573,50 | enero: 223.088,82 | 396.561,49 |
| Hotel | 1.455.648,57 | 363.912,14 | 1.091.736,43 | febrero: 1.696.168,90 | 3.562.098,71 |
| Asesoría | 48.552,00 | 12.138,00 | 36.414,00 | enero: 79.787,52 | 138.636,10 |
| Constructora | 73.500,00 | 18.375,00 | 55.125,00 | **marzo: 31.287,43** | 214.102,33 |

**¿Quién necesita financiación? Ninguna de las cinco.** El diseño esperaba que fuera la constructora, en primavera. Es la más
justa, y su peor mes es marzo, pero le quedan **31.287,43 €**. No se ha ajustado nada para que faltara dinero.
Depende mucho del plazo de cobro. Si las certificaciones de 2027 se cobraran a 75 días en vez de 60, faltarían 30.382,46 € en
junio (desde mayo). A 90 días, 74.801,76 € en abril.

**Balance previsto a 31-12-2027** (las tres comprobaciones, a cero en los doce meses de las cinco empresas)

| Empresa | Activo | Pasivo | Patrimonio neto |
|---|---:|---:|---:|
| Supermercado | 775.235,27 | 364.727,06 | 410.508,21 |
| Tienda online | 501.872,73 | 116.588,59 | 385.284,14 |
| Hotel | 7.582.776,64 | 2.223.987,34 | 5.358.789,30 |
| Asesoría | 159.321,60 | 33.570,60 | 125.751,00 |
| Constructora | 613.359,01 | 102.734,01 | 510.625,00 |

## Medidor de los cinco casos

La fila «Presupuesto» pasa de «con apaño» a **cubierta** en los cinco casos (ADR 0103 a 0107).

| | Antes de los casos | Con los casos (ADR 0107) | Ahora |
|---|---:|---:|---:|
| Financiera | 37 / 61 (61 %) | 61 / 61 (100 %) | 61 / 61 (100 %) |
| Gestión | 2 / 22 (9 %) | 17 / 22 (77 %) | 22 / 22 (100 %) |
| **Total** | **39 / 83 (47 %)** | **78 / 83 (94 %)** | **83 / 83 (100 %)** |

La v1.0.0 añade una fila de gestión a la fábrica, ya cubierta: el balance de carga y capacidad y lo que cuestan las salidas
([ADR 0111](0111-carga-y-capacidad-en-personas.md)).

**El 100 % es de estas 83 operaciones, no de todo lo que hace una pyme.** Para una pyme española normal, la estimación del
diseño es un 80-85 % en financiera y un 85 % en gestión. Aún frenan: las subvenciones, los impuestos diferidos, los errores y
cambios de criterio, los hechos posteriores al cierre, las operaciones vinculadas, el IVA peninsular con casos propios y los
criterios pendientes de validar.

## Cómo explicarlo

**Un presupuesto contesta tres preguntas.** ¿Ganaré dinero? El resultado. ¿Me llegará el dinero? La tesorería. ¿Cómo quedará
la empresa? El balance previsto.

**Cada negocio cuenta otra cosa.** El hotel cuenta noches; la asesoría, horas; la obra, lo que le falta por hacer. Eso es el
motor. A partir de ahí, todos pagan nóminas, alquiler e impuestos igual.

**Ganar no es cobrar.** La constructora gana todos los meses, pero en marzo le quedan 31.287 € de los 119.085 con los que
empezó. Paga a su gente cada mes y cobra a los 60 días.

**El balance es la prueba.** Si el presupuesto dice que se ganan 55.125 €, el patrimonio neto tiene que crecer justo eso. Si no,
alguna cuenta está mal.

**Las hipótesis mandan.** Un hotel al 86 % los doce meses gana mucho. Cambia febrero al 50 % y se ve cuánto cuesta.

## Alternativas descartadas

- **Un presupuesto distinto para cada sector:** la tesorería y el balance estarían escritos cinco veces.
- **Copiar los datos del año anterior en el modelo:** si cambia una factura periódica o un contrato, basta con recalcular.
- **Calcular el balance como diferencia, para que cuadre siempre:** entonces no comprobaría nada.

## Pendiente de validar por Diosvely

**Decisiones que he tomado porque el diseño no las fijaba.** Las primeras hacen el año más favorable:

- **Hotel:** ocupación del 86 % y 115 € por noche los doce meses, como dice el diseño. En 2026 la ocupación fue del 70 al 88 %.
  Seguros, tributos, intereses, amortización y comidas del personal no suben, porque solo así sale el GOP exacto. El 51,63 %
  de los ingresos lo paga el turoperador a 60 días, como en 2026.
- **Tienda online:** el 5 % se aplica a los pedidos de cada mes de 2026. Noviembre conserva su pico, pero con las devoluciones
  y el envío normales, no los de su campaña.
- **Impuesto sobre sociedades de 2026:** los casos no lo calculan al cierre, así que en julio de 2027 no sale ese pago. Si está
  en la 4752, el programa lo paga el 25 de julio.
- **Amortización:** en la tienda online y la asesoría sube un 2 %, porque las cifras exactas del diseño lo piden (15.606 y
  26.744). Una amortización real no sube con los precios. En el supermercado no sube.
- **Obra:** la obra C lleva la misma mezcla de costes que la nave (30 % materiales, 40 % subcontratas, 30 % personal), va sin
  IGIC por inversión del sujeto pasivo y se certifica lo que se hace. Lo que falta de cada contrato se reparte por igual.
- **Supermercado:** no se presupuestan la falta de caja de 2026 ni la avería de agosto.
- **Existencias y préstamo:** las existencias no cambian (salvo las devoluciones esperadas). El hotel no devuelve capital en
  el año y sus intereses no cambian.
- **IGIC a compensar:** pasa de un trimestre al siguiente y no se pide la devolución. La tienda online acaba 2027 con 52.775,24 €
  a su favor y la constructora con 23.590,01 €.
- **Nómina:** el coste se reparte entre sueldo, Seguridad Social e IRPF con tres porcentajes que se pueden cambiar.

**Criterios fiscales:** el tipo del 25 % (15 % para una empresa nueva) es un dato que se escribe, sin comprobar los requisitos.
El plazo del IGIC del cuarto trimestre (AF-53) sigue pendiente: se usa el día 20, como en la v0.85.0.

**Notas de control:** el ERP no usa la cuenta 436. El cliente dudoso sigue en la 430 con su 490 (ADR 0034). El archivo
`plan-casos-sectoriales.md` no está en el repositorio.

## Lo que queda

- Los pagos fraccionados del impuesto sobre sociedades (AF-54).
- El presupuesto por departamentos del hotel, y los escenarios y el acierto de la previsión para los motores nuevos.
