# Project memory

## Product intent & audience

- App de gestión de liquidaciones de clases para profesores/instructores.
- Permite visualizar historial de liquidaciones, registrar pagos y consultar detalle de cada liquidación.
- Usuario final: profesor o administrador que necesita controlar facturación, comisiones y pagos por clase.

## Brand personality & voice

- Tono práctico y directo; comunicación en español (voseo).
- Interacciones claras y orientadas a tareas financieras concretas.

## Visual design & UX direction

- Sección Historial de Liquidaciones con filas clicables que abren un modal/detalle emergente.
- Botón "+" de apertura eliminado en favor de click directo sobre la fila; botón "Registrar pago" permanece por fila.
- Detalle de liquidación organizado en bloques:
  - Resumen superior: total facturado, comisión del profesor, ya pagado, saldo pendiente.
  - Tabla de clases: fecha, horario, alumno/grupo, tipo de clase, producto, importe, importe del profesor.
  - Pagos registrados: fecha, forma de pago, notas, usuario que registró.
  - Acciones al pie: Imprimir (hoja imprimible / PDF), Compartir (Web Share API con fallback a portapapeles), Descargar CSV (clases, totales y pagos).
- Preferencia por ventanas emergentes modales para vistas de detalle.

## Decisions, constraints & rationale

- Se usa Web Share API para compartir; si no está disponible, se copia resumen al portapapeles como fallback.
- CSV incluye clases, totales y pagos en un solo archivo compatible con Excel.
- La fila del historial se simplificó eliminando el botón "+" para reducir clutter; el click en la fila abre el detalle.
- "Registrar pago" se mantiene como acción independiente por fila, separada de la apertura del detalle.

## Open questions & assumptions

- Se asume que cada liquidación tiene tipo de pago con campos suficientes para el detalle (importe, importe profesor, forma de pago, notas, usuario registrante).
- Pendiente confirmar si el CSV debe respetar un formato específico o configuración regional (separadores, decimales).
- No se definió si el detalle imprimible debe llevar encabezado/membrete personalizado.