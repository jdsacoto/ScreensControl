# Validación de ScreensControl 0.8.4

## Publicación de 0.8.4 (build 15)

Hecha el 20 de diciembre de 2026. El código es el del build 14, descrito en la sección siguiente; sólo cambian el número de versión y el de build.

Comprobado:

- `swift test --disable-sandbox`: 212 pruebas, 0 fallos. `bash scripts/test-portable.sh`: 212 pruebas, 5933 aserciones, 0 fallos.
- `bash scripts/build-app.sh` generó la 0.8.4 (build 15) con firma verificada. `--diagnose` informó versión 0.8.4, build 15 y `readOnly: true`.
- Con el build 14 instalado se fotografió la barra de menús con `screencapture`. El aviso de macOS, que el sistema llama «System & App Protection Override in use», dejó de estar en azul al no haber escucha. Quedó en blanco, sin número, hasta reiniciar el Mac; después ya no aparecía. Tras el reinicio la app se abrió sola al iniciar sesión y `CGGetEventTapList` no listaba ninguna escucha suya.
- Ese mismo aviso se pone en azul mientras otra app inspecciona o maneja ScreensControl por accesibilidad; eso no depende de la app.

Sin comprobar:

- El observador real se ejercitó con el build 14 y no se repitió con el build 15.
- El build 15 no se instaló en el Mac de pruebas.
- Siguen sin probar el permiso de Monitorización de entrada tras el cambio de firma y las tres pulsaciones físicas con las pantallas apagadas.

## Tecla de recuperación: escucha sólo con todas las pantallas apagadas (0.8.3, build 14)

Hecho el 20 de diciembre de 2026. macOS 27.3 muestra en la barra de menús el aviso «Accessing keyboard and mouse» mientras una app mantiene una escucha de teclado. El build 13 la creaba al abrirse y la mantenía hasta salir: `CGGetEventTapList` la listaba a nombre de ScreensControl, de sólo lectura y con máscara `0x4000` (sólo teclas multimedia).

- La escucha existe sólo mientras ninguna pantalla muestra imagen: con **Pantallas apagadas · Mac activo** encendido, o con todas las pantallas en negro, suspendidas, desconectadas o con un ajuste demasiado oscuro. Sigue 30 segundos después de que vuelva la imagen y luego se quita. La regla está en `RecoveryKeyListening`; la conecta `RecoveryKeyListeningController`.
- Con una pantalla visible, tres pulsaciones de subir brillo ya no hacen nada. Control + Opción + Comando + R sigue funcionando siempre.
- No escucha cuando macOS apaga las pantallas por inactividad, ni con una recuperación pendiente de una sesión anterior.
- El panel dice «Tecla de recuperación lista» cuando hay permiso y no hay escucha. **Activar tecla de recuperación** crea la escucha un instante para comprobar que macOS la permite y la quita.

Comprobado:

- `swift test --disable-sandbox`: 212 pruebas, 0 fallos. `bash scripts/test-portable.sh`: 212 pruebas, 5933 aserciones, 0 fallos. Catorce pruebas nuevas cubren la regla, la cola de 30 segundos, un reloj inválido y el estado «todas apagadas» de la app en modo demostración.
- Un ejecutable temporal ejercitó el observador real con las pantallas simuladas y consultó `CGGetEventTapList` tras cada paso: sin escucha con pantallas visibles; una escucha de sólo lectura con máscara `0x4000` al apagar todas; la misma durante la cola; ninguna al terminar la cola, con una sola pantalla en negro, tras la comprobación del botón y al salir. Se ejecutó desde una terminal con permiso de Monitorización de entrada.
- `bash scripts/build-app.sh` generó la 0.8.3 (build 14) con firma verificada, instalada en `/Applications`. Con la app abierta y las pantallas visibles, `CGGetEventTapList` no lista ninguna escucha de ScreensControl. El inicio de sesión sigue activado (`sfltool dumpbtm`).

Sin comprobar:

- No se fotografió el aviso de macOS; que desaparece se deduce de que ya no hay escucha.
- No se leyó en el build 14 instalado el estado del permiso de Monitorización de entrada. Los builds anteriores con firma ad hoc necesitaron revalidarlo.
- No se probaron las tres pulsaciones físicas con las pantallas apagadas en el build 14.

## Correcciones del modo de tapa cerrada en 0.8.3 (build 13)

Hechas el 7 de diciembre de 2026, a partir de la prueba física del build 12 que se describe más abajo:

- Si pasan 2 minutos sin la contraseña, la app dice «Se canceló: pasaron 2 minutos sin la contraseña. Si el diálogo de macOS sigue abierto, pulsa Cancelar y vuelve a encender el switch.» Antes decía «macOS no confirmó el cambio; se ha cancelado.». El plazo y el texto salen de `LidAwakePolicy.confirmationTimeout`.
- El aviso bajo el switch dice «cuando la batería llega al 20 %», con el número de `LidAwakePolicy.minimumBatteryPercent`. Antes decía «por debajo del 20 %», pero el corte es al 20 % o menos.
- Al abrir la app y al encender el modo se borran las marcas `lid-awake-<pid>` de procesos que ya no existen, como la que deja un cierre forzado.

Comprobado:

