# Fase actual: 2 — Productos e inventario

Estado: **en curso** (desde 2026-11-25). Plan aprobado: `docs/planes/fase-2.md`. La bitácora de la Fase 1 está en `docs/informes/fase-1-bitacora.md` y su informe en `docs/informes/fase-1.md`. Actualiza esta lista al terminar cada tarea.

## Tareas (cada una con pruebas y un PR pequeño)

- [x] 1. PR #25, aprobado y fusionado. Migraciones y seed del catálogo e inventario (`modelo-datos.md` §2.1–2.2; unidades `und`, `kg`, `l` y las 6 categorías de ejemplo), con pruebas contra PostgreSQL
- [x] 2. PR #26, aprobado y fusionado. Core: presentaciones y conversión, validación de códigos (dígito verificador, formatos, daño de Excel), saldo por movimientos y FEFO. **Pedido del usuario:** `product_costs.on_hand_milli` se actualiza en la misma transacción que cada movimiento, con una prueba de que siempre coincide con la suma de `stock_balances` del producto
- [x] 3. PR #27, aprobado y fusionado. `CreateProduct` en el servidor y en la app (outbox, `duplicate_barcode`), bajada del catálogo y réplicas en drift
- [x] 4. PR #29, aprobado y fusionado. Pantallas de Productos y Registrar por escaneo (tablet y PC), con stock inicial. **Pedido del usuario:** índice sobre `version` en cada tabla replicada, para que la bajada no recorra tablas completas
- [x] 5. PR #31, aprobado y fusionado. Editar producto, presentaciones, códigos y precios en línea (Administrador, `price_changes`), y categorías y marcas
- [x] 6. PR #34, aprobado y fusionado. Stock local, kardex, `AdjustStock` (ajustes y mermas) y PIN de Administrador para autorizar. **Vuelve aquí «Agregar lote nuevo»** al escanear un producto existente (entrada con lote, vencimiento y cantidad); en la Fase 4 también entra por las recepciones
- [x] 7. PR #36, aprobado y fusionado. Conteo físico por escaneo y `CloseInventoryCount`
- [ ] 8. Alertas en Inventario (bajo, agotado, por vencer, vencido; anticipación configurable)
- [ ] 9. Carga masiva CSV en la PC (vista previa, errores, confirmación) y etiquetas en la Éterma 58 mm
- [ ] 10. Prueba de aceptación con el usuario: 50 productos reales (mitad por escaneo, mitad por CSV), conteo de 20 por escaneo, kardex; informe en `docs/informes/fase-2.md`

## Pendientes heredados

- [ ] Prueba en dispositivo del escáner de venta con la cámara real (prototipo, Fase 0)
- [x] Spike 2 (lector USB): probado por el usuario en la PC el 2026-12-01
- [ ] Spike 5 (A4 para reportes), con la Fase 6
- [ ] Regenerar el token de decolecta antes de producción
- [ ] Imágenes de producto (decisión del usuario: después de la Fase 2)

## Bitácora

### 2026-11-25 — Inicio

- Fase 1 aprobada (informe `docs/informes/fase-1.md`).
- Plan de la Fase 2 presentado y aprobado, con estas decisiones del usuario: etiquetas en rollo en la Éterma 58 mm; imágenes después; Trabajo también pone el stock inicial al registrar; los 50 productos de la prueba, mitad con código y mitad sin código.

### 2026-11-25 — Tarea 1: esquema del catálogo e inventario

- Migración `20261125000001_catalog_inventory.sql` con todas las tablas de `modelo-datos.md` §2.1–2.2: categorías, marcas, unidades, productos, costos, presentaciones, códigos, historial de precios, cargas CSV, lotes, movimientos, saldos, ajustes, conteos y mermas.
- Reglas en la base:
  - factor de presentación > 0 y una sola base por producto, con factor 1000;
  - nombres únicos sin importar mayúsculas (categorías, marcas, presentaciones de un mismo producto);
  - código de barras único en todo el sistema;
  - lote único por producto, código y vencimiento (incluido «sin vencimiento»);
  - un movimiento nunca es 0, y un ajuste o merma exige motivo;
  - un saldo por producto y lote;
  - una línea de merma siempre resta.
- Las tablas que bajan a los equipos llevan `version` con el mismo disparador serializado de la Fase 1. `stock_losses.supplier_id` recibe su FK cuando exista la tabla de proveedores (Fase 4).
- Seed: unidades `und`, `kg`, `l` y las 6 categorías de ejemplo.
- Pruebas: servidor 91 en verde (8 nuevas contra PostgreSQL). `dart analyze` sin observaciones.

### 2026-11-25 — PR #25 fusionado; reglas nuevas del usuario

- El usuario revisó y aprobó el PR #25. Se fusionó en `main` (`d2f2cad`) con las dos ejecuciones de la CI en verde.
- **Regla nueva: cada fusión la autoriza el usuario**, aunque la CI esté en verde y aunque sea solo de documentos o de esquema. No se crea ninguna regla de permiso para `gh pr merge`. Reemplaza la regla de la Fase 1 de `docs/planes/fase-1.md` («Claude fusiona los PR cuando la CI pasa, salvo…»).
- **Pedido para la tarea 2:** `product_costs.on_hand_milli` en la misma transacción que cada movimiento de stock, con una prueba de que coincide con la suma de `stock_balances`.

### 2026-11-25 — Tarea 2: reglas del core y proyecciones de stock

