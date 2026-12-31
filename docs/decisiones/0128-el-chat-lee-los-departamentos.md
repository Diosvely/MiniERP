# ADR 0128 · El chat lee el resultado por departamentos, y dice «no tengo acceso»

- **Fecha:** 2026-12-30
- **Versión:** v1.16.0 (migración `0153_chat_departments.sql`, fase 135)
- **Estado:** aceptada (Diosvely, 2026-12-30). Amplía la [ADR 0126](0126-preguntale-a-tu-empresa.md)

El número 0127 es del tablero de Power BI con flujo de caja.

## Contexto

Diosvely preguntó al chat, sobre el hotel: «Al cierre de julio de 2026, ¿en qué departamentos se desvía el resultado del presupuesto y qué medidas propondrías?». El chat contestó que el ERP no tenía datos de
presupuesto. No era verdad: están en el informe USALI desde la v1.11.0. Fallaban dos cosas: ninguna de sus consultas leía ese informe, y sus instrucciones le mandaban decir «el ERP no lo calcula».

## Decisión

1. **Una consulta más, `real_contra_presupuesto`.** Da, de un mes o del acumulado, cada línea del informe con su presupuesto y su diferencia, los indicadores, las cuentas que se desvían y, si se desvía la comida, qué parte
   es de cantidad y cuál de precio según el escandallo.
2. **La consulta dice cuántas desviaciones hay.** En julio solo se desvía una cuenta. Si se piden tres, un modelo tiende a rellenar: por eso la respuesta lleva escrito que no hay más.
3. **«Desde este chat no tengo acceso a ese dato».** El chat no conoce todo el ERP, así que no puede decir que algo no existe.
4. **Puede proponer medidas de gestión.** Es un cambio frente a la ADR 0126, que solo le dejaba explicar. Las causas se presentan como hipótesis, cada medida se apoya en una cifra, no se promete un ahorro y decide el usuario. En
   lo fiscal y en pedir préstamos no cambia nada: explica y manda a un asesor.

## Alternativas descartadas

- **Que el modelo reste el real y el presupuesto.** Es justo lo que la ADR 0126 evita. Las diferencias y los porcentajes llegan hechos.
- **Añadir desviaciones al caso del hotel para que haya tres.** Cambiaría cifras que ya usan el flash, el escandallo, USALI y sus pruebas. Es una decisión aparte.
- **Dar el informe USALI entero.** Seis columnas por línea y las cuentas de cada departamento no caben en 6.000 caracteres, y casi nada haría falta para contestar.

## Consecuencias y límites

- Solo para hoteles, que son los que tienen informe por departamentos. En las demás empresas lo dice y manda al flash del mes.
- Una diferencia de menos de 1 € no se cuenta: es redondeo del presupuesto.
- El escandallo del caso cubre el todo incluido. Lo que no explica (2.090,66 € en julio) sale aparte, sin repartir.
- La batería pasa a 23 preguntas. La 23 es la de Diosvely.

## Cómo explicarlo

> «Le pregunté a la IA por las desviaciones del hotel y me dijo que no había presupuesto. Sí lo había: estaba en un cajón que ella no podía abrir. Le hemos dado la llave de ese cajón y le hemos enseñado a decir
> “no puedo abrirlo” en vez de “no existe”.
>
> Lo interesante es lo que contesta ahora. Le pido tres desviaciones y solo hay una: 8.070,66 € de más en comida. Un buen controller no se inventa las otras dos. Abre la que hay: casi todo es cantidad, y
> lo que más pesa es la carne y el pescado.»