- `swift test --disable-sandbox`: 98 pruebas, 0 fallos. `bash scripts/test-portable.sh`: 198 pruebas, 5840 aserciones, 0 fallos. Dos pruebas nuevas cubren el texto del plazo y la lectura del PID en el nombre de la marca (rechaza nombres vacíos, signos, letras, cifras no ASCII, desbordes y PID 0 y 1).
- `bash scripts/build-app.sh` generó la 0.8.3 (build 13) con firma verificada, instalada en `/Applications`.
- En la app instalada: al abrirla borró la marca de un PID inexistente y conservó la de Finder (proceso vivo del usuario), la de `powerd` (proceso de root) y un archivo `lid-awake-abc`. El aviso bajo el switch se leyó por accesibilidad con el texto nuevo.
- No se vio en la app el mensaje del plazo, porque exige esperar 2 minutos con el diálogo de contraseña abierto; lo cubre la prueba automática.

## Funciones nuevas de 0.8.3 (build 12)

Verificado el 6 de diciembre de 2026 sin tocar pantallas reales:

- `swift test --disable-sandbox`: todas las pruebas pasan. `bash scripts/test-portable.sh`: 195 pruebas, 5811 aserciones, 0 fallos.
- Controlador con pantallas simuladas: desconexión y reconexión de un monitor externo con la integrada presente; rechazo si falta su identidad, si la otra pantalla no está activa o si es una pantalla de relleno; marca versión 2 y lectura intacta de la versión 1; «olvidar» sólo para marcas de monitor externo y sin escribir en pantallas.
- Guardián: el cuarto argumento `external` selecciona un monitor externo; cualquier otro valor sale con error antes de tocar nada.
- Estado de la app: una sola pantalla desconectada a la vez; al cerrar la tapa simulada el monitor vuelve en la siguiente comprobación; tres desconexiones seguidas no cuentan como ciclos de cable; el encendido con teclado/ratón sólo actúa con la opción activa, tras una pausa y fuera de la cuenta atrás.
- Tapa cerrada: reglas de corte por batería y temperatura, lectura de `SleepDisabled` y construcción de la orden con privilegios, que rechaza rutas con caracteres peligrosos. El AppleScript se compiló con `osacompile` sin ejecutarlo.
- `bash scripts/build-app.sh` generó `dist/ScreensControl.app` 0.8.3 (build 12) con firma verificada; `--diagnose` informó `readOnly: true` y `builtInDisconnect: true`.
- El panel en pestañas y la ventana principal se revisaron con capturas en modo demostración.

**Prueba física de la desconexión del monitor externo (6 de diciembre de 2026): fallida.** Con la 0.8.3 instalada, el usuario desconectó el Samsung LC34G55T. El monitor se apagó y no volvió a dar imagen con el atajo, ni al quitar y poner el cable, ni al apagarlo y encenderlo con su botón. Volvió al desenchufar su fuente de alimentación. Después, macOS mostraba las dos pantallas en línea, sin marca de desconexión ni guardián. No hay registro que distinga si macOS reactivó la salida y el monitor no despertó, o si la salida siguió desactivada. La función queda desactivada en la app (`allowExternalDisconnect` es `false`; una prueba lo comprueba) y, con ella, el atajo ⌃⌥⌘E y el encendido con teclado o ratón.

**Prueba física del modo de tapa cerrada (7 de diciembre de 2026): superada con el build 12.** MacBook Pro M2 Pro (Mac14,10), macOS 27.2.1, con cargador, batería al 60 % y sin monitor externo. Con la 0.8.3 (build 12) instalada, el usuario escribió su contraseña en el diálogo de macOS. Un registro anotó cada 2 segundos el estado de la tapa (`AppleClamshellState`), `SleepDisabled`, el proceso con privilegios y la marca; un hueco de más de 6 segundos habría indicado reposo.

- Encender: `SleepDisabled` pasó a 1 entre 8 y 30 segundos después de pulsar el switch, según lo que tardó la contraseña. El switch quedó encendido sólo después de esa confirmación.
- Tapa cerrada 11 segundos y después 2 minutos y 11 segundos: 63 anotaciones con la tapa cerrada, ningún hueco de más de 3 segundos y ningún reposo en `pmset -g log`. Como control, el 6 de diciembre, con el modo apagado, `pmset -g log` registró `Clamshell Sleep` al cerrar la tapa.
- Apagar el switch: `SleepDisabled` volvió a 0 en unos 2 segundos; el proceso con privilegios terminó y la marca se borró.
- Salir de la app con el modo encendido: `SleepDisabled` volvió a 0 un segundo después de cerrarse la app.
- Cierre forzado de la app (`kill -9`) con el modo encendido: el proceso con privilegios lo notó y `SleepDisabled` volvió a 0 en 2 segundos. Quedó el archivo de marca vacío `lid-awake-<pid>`; es inofensivo. Desde el build 13 la app lo borra al abrirse.
- Contraseña escrita después del plazo de 2 minutos: la app ya había cancelado el intento y borrado la marca, así que el proceso con privilegios devolvió el reposo normal enseguida y el modo nunca quedó encendido. El mensaje que mostraba la app, «macOS no confirmó el cambio; se ha cancelado.», no explicaba que el plazo había terminado; el build 13 lo cambia.

