# Inventario y plan de funciones de ScreensControl 0.8.3

Referencia funcional revisada el 21 de octubre de 2026. Proyecto propio para uso personal, con interfaz y código independientes. V1 identifica funciones presentes en el código de esta entrega; su compatibilidad física depende del equipo y debe verificarse por monitor. V2 y V3 son objetivos pendientes. No implica compatibilidad universal ni paridad con Lunar.

## Qué podemos controlar

| Control | Qué cambia | Condición principal |
| --- | --- | --- |
| Brillo nativo Apple | La luminosidad física de la pantalla integrada o una pantalla Apple compatible | Que macOS exponga el control para esa pantalla |
| Brillo DDC/CI | El ajuste de retroiluminación del propio monitor | Monitor, puerto, cable y adaptador deben transmitir DDC |
| Atenuación por software | Los valores de color enviados a la pantalla | Gamma disponible; no equivale a reducir la retroiluminación |
| Temperatura y ganancias RGB | El balance de los canales de color | Ajuste visual por software; no es calibración colorimétrica |
| Pantalla negra | Oculta el contenido mediante una capa o gamma | La pantalla puede seguir conectada y consumiendo energía |
| Desconexión de la integrada | Solicita a macOS retirar la integrada del escritorio durante la sesión | API privada disponible y un monitor externo activo con imagen visible |
| Apagado DDC | Pide al monitor cambiar su estado de alimentación | El firmware debe aceptar el comando; despertar por software puede fallar |

## Inventario de referencia

### Brillo, teclado y DDC