- **Core** (`esquinita_core`):
  - `toBaseUnits`: pasa una cantidad de una presentación a la unidad base con su factor explícito (2 cajas x12 = 24 unidades; 3 bolsas de 500 g = 1,5 kg).
  - `checkBarcode`: dígito verificador de EAN-13, EAN-8, UPC-A y UPC-E; caracteres de Code39 y Code128; códigos dañados por Excel (notación científica, ceros perdidos), con el motivo en español.
  - `sumMovements` y `allocateFefo` (§3.2): lotes vencidos bloqueados (uno que vence hoy aún se vende), primero el que vence antes y los sin vencimiento al final; lo que falta va al lote que vence más tarde, que queda negativo; `null` si no hay lote vendible; desempate fijo, igual en todos los equipos.
- **Servidor** (migración `20261125000002_stock_projection.sql`): un disparador en `stock_movements` actualiza, en la misma transacción, `stock_balances` y **`product_costs.on_hand_milli`** (pedido del usuario). Los movimientos son inmutables: la base rechaza modificarlos o borrarlos.
- **Prueba pedida por el usuario** (contra PostgreSQL):
  - 300 movimientos al azar (entradas, salidas y stock negativo) en 4 productos, con y sin lotes; cada 25 movimientos se comprueba que `on_hand_milli` = Σ `stock_balances` = Σ `stock_movements` por producto, y que cada saldo coincide con sus movimientos;
  - 20 transacciones a la vez sobre el mismo producto y lote;
  - una transacción revertida no deja ni movimiento, ni saldo, ni `on_hand`;
  - modificar o borrar un movimiento falla.
- El prototipo del POS tenía su propio `LotTake`, que choca con el del core; se oculta el del core en ese archivo hasta que la Fase 3 lo reemplace.
- Pruebas: core 81, servidor 95 y app 236, en verde; analizadores sin observaciones.

### 2026-11-25 — PR #26 fusionado; tarea 3: alta de producto sin conexión y bajada del catálogo

- PR #26 aprobado por el usuario y fusionado (`3edc24f`).
- **Cambio pedido por el usuario en FEFO** (core y `modelo-datos.md` §3.2):
  - un producto con lotes que **todavía no tiene ninguno** se vende «sin lote» (`lot_id` nulo, saldo negativo) con el aviso de stock, como una venta sin stock local;
  - si **tiene lotes y todos están vencidos**, sigue bloqueado.
  - `allocateFefo` devuelve el reparto y `stockWarning`. Pruebas de los dos casos.
- **Core**: comando `CreateProduct` con su validación, la misma en el equipo y en el servidor:
  - una sola presentación base con factor 1000, y factores > 0;
  - nombres y códigos sin repetir, y códigos válidos;
  - precios ≥ 0;
  - stock inicial > 0, con lote si el producto lo controla y sin lote si no.
  - Mensajes en español.
- **Servidor**:
  - `CreateProduct` en el push, en una transacción: producto, costo inicial (promedio = último = costo del alta), presentaciones, códigos, lotes y stock inicial como movimientos `initial` (el disparador de la tarea 2 lleva los saldos), con `audit_log` `catalog.create`.
  - Rechaza, sin dejar nada, una categoría, unidad o marca desconocida, un producto o código interno repetido, o un autor sin `catalog.create`.
  - Un **código de barras que ya es de otro producto** (dado de alta sin conexión en dos equipos): el producto se crea igual, sin ese código; queda un conflicto `duplicate_barcode` para que el Administrador los una, y la respuesta es `conflict`.
- **Bajada**: categorías, marcas, unidades, productos, costos, presentaciones, códigos, lotes (`expires_on` como `YYYY-MM-DD`) y saldos, **por páginas** (`more`). Cada página trae las 2000 versiones más bajas después del cursor, sin partir ni saltar filas. Se cerró el `shortcut` de la Fase 1.
- **App**:
  - base local **v3** con las réplicas del catálogo y los movimientos propios;
  - `CatalogStore.recordCreateProduct` escribe el producto y su comando en **una sola transacción**;
  - códigos internos (`T2-000001`) y `29…` con la serie y el dígito del equipo, con contadores en la base cifrada que nunca se repiten;
  - un código que ya tiene otro producto en el equipo se rechaza antes de escribir;
  - la bajada recorre todas las páginas y guarda cada una antes de pedir la siguiente.
- Pruebas: core 89, servidor 101 y app 244, en verde. Nuevas:
  - comando y validaciones;
  - alta en el servidor (con y sin lotes), reenvío duplicado, `duplicate_barcode`, los tres rechazos guardados para el reenvío;
  - bajada del catálogo como JSON y por páginas (cada fila una vez, en orden);
  - alta local atómica, contadores, código repetido, la bajada que reemplaza la copia local;
  - **migración v2 → v3 conservando los datos**.
- shortcut: si el servidor **rechaza** un alta (caso raro: categoría inexistente o autor sin permiso), la copia local se queda en el equipo. La tarea 4 mostrará las operaciones rechazadas.

### 2026-11-25 — PR #27 fusionado; pendiente para la tarea 4

- El usuario revisó y aprobó el PR #27 (alta sin conexión y bajada del catálogo). Se fusionó en `main` (`d329640`) con la CI en verde.
- La tarea 4 **no** se empieza hasta que el usuario lo indique.
- **Pendiente para la tarea 4 (pedido del usuario):** agregar un **índice sobre `version`** en cada tabla replicada, para que `GET /sync/pull` (con su paginación) no haga recorridos completos:
  - `users`, `roles`, `permissions`, `role_permissions`, `user_roles`, `devices`, `settings`;
  - `categories`, `brands`, `units`, `products`, `product_costs`, `product_presentations`, `barcodes`, `lots`, `stock_balances`.
  - Va en una migración nueva del servidor, con una prueba que verifique que cada tabla de `PullService.tables` tiene su índice.