**Pendiente en hardware real:** los cortes por batería (20 % o menos) y por temperatura grave, que sólo cubren las pruebas automáticas; y el aviso de reposo pendiente (`SleepDisabled` en 1 sin proceso de esta sesión), que necesitaría matar el proceso con privilegios como administrador.

## Retirada del último monitor externo en 0.8.2 (build 11)

En la prueba física de la **0.8.1** en un MacBook Pro M2 Pro con macOS 27.2.1, el usuario desconectó la integrada, pulsó **Conservar** y retiró el cable del monitor. La integrada siguió desconectada y el Mac quedó sin imagen. Un observador de sólo lectura registró la notificación de cambio de pantallas y las siguientes salidas en línea.

| Momento | ID | Resolución | Fabricante |
| --- | --- | --- | --- |
| Antes de retirar el cable | 3 | 3440 × 1440 | 19501 |
| Primera retirada | 7 | 1920 × 1080 | 1970170734 (`unkn`) |
| Cable reconectado | 3 | 3440 × 1440 | 19501 |
| Segunda retirada | 8 | 1920 × 1080 | 1970170734 (`unkn`) |

macOS presentó el ID 7 como una pantalla activa y no integrada. La 0.8.1 lo contó como monitor externo y omitió la reconexión. La **0.8.2** clasifica como relleno sólo una pantalla no integrada con fabricante `0x756E6B6E` (`unkn`). La resolución, el tamaño físico, el modelo y la serie quedan fuera del criterio, de modo que un monitor con otro fabricante sigue contando aunque informe datos incompletos. Con la marca de desconexión presente, la app comprueba los externos al cambiar las pantallas, al despertar y cada dos segundos. Si sólo queda relleno, solicita reconectar la integrada.

El 6 de diciembre de 2026 pasaron **172 pruebas con cero fallos** en XCTest y en el ejecutor portable (5605 aserciones). Se conservaron los 161 casos anteriores. Con backend simulado, el paso del monitor 3 al relleno 7 tras **Conservar** produjo una única petición de habilitar el ID guardado de la integrada y se borró la marca. También se verificaron el despertar, la permanencia del monitor real, los dos ciclos completos y el veto de desconexión con sólo relleno. Sin notificación, el reloj simulado detectó la retirada en la siguiente comprobación de dos segundos.

La compilación generó `dist/ScreensControl.app`, versión 0.8.2, build 11, con firma local verificada mediante `codesign --verify --deep --strict`. SwiftPM repitió los dos avisos ya registrados sobre `--build-system native`. El diagnóstico del bundle informó `readOnly: true`, `builtInDisconnect: true` y enumeración de CoreGraphics 0 con una lista vacía en esta sesión. Los campos por pantalla y la exclusión del relleno del sondeo de capacidades se verificaron con datos simulados.

**Prueba física de 0.8.2 (6 de diciembre de 2026).** En el MacBook Pro M2 Pro con macOS 27.2.1 y el monitor externo de 3440 × 1440, el usuario desconectó la integrada con ⌃⌥⌘D, pulsó **Conservar** y retiró el cable. Un observador de sólo lectura registró la pantalla de relleno (1920 × 1080, fabricante `unkn`) y, unos 0,8 segundos después, la integrada en línea como única pantalla; la marca de desconexión quedó borrada y el guardián detenido. Al volver a enchufar el monitor quedaron las dos pantallas en línea y la integrada siguió conectada. Con la 0.8.1, la misma secuencia dejó la integrada desconectada mientras no hubo cable. Quedan pendientes el despertar del reposo sin monitor externo, la comprobación periódica sin notificación de macOS (sólo verificada con pruebas simuladas) y **Sin perfil** en el hardware real.

## Aviso de la cuenta atrás en 0.8.1 (build 10)

En la prueba física de **0.8.0**, el usuario confirmó que al desconectar la integrada con ⌃⌥⌘D y los controles cerrados comenzaba el plazo de 15 segundos, pero no aparecía ningún aviso. Los botones estaban dentro de los controles rápidos y la ventana grande. Sin **Conservar** a la vista, la integrada se reconectaba al vencer el plazo.

El 6 de diciembre de 2026 pasaron **145 pruebas con cero fallos** en XCTest y en el ejecutor portable (5381 aserciones). A las 135 anteriores se añadieron siete casos de selección de pantalla, posición y texto, y tres del `DisplayStore` en demo. Con un reloj simulado se comprobó que la acción del atajo (`toggleBuiltInDisconnect()`) inicia el plazo en 15 s, que **Conservar** mantiene la integrada desconectada incluso después del plazo original y que tanto **Reconectar ahora** como el vencimiento recuperan la integrada y retiran la petición de aviso. Estas pruebas usan pantallas simuladas y se ejecutaron sin abrir la interfaz de la app.

La compilación de depuración terminó sin avisos. `bash scripts/build-app.sh` generó `dist/ScreensControl.app` con versión 0.8.1 y build 10. Se verificó la firma local. SwiftPM repitió los dos avisos de obsolescencia del motor de compilación del script ya registrados en 0.8.0.

