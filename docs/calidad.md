# Calidad: pruebas, CI y accesibilidad

Lo que antes estaba en el README. Volver al [README](../README.md).

- **Integración continua** (GitHub Actions) en cada Pull Request:
  - las 95 pruebas de la base de datos sobre PostgreSQL 16, cada una en una base limpia con todas las migraciones
    (la fase 23 vigila también que toda clave foránea tenga índice; la 34 lanza unas 300 operaciones al azar por
    empresa y exige nueve invariantes contables; la 35 compara al céntimo cinco supuestos calculados desde la norma;
    de la 69 a la 78, cada tablero cuadra al céntimo con su informe: PyG, Balance, Ratios y liquidación; la 79 exige la
    matriz de permisos y la 80, la guardiana, prueba todas las funciones contra las empresas de otro usuario; la 81,
    que la misma semilla da la misma contabilidad y que cada empresa sintética cuadra; la 82, que los tres modelos
    del Balance suman lo mismo; la 83, que ningún texto de la base de datos nombra un programa comercial; y la 84,
    que el Balance compensado, sus ratios y las tarjetas de saldos al revés dan lo que se calcula a mano; la 85, que el
    Resumen por preguntas separa compras y variación de existencias y que su cascada cuadra con el resultado; la 86,
    que las vistas de control de Power BI dan lo mismo que el ERP a cada fin de mes);
  - **449 tests de la web con Vitest**: formatos, rutas, importadores, errores, idiomas (español e inglés con las
    mismas claves), glosario, plantillas, la defensa de las funciones de IA, la lectura por páginas, el borrado por
    tandas, la fecha de trabajo, los gráficos, el análisis horizontal, la exportación a Excel y los tableros (unidades,
    trimestres, rankings, lista de control y saldos al revés) y que la tabla de roles dice lo mismo que la matriz de
    permisos;
  - lint, build y auditoría de dependencias de la web.
- **Accesibilidad** comprobada con axe-core (WCAG 2 A/AA) en las pantallas principales, en modo claro y oscuro.
- **Rendimiento** probado en local con un diario grande antes de cada entrega.
- La rama `main` está protegida: solo se fusiona con los checks en verde.