Lunar ofrece brillo físico, contraste, volumen y selección de entrada por DDC; control nativo para pantallas Apple compatibles; brillo extra en paneles XDR; atenuación inferior al mínimo; teclas de brillo/volumen y atajos de entrada. Puede dirigir las teclas a todas las pantallas o a la que contiene el cursor. Incluye CLI, ajustes por monitor y control remoto DDC mediante otro equipo conectado al monitor, útil en ciertas configuraciones DisplayLink. Su alternativa gamma oscurece la imagen sin controlar volumen ni entrada. [Fuente: funciones de Lunar](https://lunar.fyi/).

### Modos automáticos

Lunar documenta sincronización con una pantalla fuente, curvas que aprenden correcciones manuales, adaptación según posición solar o sensor de luz y horarios con transiciones. Los sensores pueden ser integrados en equipos compatibles o externos. Sus horarios admiten hora fija y eventos solares. [Fuente: Lunar Pro](https://lunar.fyi/pro).

### Energía, color y compatibilidad

Lunar distingue BlackOut y Auto BlackOut. En Apple Silicon puede desconectar lógicamente mediante una API oculta; en Intel combina otras técnicas. Gamma puede entrar en conflicto con otras apps y con ciertos perfiles/HDR. Los docks, adaptadores, DisplayLink y firmware pueden impedir DDC; monitores idénticos también dificultan la identificación. La captura de teclas multimedia y los ajustes por aplicación requieren permisos adicionales en Lunar. [Fuente: preguntas frecuentes](https://lunar.fyi/faq).

### Automatización y utilidades

Los ejemplos oficiales incluyen organizar posición/orientación, conectar Sidecar, alternar HDR, cambiar resolución, perfiles de referencia y gamma, conmutar entradas, pausas temporizadas y modo limpieza. FaceLight usa una pantalla como iluminación de videollamada. Son funciones de referencia para evaluar después, no capacidades actuales de ScreensControl. [Fuentes: automatizaciones](https://lunar.fyi/shortcuts) y [FaceLight](https://lunar.fyi/pro#facelight).

## Fases de ScreensControl

**V1 significa implementada en código, no validada en todos los equipos.** El README recoge las comprobaciones realmente ejecutadas. No se han probado automáticamente acciones de apagado, cambio de entrada o desconexión sobre pantallas reales.

La entrega también incluye `--diagnose`, diagnóstico de sólo lectura, y `--demo`, interfaz con pantallas simuladas sin escrituras al hardware. Por cada pantalla en línea, el diagnóstico incluye fabricante, modelo, número de serie, resolución en píxeles, tamaño físico en milímetros y el indicador `placeholder`.

La interfaz muestra los nombres de pantalla proporcionados por macOS, que pueden ser genéricos si el sistema no informa el modelo. La recuperación por reconexión observa cambios en los monitores externos detectados y no identifica el cable: HDMI o USB-C a DisplayPort son ejemplos de conexión, sujetos a las pruebas de cada monitor y adaptador.

ScreensControl inicia como app de barra, sin ventana ni icono en el Dock. El icono superior abre los controles rápidos y **Abrir app** abre la ventana grande. Cerrar la ventana conserva la sesión y las funciones de la app; **Salir y restaurar** restaura los ajustes y termina el proceso. La detección de pantallas se inicia con la app, aunque no se abra la ventana.

**Reconexión al retirar el último externo (0.8.2, build 11).** En la prueba física de la 0.8.1, macOS notificó la retirada del cable y dejó en línea una pantalla de relleno. La app la contó como externo y la integrada quedó desconectada. La 0.8.2 clasifica como relleno sólo las pantallas no integradas con fabricante `0x756E6B6E` (`unkn`). Las omite del selector, los nombres de externos y la ubicación del aviso flotante, y las excluye de las escrituras de brillo, gamma y DDC. Sólo un externo real, activo y con imagen visible permite desconectar la integrada.

El paso de un externo real a la pantalla de relleno cuenta como retirada del monitor para la secuencia de dos ciclos. Si la integrada tiene marca de desconexión, la app solicita reconectarla cuando pierde el último externo real o despierta sin él. Mientras conserva la marca, comprueba también la presencia del externo cada dos segundos, incluso si falta la notificación de macOS. En la prueba física de la 0.8.2 la integrada volvió en menos de un segundo al retirar el cable; queda pendiente el despertar del reposo sin monitor externo.

**Aviso de desconexión de la integrada (0.8.1, build 10).** Al iniciar la cuenta atrás desde el atajo ⌃⌥⌘D, el menú o cualquiera de las dos vistas, un panel flotante muestra «Pantalla integrada desconectada» y «Se reconectará en N s». Ofrece **Conservar** como acción predeterminada, **Reconectar ahora** y el recordatorio «⌃⌥⌘D reconecta». Comparte la cuenta atrás de 15 segundos y ambas acciones con los controles rápidos y la ventana grande. El modo `--demo` permite simular la misma desconexión.

El aviso aparece centrado en el tercio superior del área útil de un externo visible. Tiene preferencia la pantalla principal si es externa. Cuando cambia la disposición de pantallas, el panel ajusta su posición. Si en ese momento no hay un externo visible, la cuenta atrás sigue hasta que la app solicite la reconexión. En `--demo`, si sólo hay una pantalla integrada física, su escritorio representa al externo simulado. El aviso mantiene el foco en la aplicación en uso, anuncia su aparición mediante accesibilidad y se cierra al confirmar o al completarse la reconexión, también cuando vence el plazo.

**Abrir al iniciar sesión** registra voluntariamente la app mediante `SMAppService.mainApp`; al entrar en la sesión de usuario se abre silenciosamente en la barra. El mismo switch desactiva el registro. Si macOS devuelve un estado pendiente de autorización (`requiresApproval`), se debe revisar **Ajustes del Sistema → General → Ítems de inicio** y confirmar después que la app muestra el estado activo. Esta documentación describe la función; el estado del registro se comprueba en cada equipo.

| Grupo | Función que construiremos | Fase | Criterio de aceptación |
| --- | --- | --- | --- |
| Detección | Enumerar pantalla integrada y monitores, nombre, ID y conexión/desconexión | V1 | Mostrar cada pantalla con el nombre que proporciona macOS y actualizar al conectar/desconectar |
| Interfaz | App de barra de menú con controles por pantalla | V1 | Iniciar sin ventana ni icono en el Dock y manejar varias pantallas sin confundir el destino |
| Interfaz | Panel rápido al pulsar el icono superior | V1 | Brillo, color, perfiles, sincronización, recuperación y capacidades DDC; comparte la sesión con la ventana principal |
| Interfaz | Ventana grande mediante Abrir app | V1 | Cerrar la ventana mantiene la app en la barra; Salir y restaurar termina el proceso |
| Inicio | Abrir al iniciar sesión | V1 | Registro nativo voluntario, desactivable con el mismo switch; indicar autorización pendiente y abrir sólo la barra, sin ventana |
| Brillo | Lectura/escritura nativa Apple | V1 | Informar éxito real y mostrar indisponibilidad si falta soporte |
| Brillo | Lectura/escritura DDC en externos compatibles | V1 | Asociar inequívocamente servicio y pantalla; nunca escribir ante ambigüedad |
| Interacción | Ajustes continuos al arrastrar sliders | V1 | Primer envío inmediato, conservar sólo el último pendiente y enviar el valor final; objetivo 30 Hz nativo/gamma y hasta 10 Hz DDC según latencia |
| Color | Atenuación por gamma, temperatura aproximada y ganancias RGB | V1 | Conservar/restaurar el estado previo y diferenciar software de hardware |
| Energía | Switch global: pantallas apagadas y Mac activo | V1 | Reposo de pantallas de macOS y prevención de reposo automático del sistema; no cambiar ajustes permanentes |
| Recuperación | Dos ciclos completos de desconectar/reconectar monitor externo | V1 | Observar monitores sin identificar el cable, ignorar duplicados y renumeraciones; despertar/restaurar tras el segundo ciclo; prueba física pendiente |
| Recuperación | Tres pulsaciones de subir brillo en dos segundos | V1 | Observador pasivo, permiso explícito de entrada, contar DOWN/UP distintos e ignorar autorepeat; informar si falta autorización. Desde el build 14 el observador sólo existe mientras todas las pantallas están apagadas y 30 s después |
| Energía | Switch Mostrar imagen por monitor | V1 | Negro reversible por clic/Escape/atajo; última visible recupera en 60 segundos, otras pueden permanecer ocultas; no apaga retroiluminación |
| Energía | Desconexión real de un monitor externo (0.8.3) | Desactivada | Programada y cubierta con pantallas simuladas, pero la app no la ofrece: en la prueba física el Samsung LC34G55T no volvió a dar imagen hasta desenchufar su fuente de alimentación. No reactivar sin una forma comprobada de despertar el monitor. |
| Energía | Encender el monitor desconectado con teclado, trackpad o ratón (0.8.3) | Desactivada | Depende de la desconexión del monitor externo. |
| Energía | Mac activo con la tapa cerrada (0.8.3) | V1 | `pmset disablesleep` mediante un único proceso con privilegios que siempre devuelve el reposo normal. Corte con batería ≤ 20 % o estado térmico grave. Probado físicamente el 7 de diciembre de 2026: tapa cerrada más de 2 minutos sin reposo; reposo normal al apagar, salir o forzar el cierre. Cortes por batería y temperatura sólo con pruebas automáticas. |
| Interfaz | Panel superior en pestañas Imagen · Apagar · Más (0.8.3) | V1 | Revisado con capturas en modo demostración. |
| Energía | Desconexión real de la integrada y reconexión automática | V1 | Exigir un externo visible para desconectar. Con la marca presente, solicitar la reconexión al desaparecer el último externo real, aunque macOS muestre una pantalla de relleno. Retirada del cable comprobada físicamente en 0.8.2; despertar del reposo pendiente. |
| Perfiles | Guardar y aplicar perfiles locales por pantalla | V1 | Ambos paneles marcan el perfil activo durante la sesión. «Sin perfil» recupera el brillo, la temperatura, el RGB y la atenuación anteriores al primer perfil. Un ajuste manual o borrar el perfil activo conserva los valores actuales. |
| Sincronización | Copiar el porcentaje de brillo de la integrada a los externos | V1 | Activación voluntaria; sin curvas perceptuales ni equivalencia en nits |
| Recuperación | Restaurar color y salir del modo negro | V1 | Botón/atajo de emergencia y limpieza al salir normalmente |
| DDC | Contraste, volumen y selección de entrada | V1 | Habilitar sólo controles que responden a lectura DDC; cada firmware puede comportarse de modo distinto |
| DDC | Solicitud explícita de suspensión física del externo | V1 | Puede requerir el botón físico para encender; no se promete despertar por software |
| Teclado | Atajos propios de brillo y recuperación | V1 | No sustituye todavía las teclas multimedia del sistema |
| DDC | Silencio dedicado y detección avanzada de capacidades | V2 | Verificar códigos/valores por monitor |
| Teclado | Teclas multimedia y atajos configurables | V2 | Pedir permisos sólo al habilitar la función que los necesita |
| Energía | Auto BlackOut al conectar monitor | V2 experimental | Recuperación al retirar el externo y tras suspensión/despertar |
| Automatización | Horarios locales y transiciones de brillo/color | V2 | Reanudar correctamente tras despertar y permitir anularlos manualmente |
| Automatización | CLI de control y acciones de Atajos | V2 | Selector de pantalla estable y errores verificables; `--diagnose` y `--demo` ya están en V1 |
| Modos | Curvas perceptuales y offsets individuales | V3 | Calibración manual; no prometer igualdad visual con igual porcentaje |
| Modos | Sensor ambiental y posición solar | V3 | Compatibilidad comprobada; permisos/datos de ubicación sólo si se elige ese modo |
| Avanzado | FaceLight, modo enfoque y limpieza temporizada | V3 | Restauración completa; bloqueo de entrada sólo con salida de emergencia |
| Avanzado | HDR/XDR, resoluciones, rotación, disposición y Sidecar | V3 experimental | Pruebas específicas por hardware; no activar por defecto |
| Avanzado | Perfiles por aplicación, modos de referencia y ColorSync | V3 experimental | Compatibilidad verificada y restauración del perfil original |
| Red | Sensor externo y puente DDC de red | V3 opcional | Requiere equipo adicional, configuración explícita y protocolo autenticado |

## Decisiones técnicas para la primera versión

- Separar proveedor de brillo nativo, transporte DDC, ajustes gamma y pantalla negra. Un fallo de hardware no debe aparecer como éxito de software.
- Consultar capacidades antes de mostrar controles; las lecturas que fallen no deben inventar valores. Una escritura DDC puede ser aceptada por el transporte sin ser aplicada por el firmware: distinguir ambos casos cuando se pueda releer.
- Cargar funciones privadas dinámicamente y comprobar disponibilidad en ejecución. Una actualización de macOS puede cambiarlas. Usarlas en una app personal no las convierte en API pública ni garantiza distribución por App Store.
- Serializar y limitar comandos DDC, especialmente al arrastrar sliders, despertar o reconectar pantallas. Volver a descubrir servicios después de cambios de conexión.
- Capturar las tablas gamma iniciales antes de modificarlas. Restaurarlas por pantalla al salir normalmente; no sobrescribir perfiles de color del sistema. No pelear continuamente contra otra app que gestione gamma.
- Mantener las funciones automáticas desactivadas inicialmente. Una marca pendiente de integrada desconectada requiere intentar su reconexión en el siguiente arranque. La recuperación del color sigue requiriendo una acción del usuario.
- Mantener la sesión y la detección independientes de la ventana grande. El inicio de sesión usa `SMAppService.mainApp`, sin instalar LaunchAgents ni requerir privilegios de administrador. Se ejecuta dentro de la sesión de usuario, no antes de iniciarla.
- Conservar el bundle en su ubicación tras activar el inicio de sesión. Para moverlo o borrarlo, desactivar antes el registro; después de moverlo, abrirlo desde su nueva ubicación y volver a configurarlo.
- Al reemplazar la app por una nueva compilación con firma ad hoc, puede ser necesario revalidar Monitorización de entrada. El estado del permiso debe comprobarse en esa compilación antes de confiar en la recuperación por teclado.
- Para pantalla negra, conservar una pantalla utilizable, ofrecer una recuperación global y volver atrás automáticamente en la prueba inicial. Los presets no deben guardar el modo negro ni un comando de apagado.
- Para pruebas automáticas usar cálculos y proveedores simulados. Cualquier prueba real que apague, desconecte o cambie entradas debe iniciarse deliberadamente desde la interfaz.

Apple documenta las tablas RGB de Core Graphics como funciones gamma con valores entre 0 y 1; no son un control físico de retroiluminación. La implementación debe comprobar el código de error y la capacidad de la tabla de cada pantalla. [Fuente: CGSetDisplayTransferByTable](https://developer.apple.com/documentation/coregraphics/cgsetdisplaytransferbytable(_:_:_:_:_:)).

## Validación con el equipo del usuario

Antes de marcar un control como compatible: registrar modelo del Mac, versión de macOS, modelo del monitor, cable/puerto y uso de dock; comprobar lectura y un cambio pequeño reversible; verificar restauración; repetir después de suspender/despertar y de reconectar. Probar primero cada pantalla por separado. El resultado de un monitor no demuestra soporte en otro del mismo fabricante.

## Protecciones añadidas en 0.7

- Vuelta de ajustes muy oscuros tras 15 s, con confirmación de aplicación y reintento; apagado intencional independiente.
- Registro privado y atómico de originales por monitor, recuperación explícita tras cierres inesperados y bloqueo de cambios si no puede protegerlos.
- DDC separado de la interfaz mediante proceso sin privilegios, plazo por operación y límite de reintentos.
- Cierre asíncrono que no acepta nuevas escrituras mientras restaura.
- Hardened Runtime en la firma personal y scripts preparados para Developer ID/notarización. La descarga personal sigue sin notarización de Apple.