En 0.8.1, la cuenta atrás tiene un panel flotante propio. Queda pendiente la comprobación física de su apariencia y posición en el externo tras retirar la integrada, de su recolocación al cambiar la disposición de pantallas y de que el foco permanezca en la aplicación en uso, también a pantalla completa. En esa sesión se podrán comprobar el anuncio de accesibilidad, ambos botones y la reconexión por vencimiento.

## Sin perfil en 0.8.1 (build 10)

En 0.8.0, después de aplicar Día, Noche o Lectura, faltaba una forma de recuperar los ajustes anteriores. En 0.8.1, **Sin perfil** devuelve a la pantalla seleccionada el brillo, la temperatura, el balance RGB y la atenuación que tenía antes del primer perfil, incluso después de pasar de Día a Noche.

Pasaron **161 pruebas con cero fallos** tanto en XCTest como en el ejecutor portable, que contó **5477 aserciones**. Los ocho casos de `PresetSelectionTests` y los ocho de `PresetSelectionStoreTests` comprobaron la recuperación por pantalla y que un cambio manual de brillo o color descarta la selección y conserva los valores ajustados. Restaurar una pantalla limpia su selección y la recuperación de emergencia limpia todas. Con los controles bloqueados por una restauración, o con la pantalla suspendida o desconectada, se rechazaron tanto la aplicación como la retirada del perfil. En una comprobación adicional en demo, la ruta de salida limpió las selecciones de ambas pantallas.

Con la sincronización activa en demo, aplicar y quitar un perfil en la integrada conservó el brillo y el perfil del externo. Para evitar que una lectura atrasada propague el cambio a los externos, `pollSync` espera a que terminen las escrituras de brillo e ignora las muestras anteriores a la última escritura. Queda pendiente probar **Sin perfil** en el hardware real desde los controles rápidos y la ventana principal, y comprobar la sincronización de brillo entre la integrada y el externo con un perfil aplicado.

## Desconexión de la integrada en 0.8.0

El 5 de diciembre de 2026 se probó el cambio de conexión con dobles de hardware, procesos de prueba y archivos temporales. El controlador exige una integrada identificada por UUID, un externo activo que pueda seguir mostrando el escritorio, la confirmación de arranque del guardián y una marca privada duradera antes de solicitar la desconexión. Si una vuelta por ajuste oscuro está pendiente, primero intenta recuperar una imagen visible.

- **Política y plazo.** Se probaron los vetos por destino, visibilidad, reposo, recuperación y cierre, la pérdida del último externo y los despertares con y sin externo. Con reloj inyectado se verificaron la reconexión al llegar a 15 segundos, la confirmación a tiempo y la vigencia de esa confirmación hasta cerrar la app.
- **Controlador y almacenamiento.** El backend simulado recibió las órdenes de deshabilitar y habilitar con el ID recordado aunque la integrada hubiera salido del inventario. Se probaron errores en ambas direcciones, reintentos, IDs reasignados y notificaciones tardías. La marca admite 64 bytes, comprueba versión, ID y UUID, y se crea con permisos 0600. Las pruebas rechazan corrupción, exceso de tamaño, enlaces y permisos abiertos e incluyen la lectura de un diario de color V1.
- **Caída de la app.** El cierre del pipe de un padre simulado provocó una llamada de reconexión. La orden de parada limpia terminó sin esa llamada. Se comprobaron el rechazo de argumentos inválidos, la negativa a desconectar si el hijo no confirma su arranque y el envío de la orden limpia a un hijo de prueba.
- **Integración en demostración.** Un ejecutable temporal ejercitó el mismo `DisplayStore` con el backend demo y dobles de energía, capa negra, teclado y trazas. Pasaron 19 comprobaciones que incluyeron conservar la fila de la integrada, bloquear ajustes, pausar la sincronización, confirmar el plazo y recuperar por topología, despertar, emergencia y salida. La comprobación se hizo sin presentar las ventanas de la app.

### Resultados del 5 de diciembre

- `swift build` de depuración completado sin errores ni avisos, con las cachés y la configuración de SwiftPM dentro de `.build`. XCTest aprobó **135 pruebas** (69 de ScreenCore y 66 de ScreenHardware). El ejecutor portable aprobó los mismos **135 casos, con 5342 aserciones y cero fallos**.
- `bash scripts/build-app.sh` generó `dist/ScreensControl.app` **0.8.0, build 9**. Se verificó la firma ad hoc con Hardened Runtime. SwiftPM emitió dos avisos de obsolescencia del motor de construcción nativo que usa el script.
- El ejecutable empaquetado, invocado con `--diagnose`, informó `builtInDisconnect: true` y `readOnly: true` en macOS 27.2.1 (26B131). CoreGraphics devolvió el código 0 con una lista de pantallas vacía desde esta sesión de terminal. El diagnóstico sólo resolvió el símbolo. La tabla de símbolos importados del binario contiene las funciones públicas de la transacción y ninguna referencia estática a las dos variantes privadas.
- El SDK local declara que la referencia deja de ser válida cuando retorna `CGCompleteDisplayConfiguration`. Los errores anteriores a esa llamada cancelan la transacción abierta. Un error de finalización se propaga al controlador para conservar la vía de recuperación correspondiente.

### Pendiente de comprobación física

