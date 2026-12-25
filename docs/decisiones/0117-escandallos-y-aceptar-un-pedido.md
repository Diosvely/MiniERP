# ADR 0117 · Escandallos, «¿Acepto este pedido o reserva?» y los indicadores que faltaban en el hotel

- **Fecha:** 2026-12-25
- **Versión:** v1.6.0 (migración `0142_recipes_accept_order.sql`, pruebas `test_fase126` y `frontend/tests/recipes.test.js`)
- **Estado:** aceptada (diseño de Diosvely, «Hotel II-a»)

## Contexto

En julio la cocina del Hotel Cardón Azul gastó 8.070,66 € más de lo que permite su margen objetivo (v0.93.0). El programa decía cuánto, pero
no por qué. Tampoco ayudaba a contestar a un grupo que pide habitaciones baratas, y a la ficha del hotel le faltaban indicadores de coste.

## Decisión

1. **El escandallo es una pieza común.** Componentes con cantidad, precio y rendimiento para una ración, una persona y día, un menú o una
   pieza. Coste = cantidad × precio ÷ rendimiento. Sirve igual para un hotel que para un obrador.
2. **El consumo real es el detalle del recuento de la familia** (ADR 0103): lo que había + lo comprado − lo que queda − lo que se llevó otro
   servicio. No puede sumar más que el recuento. Cada mes guarda el estándar con el que se midió: cambiar la receta no cambia el pasado.
3. **La desviación, en cantidad y precio:** la cantidad al precio previsto y el precio con la cantidad real, como en los costes estándar
   (ADR 0085). La parte del precio es lo que queda, así las dos suman siempre el total al céntimo.
4. **Lo que el escandallo no explica se enseña y no se reparte.** De los 8.070,66 €, el todo incluido explica 5.980,00 €. Quedan 2.090,66 €.
5. **«¿Lo acepto?» decide con el margen de contribución** menos lo que se pierde con los clientes que se quedan sin sitio. El coste completo se
   enseña al lado, con su aviso, y no decide. La misma función vale para noches, unidades u horas.
6. **El sitio se mira en las fechas de la petición,** no en el mes entero.
7. **Seis indicadores nuevos en la ficha del hotel:** TRevPAR, CPOR, coste completo por habitación, coste por comensal, bebida por comensal y
   habitaciones limpias por hora. Sin el dato del mes, el indicador queda vacío.
8. **Todo es gestión.** Ninguna función crea asientos.

## Las cifras del caso (julio de 2026, datos ficticios)

| Qué | Cifra |
|---|---|
| Escandallo del todo incluido | 15,00 € previstos y 17,50 € reales por persona y día |
| 2.392 personas y días | 35.880,00 € previstos, 41.860,00 € reales: 5.980,00 € de más |
| Cascada | carne: cantidad 3.348,80 y precio 657,80 · verdura 897,00 · pan 358,80 · bebidas 717,60 |
| Grupo: 40 noches a 55 € | coste variable 6,30 €; deja 1.948,00 €; se acepta |
| El mismo grupo con el hotel al 99 % | quita 36 noches a 133,70 €; se pierden 2.865,20 €; se rechaza |
| Ficha | TRevPAR 134,39 · CPOR 30,20 · coste completo 58,13 · 1,89 habitaciones por hora frente a 2 |

**Los 2.090,66 € no son del restaurante a la carta ni del bar.** El 30 % de coste objetivo se aplica a lo que el paquete ingresa por la comida
(93.600 €, así que 28.080 €). El escandallo pide 35.880 €, 7.800 € más. Los demás servicios gastaron 5.709,34 € menos que su 30 %. Por eso
7.800,00 − 5.709,34 = 2.090,66. La lectura es otra: el paquete se vende barato para lo que se come.

**El 99 % depende de cómo se mire.** Con el mes entero quedarían 31 noches libres, el grupo quitaría 9 y aceptar aún dejaría 744,70 €. En sus
cuatro noches (400 habitaciones) quedan 4 libres. El grupo compensa mientras quite 14 noches o menos.

## Lo que se descartó

- **Culpar del resto a la carta:** los números no lo dicen.
- **Decidir con el coste completo:** rechazaría un grupo que deja 1.948 € con el hotel a medias.
- **Una familia contable para las bebidas:** cambiaría las cuentas y las cifras del caso de la v0.93.0. Se separan dentro del escandallo.
- **Bajar el estándar o el objetivo para que cuadre:** taparía lo que se quiere ver.

## Supuestos y límites

Pendiente de validar por Diosvely:

- El grupo son 10 habitaciones durante 4 noches, desde el 13 de julio.
- El equipo de pisos trabajó 1.344 horas en julio (8 personas, 21 días de 8 horas). La norma es de 2 habitaciones por hora.
- Las existencias de cada componente son iguales al empezar y al acabar el mes, como en el recuento de la cocina.
- Los 133,70 € del cliente desplazado no restan el desayuno que ese cliente lleva incluido. No cambia ninguna de las dos decisiones.

Fuera de esta versión: reservas futuras y su ritmo, previsión de ocupación, estancia media, anulaciones y cuadre diario.

## Cómo explicarlo

«Un escandallo es la receta con precios: dice que dar de comer a una persona un día debería costar 15 €. Si costó 17,50 €, miro componente a
componente si se usó más o si se pagó más caro. Y si un grupo me pide un precio bajo, me pregunto dos cosas: cuánto me cuesta de más tenerlo y
a quién dejo sin habitación. Con el hotel a medias, casi cualquier precio por encima de 6,30 € deja algo. Con el hotel lleno, no.»
