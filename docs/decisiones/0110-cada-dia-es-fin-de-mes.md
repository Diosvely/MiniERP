# ADR 0110 · «Cada día es fin de mes»: plan diario, flash y previsión de cierre

- **Fecha:** 2026-12-24
- **Versión:** v0.99.0 (migración 0138, pruebas fase 122)
- **Estado:** aceptada (diseño v0.99.0 de Diosvely). Los criterios marcados abajo están **pendientes de validar por Diosvely**.

## Contexto

El presupuesto dice cómo debería ir el mes, y el cierre, cómo fue. Entre medias no había nada. Los cinco casos de negocio tienen
un mes con un problema, y siempre se veía al final, cuando ya no se podía arreglar.

## Decisión

1. **El plan diario sale del plan del mes.** No se escribe a mano. Se reparte según el **calendario**: un día normal pesa 1; un
   sábado de supermercado, 1,3; un domingo de asesoría, 0. Un día con peso 0 no cuenta ni como hecho ni como pendiente.
2. **Las fórmulas**, con los días contados por su peso:

   | Medida | Cómo se calcula |
   |---|---|
   | Plan hasta ayer | plan del mes × peso de los días pasados ÷ peso del mes |
   | Cumplimiento | hecho ÷ plan hasta ayer |
   | Ritmo real | hecho ÷ días pasados |
   | Ritmo necesario | (plan − hecho) ÷ días que quedan |
   | Previsión a este ritmo | hecho + ritmo real × días que quedan |
   | Previsión si se sigue el plan | hecho + plan de los días que quedan |

3. **Dos previsiones**, porque contestan a dos preguntas: qué pasa si todo sigue igual, y qué pasa si desde mañana se cumple.
4. **La cascada** explica la diferencia hasta ayer. En la mano de obra, la **productividad** se valora a la tarifa del plan y la
   **tarifa**, con las horas reales. Así la suma cuadra y cada parte tiene un responsable.
5. **El margen previsto** suma, concepto a concepto, lo real hasta ayer y el plan de los días que quedan. En un gasto fijo cuenta
   lo gastado y lo comprometido. Si no llega al plan, se supone que se gastará.
6. **El semáforo:** verde desde el 98 %, ámbar desde el 90 % y rojo por debajo. En un coste, rojo por encima del 110 %. Se puede
   cambiar en «Calendario».
7. **Es gestión.** El parte diario no crea asientos. La contabilidad sigue saliendo del parte mensual, la nómina y el almacén, y
   una comprobación avisa si no dicen lo mismo.
8. **Un motor por negocio** (`erp.flash_factory`, `erp.flash_retail`…) que lee lo que el ERP ya recoge. Todo lo demás es común.

## Cifras

**Salsas Laurisilva, 15-03-2027.** Todas salen exactas, sin ajustar ninguna.

| | Plan hasta ayer | Hecho | Cumplimiento | Ritmo | Hace falta | A este ritmo | Con el plan |
|---|---:|---:|---:|---:|---:|---:|---:|
| Mojo rojo | 900 | 850 | 94,44 % (ámbar) | 94,44 | 104,55 | 1.888,89 | 1.950 |
| Mojo verde | 450 | 480 | 106,67 % (verde) | 53,33 | 47,27 | 1.066,67 | 1.030 |

| Causa | Volumen | Productividad o cantidad | Tarifa o precio | Total |
|---|---:|---:|---:|---:|
| Mano de obra | −76,80 | −187,20 | +205,00 | −59,00 |
| Pimienta | −240,00 | +120,00 | +210,00 | +90,00 |
| Hierbas | +90,00 | +10,00 | 0,00 | +100,00 |
| Energía | −10,00 | +35,00 | | +25,00 |
| Publicidad (900 gastados + 300 comprometidos − 1.000) | | | | +200,00 |

Margen previsto: ventas 33.700 − mano de obra 11.461 − materiales 12.790 − energía 1.525 − publicidad 1.200 = **6.724**, que son
656 menos que los 7.380 del plan.

**Los cinco casos, el día 15 de su mes.** Las cifras las calcula el ERP y no se han ajustado.