Con el MacBook Pro M2 Pro y su monitor externo queda por confirmar que macOS acepte las dos transacciones privadas con `.forSession`, retire realmente el panel del escritorio, traslade las ventanas, restrinja el puntero al externo y apague la retroiluminación. También quedan pendientes el regreso de la imagen y los controles en los dos paneles, los gestos de emergencia, la caída real con el guardián, el reposo y la pérdida del cable o dock, así como el restablecimiento al cerrar sesión o reiniciar. La ausencia del símbolo, una denegación de macOS o una incompatibilidad del monitor siguen siendo resultados posibles en otro equipo.

## Comprobaciones históricas

Las comprobaciones siguientes se realizaron el 21 de octubre de 2026 y distinguen la versión correspondiente a cada prueba. Las pruebas físicas históricas se realizaron en la pantalla Retina integrada, con el proveedor de brillo nativo Apple. No había monitores externos accesibles desde la app durante esas pruebas. En 0.6 se comprobó el registro de inicio de sesión; no se repitieron las pruebas físicas ni se reinició el Mac.

La actualización 0.4.1 muestra los nombres de pantalla proporcionados por macOS y aclara la recuperación por cambios de monitores externos. Si macOS no informa un modelo específico, puede aparecer un nombre genérico. La recuperación observa la desaparición y reaparición de monitores; no determina si el cable es HDMI, USB-C a DisplayPort u otro. Las comprobaciones reales descritas abajo corresponden a las versiones indicadas; la recuperación mediante reconexión física y los controles de monitores externos siguen pendientes de validación.

En 0.4.1 se comprobaron la ventana y el panel superior: las instrucciones usan «monitor externo» y la sección de nombres muestra «Ningún monitor externo conectado» en este equipo. El inventario de recuperación utiliza pantallas online de CoreGraphics para incluir también salidas duplicadas y en reposo; los nombres proceden de macOS o de un nombre ya conocido de la misma pantalla, con «Monitor externo» como alternativa. No había hardware externo para comprobar esos modos físicamente.

Durante la actualización a 0.4.1, sustituir la compilación con firma local hizo que la nueva instancia volviera a requerir Monitorización de entrada aunque Ajustes del Sistema mantenía su switch activado. Con autorización expresa del usuario y autenticación local de macOS, se retiró el registro anterior y se añadió la copia de esa versión de `dist/ScreensControl.app`. La comprobación en ese momento confirmó «Recuperación con tecla de brillo activa», color neutral de 6500 K, imagen visible y modo global apagado desactivado. La prueba física de tres pulsaciones descrita abajo corresponde a 0.4; no se repitió el apagado físico en aquella actualización de textos e inventario.

## Protecciones de 0.7 y alcance de su validación

La versión 0.7 añade vuelta de ajustes muy oscuros, recuperación persistente explícita, proceso DDC con plazo y Hardened Runtime. La comprobación de seguridad se realiza con políticas puras, archivos temporales y procesos simulados: no se cambian brillo, gamma, alimentación, entradas ni conexiones de pantallas para probar mientras el usuario está ocupado.

- La estimación de visibilidad combina brillo, atenuación, temperatura y RGB. Al entrar en una zona muy oscura se fija una fecha de recuperación a 15 s que los movimientos posteriores no alargan. La protección sólo se retira tras confirmar una recuperación; se reintenta si falla. El momento de aplicación física depende de la cola y del monitor.
- La recuperación de sesiones guarda sólo originales de brillo/VCP permitidos y una marca de gamma por UUID. El archivo tiene límite de 64 KiB y 64 pantallas, versión estricta, permisos 0600, directorio 0700, reemplazo atómico y bloqueo entre procesos. Se rechazan rutas remotas, formatos extraños, enlaces, permisos abiertos y valores fuera de rango.
- Cargar el registro no modifica pantallas. Recuperar una sesión anterior requiere una acción explícita. Se restablece color del sistema y se aseguran niveles visibles; no se reproducen entradas ni apagados anteriores desde el panel. El descarte exige confirmar y conserva una copia privada acotada.
- DDC usa el mismo ejecutable en modo hijo sin interfaz, con mensajes limitados a 2 KiB, identidad esperada, lista de VCP permitidos y un plazo de 1,5 s. Tras fallo de proceso se aplica una pausa de 5 s; un hijo retenido por el kernel no permite acumular sustitutos. Las pruebas de plazo usan hijos dummy, sin monitores.
- La salida restaura de forma asíncrona y bloquea nuevas modificaciones hasta terminar. La compilación personal activa Hardened Runtime sin excepciones. La firma Developer ID y la notarización real quedan pendientes: no hay certificado de firma válido disponible y no se ha enviado la app a Apple.

### Resultado de la comprobación de 0.7.0

