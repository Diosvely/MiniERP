# Guía · El tablero con flujo de caja, leyendo de Fabric

Diez páginas con menú: Resumen, Evolución, Simulador, Resultados, Balance, Flujo de caja, Ratios, Alertas, Cuadre y Diario. Datos ficticios. El porqué está en el
[ADR 0127](../decisiones/0127-tablero-con-flujo-de-caja.md).

## Antes de empezar

- El primer informe ya te funciona ([su guía](GUIA-INFORME.md)). Este usa la misma dirección y la misma cuenta.
- La capacidad de Fabric está encendida.
- La carpeta [`powerbi/`](../../powerbi) descargada **entera**. El archivo `brujula-fabric.pbip` no funciona sin las dos carpetas que tiene al lado.

## Parte A · Abrirlo

1. Haz doble clic en `brujula-fabric.pbip`. Se abre **sin datos**: es normal.
2. Si pregunta por un **objeto visual personalizado**, acéptalo. Es «HTML Content», el mismo que usa Brújula 8, y dibuja las tarjetas y los gráficos. Hace falta internet la primera vez.
3. En **Inicio**, pulsa la flechita que hay debajo de **Transformar datos** y elige **Editar parámetros**.
4. En **Servidor**, borra lo que hay y pega tu dirección (la misma que en el primer informe). En **Almacen**, deja `lh_minierp`. Pulsa **Aceptar**.
5. Si sale una barra amarilla con **Aplicar cambios**, púlsala. Si no sale, pulsa **Actualizar**.
6. Si pide iniciar sesión, elige **Cuenta de Microsoft**, entra con tu cuenta de Fabric y pulsa **Conectar**.
7. Espera a que se carguen las tablas y **guarda** con Ctrl+S.

En Power BI Desktop, los botones y el menú se pulsan con **Ctrl + clic**. Una vez publicado, con un clic normal.

## Parte B · Comprobar que es verdad

Arriba a la derecha elige la empresa, **2026** y **diciembre**. Abre **Cuadre** en el menú. Para el hotel tiene que salir:

| Tarjeta | Diferencias | Cifras comparadas |
|---|---|---|
| Balance | **0** | 50 |
| Resultados | **0** | 22 |
| Flujo de caja | **0** | 22 |
| Ratios | **0** | 21 |

Y en **Flujo de caja**: explotación +1.336.999 €, dinero en el banco 1.636.999 € y el punto más bajo en marzo, con 277.161 €.

Cambia **Hasta** a otro mes: las diferencias siguen en 0. Se comparan menos cifras, porque el Mini ERP da el estado de flujos y la mayoría de los ratios solo al cerrar el año.

Si has contabilizado algo nuevo en el hotel, tus cifras serán otras. Lo que no cambia es el cero.

## Cómo se usa

- **Los tres filtros de arriba** valen para todas las páginas. Si hay más de una empresa, elige una: si no, se suman todas.
- **Evolución mensual:** los botones Ventas, EBITDA, Resultado y Caja cambian el gráfico.
- **Simulador:** elige cuánto cambian las ventas y cuánto las compras y el personal. Lo demás no se mueve.
- **Resultados y Balance:** pulsa **+** en una partida para ver sus cuentas.
- **Flujo de caja:** cambia entre método directo e indirecto. Ese estado es del año entero, elijas el mes que elijas.

## Si algo falla

| Lo que pasa | Qué hacer |
|---|---|
| Se ven las tablas pero no las tarjetas ni el menú | Falta el objeto visual. En **Visualizaciones**, pulsa los tres puntos **(…) → Obtener más objetos visuales** y busca «HTML Content». Si tu organización no lo permite, lo tiene que autorizar su administrador |
| Un recuadro dice que hay un error en una fórmula | Copia el texto del error: dice qué fórmula es |
| Los botones no hacen nada | En Desktop es **Ctrl + clic** |
| «Elige una empresa en el filtro de la derecha» | Hay varias empresas cargadas y se están sumando todas |
| Hay diferencias en Cuadre | Las que fallan salen arriba y en rojo. Actualiza el informe. Si sigue, ejecuta otra vez los tres cuadernos |

Los fallos de conexión están en la [guía del primer informe](GUIA-INFORME.md).