### 2026-11-27 — Tarea 4: pantallas de Productos y Registrar por escaneo

- `git fetch` no conectó con github.com (puerto 443); se trabajó desde el `main` local (`91bf36e`, con el PR #28).
- Plan aprobado por el usuario, con estos ajustes:
  - **Productos va en Más → Productos** en la tablet, y «Escanear» es Registrar. Se revisa cuando lleguen las pantallas reales de Inventario.
  - **Stock local** también suma los movimientos cuyo comando ya se **aplicó** pero que todavía no llegaron en una bajada. Así el stock no se muestra de menos si la conexión se corta entre el envío y la bajada.
  - «Agregar lote nuevo» vuelve en la **tarea 6** (anotado arriba).
  - Productos **por peso** y código repetido validado antes de guardar.
- **Servidor**: migración `20261127000001_version_indexes.sql`, con un índice sobre `version` en las 16 tablas de la bajada (pedido del usuario). La prueba revisa en `pg_indexes` cada tabla de `PullService.tables`; se comprobó que falla si falta la migración.
- **App, base local v4** (`outbox.applied_seq`):
  - Cada veredicto `applied` o `conflict` recibe un número de un contador local, una sola vez; un `duplicate` posterior no lo cambia.
  - Al terminar una bajada **completa** (última página) se guarda hasta qué número cubre: el que había cuando empezó.
  - Stock local = saldo bajado + movimientos propios `pending` o aplicados después de ese número. Los `rejected` no cuentan.
  - Se usa un contador y no la hora porque el reloj de la tablet puede moverse, y drift guarda la hora en segundos.
  - Una bajada que se corta antes de la última página no cubre nada.
- **Pantallas** (`features/catalog`):
  - **Registrar**, en tablet y PC:
    - lee el código con la cámara (sin QR), el lector o a mano;
    - si el código ya existe, abre la ficha con «Escanear otro»; si es nuevo, abre el formulario;
    - «sin código» genera un `29…`;
    - el formulario tiene unidad (und, kg, l) con precio por unidad, kilo o litro, mayorista opcional, otras presentaciones con su factor («Caja» 12 und, «Bolsa 500 g» 0,5 kg) y su código, costo (solo con `catalog.view_cost`), mínimo, lotes y stock inicial con lote y vencimiento;
    - un código que ya es de otro producto en el equipo se rechaza antes de guardar, con el nombre del producto;
    - el formulario se conserva al girar la tablet.
  - **Productos**: búsqueda por nombre, código interno o código de barras (y con la cámara en la tablet); en la PC, tabla con la ficha al lado y F2 para buscar.
  - **Ficha**: presentaciones, códigos, precios, stock por lote con vencimiento y la marca «Stock local» cuando corresponde. Si el servidor **rechazó** el alta, lo dice con su motivo (se cierra el shortcut de la tarea 3).
  - Se quitó la pantalla Registrar del prototipo y sus 3 pruebas. Queda «Editar» del prototipo de Inventario hasta las tareas 5 y 6.
- Pruebas: core 89, servidor 102 y app 252, en verde; analizadores sin observaciones. Nuevas:
  - índice por tabla;
  - stock local (pendiente, aplicado sin bajada, bajada completa, bajada cortada, duplicado, rechazado);
  - búsqueda y ficha;
  - migración v2 → v4;
  - pantallas: alta con caja, por peso, sin código con lote, código repetido, Trabajo sin costos, giro de pantalla, lista y ficha en tablet, y tabla con F2 en la PC.
- **Pendiente de prueba en dispositivo**: el escaneo con la cámara en Registrar y en Productos (SM-X133), y el lector USB en la PC (Spike 2).

### 2026-11-27 — PR #29 abierto; pendiente de revisión

- Con el hotspot, `git fetch` funcionó. `origin/main` seguía en `91bf36e`, así que no hizo falta rebasar. Se subió `phase-2/products-screens` y se abrió el **PR #29**: https://github.com/TheSilence30/La-Esquinita-Org-nika/pull/29
- **Pendiente de la revisión del usuario.** No se fusiona sin su aprobación.
- **Pruebas en dispositivo que faltan** (no se instala nada hasta que el usuario lo autorice):
  - **Tablet SM-X133**: instalar con `adb install -r`, que actualiza y conserva los datos; nunca `flutter drive` ni desinstalar. La base local pasa de v3 a v4 sin borrar nada. Probar la cámara en **Registrar** (código existente → ficha; código nuevo → formulario) y en **Productos** (botón de escaneo en la búsqueda).
  - **PC**: el **lector USB** en Registrar y en la búsqueda de Productos (Spike 2).
- **Siguiente paso exacto:**
  1. El usuario revisa el PR #29.
  2. Con su aprobación y la CI en verde, se fusiona en `main`.
  3. Con su permiso, se instala en la tablet con `adb install -r` y se hacen las pruebas de cámara; luego el lector USB en la PC.
  4. Después se empieza la **tarea 5** (editar producto, presentaciones, códigos y precios en línea, con `price_changes`), solo cuando el usuario lo indique.

### 2026-12-01 — Tarea 4 probada en la tablet

- CI del PR #29 en verde. Servidor recompilado con las migraciones de la Fase 2 (`192.168.18.12:8080`). APK de depuración instalado con `adb install -r` (permiso del usuario) en la tablet **K70_PRO_US_A**.
- **Probado por el usuario (2026-12-01):** Registrar por escaneo y Productos. «Todo funciona bien».
- **Observación del usuario:** un producto registrado no aparece en **Inventario** ni se puede **vender** (captura: «Código 7758599000668 no registrado» en Vender). Causa: Vender e Inventario siguen siendo el **prototipo de la Fase 0** (`lib/prototype/demo_store.dart`), con datos de demostración en memoria; no leen el catálogo real. Inventario real: tareas 6–8; venta real: Fase 3. **Decisión del usuario: dejarlo así**; el plan no cambia.
- El usuario agregó la regla «Responde siempre en español» a CLAUDE.md §12.

### 2026-12-01 — PR #29 fusionado; lector USB probado

- El usuario aprobó el PR #29. Una ejecución de la CI falló al descargar `libsqlcipher` (`618 jwt:expired`, fallo de red de GitHub, no del código); se relanzó, pasó, y se fusionó en `main` (`cd35aee`).
- **Spike 2, probado por el usuario en la PC (2026-12-01)** con la app Windows en release: lector USB en Registrar (código nuevo → formulario, existente → ficha), en la búsqueda de Productos (F2), 5 productos seguidos rápido sin perder lecturas, y el producto creado en la PC apareció en la tablet al sincronizar. «Sí me fue bien».
- **Siguiente paso:** la **tarea 5** (editar producto, presentaciones, códigos y precios en línea, con `price_changes`), solo cuando el usuario lo indique.

### 2026-12-01 — Tarea 5: plan aprobado

- PR #30 aprobado y fusionado (`cb727ff`). Rama `phase-2/product-editing`; **el PR queda abierto para la revisión del usuario** (los cambios de precio afectan las ventas).
- Plan aprobado con estas decisiones del usuario:
  - **solo en línea y solo el Administrador** (`catalog.edit`), cada cambio en una transacción con su auditoría; luego la app sincroniza;
  - unidad base y «controla lotes» **bloqueados siempre**; el factor de una presentación existente tampoco cambia (se desactiva y se crea otra); la base no se desactiva;
  - códigos: agregar, quitar (se desactiva) y reasignar uno quitado;
  - cada cambio de precio en `price_changes` y `audit_log` `catalog.change_price`, en la misma transacción; **motivo opcional**; aviso si queda bajo el costo promedio; historial de precios en la ficha;
  - **categorías y marcas** (crear, renombrar, desactivar) entran en esta tarea;
  - cada edición lleva un **`request_id`** (UUID de la app): si el servidor ya la aplicó, responde lo mismo que la primera vez, no «el producto cambió»;
  - **desactivar un producto con stock** se permite, con un aviso que muestra su stock.
- **Bajada sin pendientes**: el usuario pidió una cada 2 min, pero ya existe una cada **60 s** con alguien dentro (Fase 1, 2026-11-25), además de al volver al primer plano y tras cada operación. **Decisión del usuario: se queda en 60 s**, con una prueba de que un precio editado llega a otro equipo quieto sin que nadie toque nada.

### 2026-12-01 — Tarea 5: edición en línea del catálogo (PR abierto para revisión)

- **Core** (`CatalogEdit`): editar producto, agregar y editar presentaciones (nombre, precios, activa), agregar y quitar códigos, y crear, renombrar o desactivar categorías y marcas. La validación es la misma en el equipo y en el servidor. `CreateProduct` reutiliza ahora la lectura y la validación de cada presentación, sin cambiar sus reglas.
- **Servidor**:
  - `POST /catalog/edits`: solo el Administrador (`catalog.edit`); cada edición en una transacción con su `audit_log`.
  - **Precio**: cada cambio del minorista o del mayorista deja una fila en `price_changes` (anterior, nuevo, motivo opcional, usuario, equipo) y en `audit_log` `catalog.change_price`, en la misma transacción. Un cambio solo de la cantidad mínima mayorista queda únicamente en `audit_log`, porque `price_changes` no tiene esa columna.
  - **`request_id`** (migración `20261201000001_catalog_edits.sql`): la primera respuesta se guarda en la misma transacción. Un reintento con el mismo `request_id` recibe esa respuesta y no se aplica dos veces, también si llegan dos a la vez. Un `request_id` reusado para otra edición se rechaza.
  - **Versión**: cada edición lleva la `version` que mostraba la pantalla; si el servidor tiene otra, responde `stale` y no cambia nada.
  - **Protegido**: el código interno, la unidad base, «controla lotes» y el factor de una presentación existente no se cambian; la presentación base no se desactiva.
  - **Códigos**: uno en uso en otro producto se rechaza con el nombre de ese producto; uno quitado se desactiva y queda libre para otra presentación o para un alta posterior (`CreateProduct` ya no lo marca como conflicto).
  - `GET /catalog/price_changes?product_id=` da el historial de la ficha.
  - Se eligió **una sola ruta con el tipo de edición** en lugar de una ruta por recurso: el `request_id` y la auditoría quedan en un solo lugar.
- **App**:
  - En la ficha (tablet y PC), solo con `catalog.edit`: «Editar datos», editar cada presentación (precio, mayorista, motivo, activa), «Presentación», agregar y quitar códigos, «Historial de precios». En la lista de Productos, «Categorías y marcas».
  - Los cambios se hacen en diálogos, no en el formulario de alta: cada uno es una edición con su versión.
  - Avisos: un precio bajo el costo promedio pide confirmación (no bloquea); desactivar un producto con stock muestra su stock antes de confirmar.
  - Guardar de nuevo la misma edición tras un corte **reutiliza su `request_id`**; una edición distinta lleva uno nuevo.
  - Un producto registrado en el equipo se puede editar cuando ya llegó del servidor; mientras tanto, la ficha lo dice.
  - Los códigos quitados no aparecen en la búsqueda, en Registrar ni en la ficha.
  - La base local **sigue en v4**: `active` ya existía en presentaciones y códigos.
  - Tras guardar, la app sincroniza; los otros equipos reciben el cambio en su siguiente ronda (60 s como máximo con alguien dentro).
- Pruebas: core 95, servidor 120 y app 268, en verde; analizadores sin observaciones. Nuevas:
  - core: cada edición ida y vuelta por JSON, reglas de precio, motivo opcional, segunda base, dígito verificador;
  - servidor, contra PostgreSQL: precio con `price_changes` y auditoría en la misma transacción; sin motivo; renombrar sin cambiar el precio; el mismo `request_id` dos veces, también a la vez; `request_id` reusado; versión vieja sin efecto; base protegida; datos del producto con auditoría; categoría desactivada o desconocida; presentación nueva y nombre repetido; código en uso, quitado y reasignado; código quitado tomado por un alta; categorías y marcas; no encontrado; rutas (403 Trabajo, 400, 404 y 409);
  - app: cliente (mismo `request_id` al reintentar, mensajes en español, regla rota sin llegar al servidor, historial); almacén (código quitado libre, categorías y marcas con las desactivadas); pantallas (precio bajo el costo, sin motivo, desactivar con stock, rechazo en el diálogo, códigos y presentación nueva, categoría nueva, Trabajo sin ediciones, producto aún no sincronizado); **un precio editado llega solo a un equipo quieto en su siguiente ronda** (pedido del usuario).
- Se corrigió en las pruebas un desborde de la fila de búsqueda en la PC: allí «Categorías y marcas» es un botón de ícono con su descripción emergente.
- Se mantiene «Editar» del prototipo de Inventario, porque Vender e Inventario siguen siendo el prototipo (decisión del usuario, 2026-12-01). **Para la Fase 3:** la venta real debe ignorar productos, presentaciones y códigos desactivados.
- **Pendiente de prueba en dispositivo**: editar precios en la PC y ver que llegan solos a la tablet; quitar y reasignar un código con el lector USB y con la cámara (Registrar).

### 2026-12-01 — PR #31 fusionado; tarea 5 probada en los equipos

- El usuario revisó y aprobó el PR #31; se fusionó en `main` (`da116e4`) con la CI en verde.
- Migración `20261201000001_catalog_edits.sql` aplicada, servidor recompilado y reiniciado (`192.168.18.12:8080`). APK instalado en la tablet K70_PRO_US_A con `adb install -r` y app Windows en release.
- **Probado por el usuario (2026-12-01), todos los pasos bien:** editar un producto; cambiar un precio y uno por debajo del costo (con su aviso); historial de precios; desactivar una presentación; quitar un código; crear y renombrar una categoría; Trabajo sin ediciones.
- **Hallazgo: el precio no llegaba solo a la tablet quieta.**
  - **Medido:** la pantalla de la tablet se apaga sola a los 60 s (`screen_off_timeout`), lo mismo que tarda la ronda sin pendientes. Con la pantalla apagada, la tablet no hizo ninguna conexión con el servidor en 3 minutos.
  - **Causa:** con la pantalla apagada, Android pausa la app y no sincroniza. Al encenderla, la app vuelve al primer plano y sincroniza de inmediato. Como las dos cuentas de 60 s empiezan con el último toque, la pantalla se apaga justo antes de la bajada. Usando la tablet, la pantalla no se apaga y los cambios llegan en simultáneo (confirmado por el usuario).
  - **Decisión del usuario:** mantener la pantalla encendida mientras la app está en primer plano, solo en Android. Será un ajuste «Mantener pantalla encendida» en Más → Ajustes, encendido por defecto en la tablet, con `FLAG_KEEP_SCREEN_ON` desde Kotlin y sin paquetes nuevos. Al bloquear la tablet o salir de la app, la pantalla se apaga como siempre. Va en un PR propio.
- **Nota técnica:** dart_frog en Windows genera mal `build/pubspec_overrides.yaml` (ruta `C:\C:\…`). No afecta, porque el servidor se arranca desde `apps/server` con su propia resolución de paquetes.

### 2026-12-01 — «Mantener pantalla encendida» (tablet)

- Ajustes → **Este equipo** → «Mantener pantalla encendida». Solo existe en Android y solo lo ve el Administrador, como el resto de Ajustes. Viene **encendido por defecto** y se guarda en el equipo (`local_settings`, `device.keep_screen_on`), así que se aplica desde que abre la app, también en la pantalla de ingreso.
- Usa `FLAG_KEEP_SCREEN_ON` en la ventana, con el canal propio `ScreenChannel.kt` (`pe.esquinita/screen`), sin paquetes nuevos. Solo actúa con la app en primer plano: al bloquear la tablet o salir de la app, la pantalla se apaga como siempre.
- **Comprobado en la tablet K70_PRO_US_A** (APK con `adb install -r`): la ventana de la app tiene `fl=KEEP_SCREEN_ON` según `dumpsys window`.
- Pruebas: app 271 en verde; analizador sin observaciones. Nuevas: encendido por defecto en Android y aplicado al abrir; apagado se conserva al reiniciar; en Windows no hace nada; el interruptor en Ajustes. Una prueba existente detectó que la pestaña aparecía también para Trabajo; se corrigió.
- **Probado por el usuario en la tablet (2026-12-01):** con la app abierta y sin tocarla, la pantalla no se apagó y el precio cambiado en la PC llegó solo; al bloquearla, se apagó normal.

### 2026-12-01 — Tarea 6: plan aprobado

- Rama `phase-2/stock-adjustments`; **el PR queda abierto para la revisión del usuario** (toca el stock y la autorización con PIN).
- Decisiones del usuario:
  - **Entradas sin PIN:** «Agregar lote nuevo» e «Ingreso» los hace Trabajo sin PIN (decisión del 2026-11-19: Trabajo registra lotes al recibir mercadería). El **PIN del Administrador se pide solo para salidas**: mermas y correcciones que bajan el stock.
  - **PIN para autorizar:** se comprueba en el equipo (Argon2id) con el mismo contador de 5 intentos y sin la regla de los 7 días. El comando lleva `authorized_by`. El servidor lo acepta solo si ese usuario está activo, tiene `inventory.adjust`, entró alguna vez con contraseña en ese equipo (`refresh_tokens`) y **el equipo está activo** (equipo perdido). Si no, rechaza el ajuste sin tocar el stock.
  - **Motivos:** Ingreso sin compra, Corrección de stock, Merma: dañado, Merma: vencido, Merma: otro, Asignar a lote, **Consumo interno** y **Degustación / muestra**.
  - **Costo al agregar un lote:** campo opcional, solo visible y editable con `catalog.view_cost`. Si se llena, actualiza el costo promedio igual que una recepción (§3.4). Si queda vacío o lo hace Trabajo, el costo no cambia.
  - «¿Son de este lote?» cuando el producto tiene stock sin lote: dos líneas «Asignar a lote» que no cambian el total.
  - **Kardex** en línea desde el servidor (todos los equipos), con los movimientos de este equipo aún no sincronizados marcados «Pendiente de sincronizar»; sin conexión, solo los de este equipo.
  - **Conteo (tarea 7):** diseño aprobado, con la diferencia contado − esperado, el esperado tomado al contar cada producto y el conflicto `count_overlap`.

### 2026-12-01 — Tarea 6: ajustes, mermas, lotes nuevos, PIN y kardex (PR abierto para revisión)

- **Core**: `AdjustStock` con los 8 motivos.
  - Reglas: las mermas, el consumo interno y la degustación solo descuentan; un ingreso solo suma; «Asignar a lote» va dentro de un ingreso y no cambia el total; el costo va solo en un ingreso de un producto; los lotes nuevos necesitan código, fecha válida y cantidad.
  - `lowersStock` decide si hace falta el PIN.
  - `movingAverage` aplica §3.4.
- **Servidor** (en el push, idempotente, sin migraciones nuevas):
  - **Salidas**: el autor necesita `inventory.adjust`, o `authorized_by` de un usuario activo con `inventory.adjust`, que entró con contraseña en ese equipo (`refresh_tokens`) y con el equipo activo. Si no se cumple, se rechaza sin tocar el stock y con el motivo en español. El servidor nunca ve el PIN.
  - **Entradas**: `inventory.adjust` o `purchases.receive`.
  - **Movimientos**: `adjustment` o `loss` (con su fila en `stock_losses`).
  - **Lotes**: un lote nuevo con el mismo código y vencimiento que uno existente usa ese lote.
  - **Costo**: el de un ingreso mueve el promedio solo si el autor tiene `catalog.view_cost`.
  - **Auditoría**: `audit_log` `inventory.adjust` con `authorized_by`.
  - **Saldo negativo**: se aplica y queda un conflicto `negative_stock` (respuesta `conflict`).
  - **Kardex**: `GET /inventory/kardex?product_id=&offset=` (`inventory.view`, costos solo con `catalog.view_cost`), con todos los equipos, de 100 en 100 y con el saldo después de cada movimiento.
- **App**:
  - **Ficha (tablet, PC y Registrar)**: «Agregar lote nuevo» (o «Ingreso»), «Ajustar / Merma» y «Kardex».
  - **Lote nuevo**: elige la presentación y la cantidad (se convierte a la unidad base), el lote y el vencimiento (dd/mm/aaaa) o «No vence». Si el producto tiene stock sin lote, pregunta **«¿Son de este lote?»**. El costo es opcional y solo aparece con `catalog.view_cost`.
  - **Ajuste**: motivo, «Sumar / Restar» en las correcciones, lote, cantidad y nota. Si va a dejar el stock local en negativo, pregunta antes.
  - **PIN**: una salida sin `inventory.adjust` abre «Autoriza un Administrador». Se comprueba en el equipo con el mismo contador de 5 intentos, sin la regla de los 7 días, y solo lo ofrecen quienes tienen el permiso y entraron con contraseña en ese equipo. El diálogo queda en `features/auth` para reutilizarlo en la Fase 3.
  - El ajuste cuenta al instante como «stock local».
  - **Kardex**: la fecha (Lima), el tipo o motivo, la cantidad, el lote y su vencimiento, el usuario, el equipo, quién autorizó, el costo (solo con permiso) y el saldo. Los movimientos de este equipo aún no confirmados van arriba como «Pendiente de sincronizar»; los rechazados aparecen tachados con su motivo y no cuentan. Sin conexión, solo los de este equipo, con aviso.
  - La base local **sigue en v4**.
- `limaDateTime` estaba duplicado (tarea 5): ahora se usa el de `app/lima_time.dart`.
- Pruebas: core 102, servidor 131 y app 285, en verde; analizadores sin observaciones. Nuevas:
  - core: lote nuevo con «asignar a lote» por JSON; qué necesita PIN; sentido por motivo; «Asignar a lote»; costo; lotes nuevos; promedio móvil;
  - servidor contra PostgreSQL: lote de Trabajo sin PIN y sin cambiar el costo; promedio con costo del Administrador; «¿Son de este lote?»; lote existente reutilizado; salida sin PIN rechazada; merma autorizada (`stock_losses`, auditoría, kardex con saldo y costo solo con permiso, reenvío duplicado); `authorized_by` rechazado por cada condición; saldo negativo marcado; lotes solo donde corresponde; ruta del kardex;
  - app: autorizadores y PIN (mismo contador, sin 7 días); almacén (stock local, merma, lotes obligatorios); kardex con y sin conexión, y rechazado; pantallas (lote nuevo de Trabajo, fecha o lote inválidos, «¿Son de este lote?», costo del Administrador, merma con PIN incorrecto y correcto, sin Administrador en el equipo, negativo, kardex sin conexión).
- **Pendiente de prueba en dispositivo**: lote nuevo y merma con PIN en la tablet sin conexión, y su llegada al servidor al reconectar; kardex en la PC con los movimientos de la tablet.
- Para el usuario: un equipo dado de baja no puede enviar nada (403). Si se **reactiva**, sus ajustes con PIN hechos mientras estuvo de baja se aplicarían, porque el equipo ya está activo. Rechazarlos exigiría guardar cuándo se dio de baja y confiar en el reloj del equipo; se revisa si el usuario lo pide.

### 2026-12-01 — PR #34 fusionado; aviso al reactivar un equipo

- El usuario revisó y aprobó el PR #34; se fusionó en `main` (`e7df7bf`) con la CI en verde.
- **Equipo reactivado (decisión del usuario): no se hace la regla más estricta.** Al tocar «Reactivar» en Ajustes → Equipos aparece el aviso «Si este equipo hizo ajustes mientras estuvo de baja, se aplicarán al sincronizar. Revisa el kardex después.» Tiene su prueba en `admin_page_test`.

### 2026-12-01 — Tarea 6 probada en los equipos

- Servidor recompilado y reiniciado (`192.168.18.12:8080`; sin migraciones pendientes). APK instalado en la tablet K70_PRO_US_A con `adb install -r` y app Windows en release, las dos con el aviso del PR #35.
- **Dato de prueba autorizado por el usuario:** como la app aún no crea stock «sin lote» (llega con las ventas, Fase 3), se agregó en la base de desarrollo una **venta de prueba sin lote de 3 und** de «Yogurt Prueba» (movimiento `sale`, Trabajo, Tablet Principal, motivo «Venta de prueba sin lote (tarea 6, autorizada por el usuario)»). No se borra: queda en el kardex como rastro de la prueba.
- **Probado por el usuario (2026-12-01), todo bien**, en la tablet sin conexión y como Trabajo:
  - «Agregar lote nuevo» L-2 de 12 und, sin PIN y sin el campo de costo;
  - «¿Son de este lote?» → Sí: el stock sin lote quedó en 0 y L-2 con 9;
  - «Merma: dañado» de 1 und de LT-1 con el PIN del Administrador (primero uno incorrecto, luego el correcto);
  - kardex sin conexión con «Pendiente de sincronizar»;
  - al reconectar, todo llegó al servidor sin tocar nada;
  - kardex en la PC con todos los movimientos, quién autorizó y el saldo.

### 2026-12-01 — PR #35 fusionado; tarea 7: plan aprobado

- PR #35 aprobado y fusionado (`d5a92bf`).
- Tarea 7 (conteo físico): plan aprobado con las tres recomendaciones. Rama `phase-2/inventory-count`; **el PR queda abierto para la revisión del usuario**.
  - **Más → Conteo físico** hasta la tarea 8.
  - Productos no contados **sin cambio**; «No hay (0)» marca un cero.
  - **Conteo a ciegas**: el esperado no se ve al contar, solo en el cierre.
  - El conteo abierto vive en el equipo (base local) y se envía completo al aplicar (`CloseInventoryCount`). Alcance: todo el local, una categoría o una lista libre. Un solo conteo abierto por equipo; se cierra en ese equipo, con la sesión del Administrador o con su PIN.
  - Cada línea guarda su esperado (stock local al contarla), `counted_at`, `counted_by` y `pulled_at` (hora del servidor de la última bajada). El servidor marca `count_overlap` si llegaron después movimientos de otros equipos de ese producto y lote hechos antes de contar.
  - **Ajuste del usuario a «Sumar»:** si desde el primer conteo de ese producto (y lote) su stock local cambió (ventas, ajustes, o movimientos de otros equipos que llegaron con la bajada), no se ofrece «Sumar». Se muestra «Hubo movimientos de este producto desde que se contó; vuelve a contarlo completo» y solo se permite «Reemplazar», que toma el esperado de nuevo. Sin movimientos en medio, «Sumar» sigue igual. Lleva la prueba de los dos casos.

### 2026-12-02 — Tarea 7: conteo físico (PR abierto para revisión)

- **Core**: `CloseInventoryCount` con su alcance (todo, categoría o lista), sus líneas (esperado, contado, `counted_at`, `counted_by`, `pulled_at`) y los lotes encontrados en el estante. Reglas: un producto y lote una sola vez; nada negativo; la categoría si el alcance es por categoría. «No hay (0)» es una línea en 0.
- **Servidor**:
  - migración `20261201000002_inventory_count_lines.sql`: `counted_at`, `counted_by` y `pulled_at` en las líneas, y `count_overlap` entre los tipos de conflicto. El `down` la revierte sin revalidar, así que no borra conflictos guardados;
  - la bajada devuelve `server_time`;
  - el comando, en el push: aplicar exige `inventory.adjust` o `authorized_by`, con las mismas reglas que la tarea 6, ahora en `stock_rules.dart` (compartido con `AdjustStock`). Cada diferencia distinta de 0 es un movimiento `count` con la hora en que se contó y quién contó; los lotes encontrados se crean; `negative_stock` y auditoría `inventory.count_close`;
  - **`count_overlap`**: movimientos de otros equipos de ese producto y lote, hechos antes de contar y llegados al servidor después de la última bajada del equipo que contó. Se aplica igual, queda el conflicto y la respuesta es `conflict` con «Revisar: hubo movimientos de otros equipos durante el conteo».
- **App**:
  - base local **v5**: `count_drafts` y `count_draft_lines`. Un conteo cerrado queda marcado con el `op_id` de su comando, no se borra;
  - **Más → Conteo físico** en la tablet y «Conteo físico» en el menú de la PC;
  - **empezar**: todo el local, una categoría o una lista libre. Hay un solo conteo abierto por equipo y sobrevive al reinicio;
  - **contar**: escaneo con la cámara (tablet), el lector USB o el nombre. El código de una caja cuenta cajas y se convierte a unidades. Hay que elegir el lote, o «Otro lote» si no está en el sistema. **A ciegas**: el esperado no se ve al contar. Pestañas «Contado» y «Falta contar», con «No hay (0)»;
  - **contar otra vez**: «Ya contado: …» con «Sumar» o «Reemplazar». **«Sumar» solo si el stock local de ese producto y lote no cambió desde que se contó** (ajuste del usuario). Si cambió, aparece «Hubo movimientos de este producto desde que se contó; vuelve a contarlo completo» y solo queda «Reemplazar», que toma el esperado de nuevo. También cuenta un movimiento que llegó en una bajada;
  - **cierre**: esperado, contado y diferencia; el costo de cada diferencia y los totales de faltantes y sobrantes solo con `catalog.view_cost`. Avisos: operaciones sin sincronizar en el equipo, productos y lotes sin contar (no cambian) y la antigüedad del conteo. «Aplicar diferencias» va directo con `inventory.adjust` o pide el PIN del Administrador. Los movimientos `count` cuentan al instante como stock local.
- Encontrado en las pruebas: una comilla perdida en la consulta de «Contado» dejaba la lista vacía sin error visible. Se corrigió y tiene su prueba.
- Pruebas: core 104, servidor 136 y app 299, en verde; analizadores sin observaciones. Nuevas:
  - core: conteo por JSON con lote encontrado; reglas;
  - servidor contra PostgreSQL: diferencias a movimientos (sin diferencia, ninguno; «No hay (0)»); reenvío duplicado; lote encontrado y «sin lote»; Trabajo con y sin PIN; `count_overlap` (sí con un movimiento llegado después, no con uno ya conocido); lote en un producto sin lotes;
  - app: esperado y hora del servidor por línea; un solo conteo abierto; **«Sumar» sin movimientos en medio y bloqueado con un movimiento local o uno que llegó en la bajada**; «Reemplazar» que toma el esperado de nuevo; «Falta contar» por alcance; cierre (comando, movimientos locales, conteo cerrado sin borrar, lote nuevo); sobrevive al reinicio; migración v4 → v5; pantallas (a ciegas con caja de 12, «Sumar», solo «Reemplazar» tras un movimiento, «No hay (0)» y cierre con PIN sin costos, Administrador con costos y sin PIN).
- **Pendiente de prueba en dispositivo**: un conteo en la tablet con la cámara y en la PC con el lector USB, con un conteo abierto de un día para otro, y un `count_overlap` real con dos equipos.

### 2026-12-02 — PR #36 fusionado; siguiente paso

- El usuario revisó y aprobó el PR #36 (conteo físico); se fusionó en `main` (`284e8c1`) con la CI en verde.
- El usuario pidió **no preparar todavía** la prueba en los equipos. El servidor quedó apagado.
- **Siguiente paso exacto:**
  1. Aplicar la migración `20261201000002_inventory_count_lines.sql` a la base de desarrollo (`docker compose run --rm dbmate up`).
  2. Recompilar el servidor (`dart_frog build`) y arrancarlo con `.env` en `192.168.18.12:8080`.
  3. Instalar el APK en la tablet con `adb install -r` (conserva los datos; nunca `flutter drive` ni desinstalar) y compilar la app de Windows.
  4. Probar con el usuario:
     - el conteo en la **tablet con la cámara** y en la **PC con el lector USB**;
     - un **conteo abierto de un día para otro**;
     - un **`count_overlap` con dos equipos**: un movimiento en la PC mientras la tablet cuenta sin haber bajado ese cambio.
  5. Después, la **tarea 8** (alertas en Inventario: bajo, agotado, por vencer, vencido; anticipación configurable), con su plan antes de programar.