- Compilación de producción 0.7.0, build 8, completada sin errores. Verificación estricta de firma aprobada; flags `0x10002(adhoc,runtime)`, sin Developer ID ni Team ID.
- Suite portable final: **104 pruebas, 5132 aserciones, cero fallos**. Incluye umbrales/plazo de ajustes oscuros, protocolo DDC y procesos dummy, versión/corrupción/rangos del registro, permisos, enlaces, concurrencia, fallos parciales y eliminación de originales oscuros tras rescate incluso con fallo de disco.
- El worker de la app firmada rechazó una solicitud inválida con salida 64, sin abrir interfaz ni consultar pantallas.
- La copia de Aplicaciones se actualizó a 0.7.0 conservando una copia local de la anterior. Su ejecutable coincide byte a byte con el bundle compilado; SHA256 `457439b19a673be14542832eddbed19ef677c779ef23d9de171d004925ad9753`.
- La interfaz de la copia instalada mostró v0.7 y confirmó **Abrir al iniciar sesión** en ON después de registrarlo desde Aplicaciones. Se cerró normalmente y se volvió a arrancar en frío; permaneció el proceso de Aplicaciones sin solicitar una ventana. No se cerró la sesión ni se reinició el Mac, por lo que el próximo inicio de sesión real sigue pendiente.
- No se arrastraron controles ni se solicitaron permisos de teclado. Tras ese arranque no existía `recovery-v1.json` en Application Support, coherente con una sesión sin mutaciones de pantallas.
- Los escenarios de empaquetado de firma/notarización se verificaron con herramientas simuladas. La distribución actual conserva firma local reforzada; no se hicieron envíos reales a Apple.

## Pruebas pendientes para retomar

**Estado: aplazadas por petición del usuario el 21 de octubre de 2026.** Está ocupado con otro trabajo. Retomar las pruebas físicas cuando indique que está disponible; no cambiar brillo, color, energía o conexiones para probar mientras tanto.

Al aplazar las pruebas se tenía ScreensControl 0.4.1 compilada y abierta, 56 pruebas automatizadas aprobadas y el permiso de recuperación con tecla activo. La recuperación física con tres pulsaciones se confirmó en la integrada con 0.4; los monitores externos aún no se han validado. Posteriormente se actualizó la interfaz a 0.5, en modo de barra de menú, y a 0.6 con inicio de sesión nativo. El permiso de teclado de la copia actual permanece pendiente tras cambiar la firma local.

Registrar al retomar el modelo del monitor, tipo de conexión, adaptador/dock si existe, versión de la app y resultado de cada prueba. Probar primero la conexión que utilice el usuario, incluyendo USB-C a DisplayPort; repetir con otros cables sólo si están disponibles.

- [ ] **Próximo inicio de sesión sin ventana ni Dock.** Cuando el usuario esté disponible, cerrar e iniciar sesión o reiniciar por su decisión y comprobar que ScreensControl aparece sólo en la barra superior, sin abrir la ventana principal ni mostrar icono en el Dock. Abrir los controles y confirmar que «Abrir al iniciar sesión» sigue activado según el estado del sistema. El registro está activado, pero este arranque real todavía no se ha probado.
- [ ] **Revalidar el permiso de teclado de la compilación actual.** Tras las firmas locales de 0.5, 0.6 y 0.7, la app vuelve a requerir la activación de la tecla de recuperación. Reactivar Monitorización de entrada cuando el usuario esté disponible y confirmar «Recuperación con tecla de brillo activa» antes de las pruebas de apagado. No se ha solicitado autenticación ni modificado este permiso durante la implementación del inicio automático de 0.6.
- [ ] **Vuelta de ajustes muy oscuros en 0.7.** En una sesión preparada, comprobar el aviso, la solicitud de vuelta tras 15 s, Revertir ahora y la recuperación real; verificar que el apagado intencional mantiene su funcionamiento independiente.
- [ ] **Recuperación física tras un cierre inesperado en 0.7.** Con cambios moderados y un método alternativo de recuperación disponible, comprobar el aviso del registro pendiente, la acción Recuperar imagen, los monitores desconectados y la conservación de fallos parciales. No forzar cierres durante el trabajo actual del usuario.
- [ ] **Detección y nombre del monitor externo.** Conectarlo y comprobar que la ventana y el panel superior muestran el nombre comunicado por macOS. Verificar que la lista cambia al desconectarlo y reconectarlo; un nombre genérico debe registrarse como tal.
- [ ] **Brillo físico externo y arrastre continuo.** Comprobar si aparece el proveedor DDC, mover la barra lentamente durante varios segundos y verificar cambios durante el movimiento y el valor final. Si no está disponible, registrar monitor y conexión sin dar por aprobado el control físico.
- [ ] **Color, RGB y atenuación externos.** Probar cambios moderados, perfiles y restauración; comprobar que se aplican a la pantalla seleccionada. Confirmar también que los cambios desde el panel superior se reflejan en la ventana principal.
- [ ] **Ambas pantallas apagadas con la tapa abierta.** Activar «Pantallas apagadas · Mac activo», esperar los dos segundos y verificar que la integrada y la externa dejan de iluminar y que una tarea de fondo continúa. Al despertar, comprobar que el modo se desactiva y se libera la aserción de energía de ScreensControl.
- [ ] **Tres pulsaciones físicas en la versión actual con monitor externo.** Confirmar primero «Recuperación con tecla de brillo activa». Partir de un tono cálido moderado y, después del apagado, pulsar subir brillo tres veces en menos de dos segundos, soltando entre pulsaciones. Completar las tres aunque la primera despierte macOS. Comprobar imagen visible, color neutro y brillo visible; registrar lo observado en cada pantalla. Verificar también el gesto con otra app en primer plano.
- [ ] **Dos ciclos de desconexión y reconexión del monitor externo.** Esperar a que macOS detecte cada cambio. El primer ciclo puede despertar las pantallas; el segundo debe completar la recuperación de emergencia. Probar USB-C a DisplayPort y, si está disponible, HDMI. Tener acceso al botón físico del monitor para recuperar si su firmware deja de responder.
- [ ] **Modo espejo e inventario de pantallas.** Comprobar que un monitor duplicado sigue apareciendo en el bloque de monitores externos y que se observan sus desconexiones. Registrar si macOS facilita su nombre específico o sólo uno genérico.
- [ ] **Controles DDC opcionales.** Confirmar que el nuevo proceso DDC de 0.7 conserva lectura, respuesta y control en cada monitor/cable/dock. Probar contraste y volumen sólo si aparecen habilitados. Dejar para el final cambio de entrada y suspensión individual, con acceso al menú y al botón físico del monitor; comprobar la restauración y registrar las funciones que no responden.