| Empresa | Día | Lo que sale en rojo | Plan | Real | Margen del plan | Margen previsto |
|---|---|---|---:|---:|---:|---:|
| Supermercado | 15-08-2026 | mermas de frescos, por la avería | 1.239,88 hasta ayer | 6.000,00 | 18.788,56 | 15.280,43 |
| Hotel | 15-07-2026 | coste de la comida sobre su venta | 30 % | 36 % | 102.252,82 | 100.481,57 |
| Tienda online | 15-11-2026 | lo que deja cada pedido | 10,13 € | 6,79 € | 55.617,77 | 44.626,46 |
| Asesoría | 15-02-2026 | vencido y sin cobrar | 0,00 | 963,00 | −4.700,00 | −6.563,00 |
| Constructora | 15-09-2026 | coste previsto de la obra B | 270.000 | 320.000 | 10.402,78 | −25.152,78 |

En la tienda online también salen en rojo las devoluciones del marketplace: 20 % en vez del 12 %.

Un mes normal sale todo en verde: marzo en el supermercado, junio en el hotel y en la asesoría, abril en la tienda online y mayo en
la constructora. No todos los meses sin problema salen limpios. En febrero, la tienda online tiene en ámbar los pedidos del
marketplace (93,20 %), porque el caso reparte la mitad en los 15 primeros días y febrero tiene 28. En diciembre está en ámbar el
envío, por las devoluciones de noviembre. Y en enero la asesoría ya está en rojo: ese cliente dejó de pagar entonces.

**A mes cerrado**, la previsión del hotel coincide al céntimo con lo contabilizado en once de los doce meses. En enero hay 252 € de
diferencia. En la asesoría, febrero coincide.

## Lo que no sale como decía el diseño

- **La revisión de la asesoría es ámbar, no roja.** Se cobran 9.000 de 9.900, el 90,91 %, y el rojo empieza por debajo del 90 %. Lo
  rojo es el cliente que no paga. Con el ámbar en el 92 %, la revisión también saldría en rojo.

## Lo que no se sabe cada día

Se usa el dato del mes, aunque sea de después, con su fecha y un aviso en pantalla. Si no lo hay, el último anterior.

| Negocio | Dato | Cuándo se sabe |
|---|---|---|
| Hotel | coste de la comida | con el recuento, el último día del mes |
| Tienda online | envío por pedido | con la factura del transporte, el último día del mes |
| Asesoría | lo que se cobra de la revisión | al facturarla, el 28-02 |
| Constructora | gastado en cada obra | cada fin de mes; el coste previsto, el día que se revisa |
| Supermercado | mermas normales | el caso las anota el día 15, así que hasta entonces salen a cero; la desconocida sale en el recuento |

Los costes fijos sin dato diario se cuentan a lo que dice el plan, y la tabla lo pone: «según el plan».

## Pendiente de validar por Diosvely

- **Fiestas:** las comunes a toda Canarias de 2026 (Decreto 61/2025, BOC 88 de 5-05-2025) y de 2027 (Decreto 115/2026, BOC 133 de
  3-07-2026). No están las de cada isla ni las locales. El comercio abre todos los días menos el 1 de enero y el 25 de diciembre.
- **Ámbar de los costes:** entre el 102 % y el 110 %. El diseño solo decía cuándo es rojo; esto es el espejo de los ingresos.
- **Horas y kilos** se miran también en euros y manda la peor lectura. La pimienta va al 97,22 % en kilos y al 102,08 % en euros.
- **Plan de noviembre de la tienda online:** cuenta con los pedidos de la campaña, pero con las devoluciones de siempre y cobrando
  el envío. Por eso el envío gratis aparece como causa: −2,40 € por pedido.
- **Marzo de 2027 de la fábrica** tiene su propio plan (`operating_plan_lines`), con precios de 12 y 10 € por caja, distintos de los
  del caso de 2026 (60 y 62 €). Son cifras de práctica del diseño. Los demás meses usan el presupuesto por cajas.

## Consecuencias

- El plan de 2026 se guarda como `budget_models` con `purpose = 'daily'`. No sale en «Presupuesto», porque no tiene balance de
  partida. Si alguien guarda un presupuesto de ese año, pasa a serlo.
- Un caso nuevo prepara su plan al terminar de cargarse. En uno ya cargado lo hace la migración o un botón en «Hoy».
- La v1.00 añadirá la capacidad: si el ritmo necesario cabe en las horas que hay.

## Cómo explicarlo

> «El presupuesto me dice dónde quiero acabar el mes. Cada mañana miro tres cosas: cuánto debería llevar, cuánto llevo y a qué ritmo
> tengo que ir para llegar. Si algo se separa, la cascada me dice si he hecho menos, si he gastado más material o más horas, o si me
> ha salido más caro. En la fábrica, el 15 de marzo ya sé que voy a ganar 656 € menos. Y todavía me quedan 11 días para arreglarlo.»