Al terminar cada sesión, anotar qué se aprobó, qué falló y qué sigue pendiente; dejar las pantallas visibles, con los ajustes acordados con el usuario. Esta lista no constituye una prueba física aprobada.

## Modo de barra de menú en 0.5

- Compilación de producción y firma local verificadas; el bundle declara `LSUIElement = true` y el delegate utiliza la política de activación `accessory`.
- El estado de pantallas, los atajos y el observador de recuperación arrancan desde el delegate, sin depender de abrir una ventana. La ventana principal se crea al solicitarla y cerrar la última ventana no termina el proceso.
- En la app abierta se comprobó la versión 0.5, el panel de controles rápidos y el botón «Abrir app», que muestra los controles completos. La herramienta no pudo leer el Dock; no se registra una inspección visual del Dock como aprobada.
- En la actualización a 0.5 no se ejecutaron pruebas físicas de brillo, color o apagado, ni se instaló inicio automático o un servicio privilegiado. El permiso de teclado quedó pendiente en la lista anterior. El registro de inicio de sesión añadido después en 0.6 se detalla a continuación.

## Inicio de sesión nativo en 0.6

- Compilación y firma local verificadas. Se conserva `LSUIElement = true`, la política `accessory`, el rechazo de creación automática de documentos sin título y la ventana principal creada sólo al solicitarla. El arranque del estado y del icono superior sigue siendo independiente de abrir esa ventana.
- «Abrir al iniciar sesión» utiliza `SMAppService.mainApp`. Inicializar su controlador sólo consulta el estado; no registra el inicio automático por sí mismo. El modo de demostración no modifica el registro.
- Mediante la interfaz de la app y la herramienta de control de interfaz (CUA), el switch pasó de **OFF a ON**. El estado activado se muestra únicamente cuando `SMAppService.mainApp.status` es `.enabled`; una solicitud pendiente de aprobación no se trata como activada.
- Antes del registro se había mostrado un error de servicio no encontrado (`.notFound`). Tras activar el registro, ese error desapareció y la app confirmó el switch activado según el estado del sistema.
- El registro quedó activado para el usuario actual de **esta Mac**. No es un ajuste de GitHub ni una configuración que se active al publicar o descargar el repositorio. No se instaló un helper ni un servicio privilegiado.
- No se cerró la sesión ni se reinició el Mac porque el usuario estaba ocupado. Se comprobó el registro actual, **no el lanzamiento real del próximo inicio de sesión**, la persistencia del switch después de reiniciar ni la ausencia visual de ventana y Dock en ese arranque. Esas comprobaciones quedan en la lista pendiente.
- Las pruebas físicas de brillo, color, apagado y conexiones continúan aplazadas. Monitorización de entrada sigue pendiente para la firma actual de 0.6; la evidencia física de recuperación con tres pulsaciones de 0.4 se conserva como histórica.

## Comprobado

- Reinicio normal de la app y carga de la versión 0.2.
- Arrastre de brillo: solicitud de 54,66 % a 64,82 %, aceptada y verificada mediante lectura posterior de brillo nativo.
- Arrastre de temperatura: 6500 K a 5900 K. La lectura de gamma confirmó canales finales rojo 1, verde aproximadamente 0,962 y azul aproximadamente 0,865.
- Cambio de brillo al 70 % desde el panel rápido y reflejo del mismo valor en la ventana principal: ambas vistas comparten el mismo estado y proveedor.
- Restauración a los valores de la sesión: brillo 54,66 %, temperatura neutral 6500 K, RGB y atenuación al 100 %.
- Apertura del panel de 380 × 640 anclado al icono superior, con selector de pantalla, brillo, temperatura, atenuación, RGB, perfiles, sincronización, recuperación y salida. Los controles DDC de energía que dejarían la única pantalla inaccesible están deshabilitados; el modo global de reposo y el modo negro tienen su propia recuperación.
- Compilación de producción, firma local y 56 pruebas aprobadas (4872 aserciones, cero fallos) con el ejecutor portable, que usa los mismos casos de prueba XCTest.

## Recuperación con tres pulsaciones de subir brillo

La versión 0.4 observa pasivamente el evento multimedia de subir brillo. Tres pulsaciones distintas dentro de dos segundos ejecutan la recuperación de emergencia: solicitar despertar las pantallas, retirar capas negras, restaurar el color del sistema y llevar el brillo físico al menos al 50 % cuando el proveedor lo permite. Mantener la tecla presionada no cuenta como varias pulsaciones.

- Las pruebas de la secuencia cubren pulsaciones distintas, repetición por mantener la tecla, duplicados, vencimiento del intervalo, tiempo inválido y rearme. Las pruebas del parser cubren el subtipo multimedia, subir brillo, liberación de la tecla, repetición y rechazo de otros eventos.
- Se reinició la app 0.4 y se comprobó que tanto la ventana como el panel superior muestran la secuencia y el control de activación. No se solicitaron ni concedieron permisos automáticamente.
- En una comprobación anterior se verificó la ruta compartida de emergencia mediante Control + Opción + Comando + R: la atenuación volvió del 80 % al 100 % y el estado quedó con color neutral de 6500 K.
- En la prueba manual del 21 de octubre de 2026 se partió de una temperatura de 4500 K. Tras pulsar subir brillo tres veces, el usuario confirmó: «Se encendieron y volvió el color neutro».
- La comprobación posterior mediante accesibilidad (AX) mostró el permiso de recuperación activo, temperatura de 6500 K, canales RGB en 1, atenuación en 1, «Mostrar imagen» activado y el modo global de pantallas apagadas desactivado. El brillo leído fue 0,68749994, aproximadamente el 68,75 %.
- El registro de energía de macOS (`pmset`) mostró la pantalla apagada a las 14:07:36 y encendida a las 14:07:37, hora de America/Guayaquil. Sólo la pantalla Retina integrada estaba accesible desde la app; esta prueba no verifica monitores externos.
- Después de recuperar, `pmset -g assertions` confirmó que la aserción de energía de ScreensControl ya no estaba activa.

La confirmación del usuario y el estado posterior verifican la recuperación manual y el retorno al color neutro. No se dispone de una traza independiente de cada pulsación física ni de su separación temporal; no se afirma haber medido el intervalo de dos segundos en esta prueba.

La observación puede no recibir eventos en la pantalla bloqueada, durante Secure Input, en otra sesión de usuario o si el teclado envía F2 normal en lugar de subir brillo. Un monitor externo que corta DDC al apagarse puede requerir su botón físico. Se conservan las otras vías de recuperación.

## Modo de pantallas apagadas con el Mac activo

La versión 0.3 añade el switch global que solicita reposo de todas las pantallas y conserva una aserción contra el reposo automático del sistema. Se comprobó en la pantalla Retina integrada:

- Cancelar el switch durante los dos segundos iniciales evita el comando de reposo.
- macOS emitió `screensDidSleep`; no se infirió el apagado sólo del resultado de `pmset`.
- En ese momento se consultaron las aserciones del PID de ScreensControl y se verificó `PreventUserIdleSystemSleep` activa (`idleSleepAssertionVerified = 1`). Una consulta independiente con `pmset -g assertions` confirmó la misma aserción mientras las pantallas seguían dormidas.
- Escape despertó la pantalla, macOS emitió `screensDidWake`, el switch volvió a apagado y se liberó la aserción propia. La pantalla y la app siguieron respondiendo.

Las pruebas puras de la secuencia de conexión de monitores externos verifican dos ciclos completos, duplicados, desconexión parcial, cambio de IDs y rearme. No había un monitor externo conectado para realizar los dos ciclos físicos; ese caso y el comportamiento de cada dock permanecen pendientes. Se observa la topología de monitores externos, sin identificar el tipo de cable.

El modo individual «Mostrar imagen» permanece separado: es una capa negra y no ahorra retroiluminación. Si oculta la última pantalla vuelve en 60 segundos; con otra visible puede persistir. El switch global sí utiliza el reposo de pantallas de macOS.

Fuentes de las APIs de energía: [tipos de aserción de IOKit](https://developer.apple.com/documentation/iokit/iopmlib_h/iopmassertiontypes) y [reactivación mediante actividad de usuario](https://developer.apple.com/br/documentation/iokit/1557127-iopmassertiondeclareuseractivity). La definición de `displaysleepnow` también se verificó en el manual de `pmset` instalado en macOS.

## Alcance de la prueba temporal

Se registraron los instantes de inicio/fin de arrastre y de finalización de operaciones de hardware, además de muestras de las tablas gamma. Cinco operaciones registradas finalizaron correctamente y no hubo fallos. El registro es local, opcional y se desactiva retirando su marcador y reiniciando la app.

La herramienta de arrastre automatizado generó gestos de sólo 35–48 ms, con el punto inicial y el final. Hubo una operación completada antes de soltar en cada arrastre y la posición final también se aplicó. Esto confirma la ruta de aplicación y el envío final; **no mide 30 Hz ni demuestra por sí solo la fluidez de un arrastre sostenido**. Esa comprobación requiere arrastrar manualmente durante más tiempo o una herramienta que genere eventos intermedios.

La planificación ejecuta el primer envío directamente y usa temporizadores y continuaciones en los modos comunes/de seguimiento del run loop, para poder seguir procesando durante el arrastre. Las pruebas del buffer comprueban que se conserva el último valor y no se acumulan operaciones por control.

Gamma leída confirma las tablas del sistema; no sustituye una medición del panel o una calibración de color. DDC externo, suspensión y cambios de entrada siguen pendientes de probar con un monitor conectado.
