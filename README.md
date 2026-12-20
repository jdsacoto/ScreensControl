# ScreensControl 0.8.3

App de barra de menú para macOS y uso personal, inspirada en las funciones de control de pantallas de Lunar. Implementación propia en SwiftUI/AppKit; el transporte DDC adapta código MIT de m1ddc con su atribución incluida. No utiliza código ni identidad visual de Lunar.

## Primera versión

- Inicio sin ventana ni icono en el Dock; acceso desde el icono de la barra superior.
- Inicio de sesión opcional mediante **Abrir al iniciar sesión**, con registro nativo de macOS y apertura silenciosa en la barra superior.
- Pantallas individuales: detección con los nombres proporcionados por macOS, brillo nativo Apple y brillo externo DDC/CI en Apple Silicon compatible.
- Temperatura aproximada 2500–10000 K, canales RGB y atenuación adicional por gamma.
- Contraste, volumen y entrada de vídeo cuando el monitor responde al código DDC correspondiente.
- Ambos paneles marcan el perfil activo de cada pantalla, ya sea Día, Noche, Lectura o uno personalizado. Elige **Sin perfil** para recuperar el brillo, la temperatura, el balance RGB y la atenuación que tenía esa pantalla antes del primer perfil. Si ajustas uno de esos controles a mano, la selección vuelve a **Sin perfil** y se conservan tus valores.
- Sincronización voluntaria del porcentaje de brillo de la integrada con los externos.
- Switch global **Pantallas apagadas · Mac activo**: reposo real de todas las pantallas mediante macOS, mientras una aserción de energía permite que continúe el trabajo con la tapa abierta.
- Recuperación de emergencia tras dos ciclos completos de desconectar y reconectar un monitor externo. Restaura las pantallas y los ajustes de la app; no reinicia el Mac.
- Recuperación opcional con **tres pulsaciones de subir brillo en dos segundos** mientras todas las pantallas están apagadas, incluso desde otra app, con el permiso de Monitorización de entrada.
- Switch individual **Mostrar imagen**: negro reversible, sin apagar la retroiluminación. Si es la última pantalla visible vuelve automáticamente a los 60 segundos; si queda otra visible se mantiene hasta reactivarla. Clic, Escape o el atajo global permiten recuperar.
- Switch **Desconectar pantalla** para trabajar sólo en el externo con la tapa abierta. Solicita a macOS retirar la integrada del escritorio y permite reconectarla desde cualquiera de los dos paneles.
- Suspensión explícita por DDC de un monitor externo. Puede requerir su botón físico para encenderlo de nuevo.
- Panel de controles rápidos al pulsar el icono de la barra de menú: selector de pantalla, brillo, temperatura, RGB, atenuación, perfiles, sincronización, energía y controles DDC disponibles.
- Atajos propios y restauración de los valores previos al salir normalmente.

El [inventario completo y las siguientes fases](docs/FUNCIONES.md) incluye sensores, horarios, Auto BlackOut, XDR, Atajos y otras funciones pendientes. Esta entrega no tiene paridad completa con Lunar.

## Protecciones de la sesión

- Brillo, RGB y atenuación muy oscuros activan una vuelta automática: a los 15 segundos se solicita recuperar un ajuste visible. Mover más veces las barras no alarga ese plazo. El aviso y **Revertir ahora** aparecen en ambos paneles; una escritura fallida conserva la protección y se reintenta. Es una estimación conservadora, no una medida de nits. La latencia del monitor puede retrasar la aplicación física.
- El apagado intencional y **Mostrar imagen** tienen sus controles propios. Si al arrancar queda una marca de integrada desconectada, la app intenta reconectarla automáticamente.
- Antes de modificar valores se guarda un registro local privado de los originales por UUID de pantalla. Tras un cierre inesperado se ofrece **Recuperar imagen**; no se aplica automáticamente al iniciar. La recuperación segura devuelve color al perfil del sistema, conserva visibilidad y omite entradas de vídeo y estados previos de apagado. Los valores no recuperados quedan pendientes hasta reintentarlos o descartarlos expresamente.
- El registro tiene formato y tamaño limitados, permisos privados, reemplazo atómico y rechazo de enlaces o archivos inseguros. No contiene texto tecleado, credenciales, nombres de monitor ni tablas gamma. Si no puede guardarse, se bloquean nuevos cambios; la recuperación de emergencia sigue disponible.
- La desconexión requiere una marca privada con el ID y el UUID de la integrada y un guardián listo. Este proceso hijo del mismo ejecutable vigila un canal con la app. Si la app cae, el guardián solicita reconectar la integrada. Tras la reconexión normal se retira la marca y se detiene el guardián. Un intento fallido de reconexión conserva la marca para reintentar.
- DDC se ejecuta en un hijo de la misma app, sin privilegios ni shell. Cada operación tiene un plazo de 1,5 segundos; tras un fallo del proceso se espera 5 segundos antes de reintentar. Se limitan el mensaje y los códigos VCP, y se valida la identidad del monitor. Un hijo atascado se corta y no se acumulan sustitutos mientras siga vivo.
- La restauración al salir es asíncrona y bloquea ajustes nuevos hasta terminar. La firma activa Hardened Runtime sin excepciones. Los scripts admiten opcionalmente un certificado Developer ID y notarización con un perfil del Llavero ya configurado; la compilación personal no afirma tenerlos.

Las pruebas de protocolo, persistencia y procesos simulados no sustituyen las pruebas físicas pendientes. Las APIs privadas y el firmware de cada monitor siguen condicionando la compatibilidad.

## Descargar e instalar

Descarga `ScreensControl-0.8.3-AppleSilicon.dmg` de la [release v0.8.3](https://github.com/jdsacoto/ScreensControl/releases/tag/v0.8.3) para instalar sin compilador ni herramientas de desarrollo. El instalador requiere un Mac con Apple Silicon (arm64). El ejecutable declara macOS 13.0 como mínimo. [Releases de ScreensControl](https://github.com/jdsacoto/ScreensControl/releases)

1. Si ya hay otra copia abierta, desactiva **Abrir al iniciar sesión** si está activo y elige **Salir y restaurar** antes de reemplazarla. Configura el inicio automático desde la copia que conservarás en Aplicaciones.
2. Descarga y abre el DMG; arrastra **ScreensControl.app** a **Aplicaciones**.
3. Expulsa el DMG y abre la copia de **Aplicaciones**. Activa de nuevo el inicio de sesión desde esa ubicación si lo deseas.

La descarga personal tiene firma ad hoc con Hardened Runtime; no está firmada con Developer ID ni notarizada por Apple. Si macOS bloquea la apertura y confías en el origen, puedes revisar **Ajustes del Sistema → Privacidad y seguridad → Abrir igualmente** para autorizar esa app cuando macOS ofrezca la opción. La firma local no garantiza que Gatekeeper permita abrirla automáticamente. Consulta la [guía de apertura de Apple](https://support.apple.com/es-es/102445).

El inicio de sesión, los permisos y los perfiles personales pertenecen a cada Mac. La [guía de instalación](docs/INSTALACION.md) explica la instalación, la apertura y la alternativa desde fuentes. Las pruebas físicas pendientes continúan aplazadas.

## Compilar desde fuentes

Las fuentes están en el [repositorio público jdsacoto/ScreensControl](https://github.com/jdsacoto/ScreensControl). Para compilarlas necesitas las Command Line Tools de Apple con Swift 5.9 o posterior (`xcode-select --install`). No tiene dependencias de código de red ni requiere cuenta de desarrollador para este uso local.

Para compilar la versión 0.8.3, ejecuta el siguiente comando desde la carpeta del proyecto.

```sh
bash scripts/build-app.sh
```

El repositorio contiene las fuentes, los scripts y las pruebas. Los binarios de `dist/` y los archivos de compilación no se guardan en Git; el DMG se distribuye como adjunto de una release. El script de empaquetado es `scripts/package-installer.sh`.

Se genera `dist/ScreensControl.app`, firmada de forma ad hoc para el Mac donde se compila. Puedes moverla a Aplicaciones desde Finder; elige su ubicación definitiva antes de activar el inicio de sesión. Al abrirla aparece únicamente su icono en la barra superior: inicia sin ventana y no aparece en el Dock.

Pulsa ese icono para abrir los controles rápidos. **Abrir app** abre la ventana grande con los controles completos. Cerrar esa ventana mantiene ScreensControl funcionando desde la barra; **Salir y restaurar** restaura los ajustes y termina el proceso.

Activa **Abrir al iniciar sesión** para registrar la app como ítem de inicio nativo de macOS. Al entrar en tu sesión aparecerá su icono superior, sin abrir la ventana. El mismo switch permite desactivarlo. Si aparece pendiente de autorización, revisa **Ajustes del Sistema → General → Ítems de inicio** y concede la autorización que pida macOS; el estado debe confirmarse como activo en la app.

El registro utiliza `SMAppService.mainApp`, sin instalar un LaunchAgent ni pedir privilegios de administrador. El arranque corresponde a tu sesión de usuario; la app no se ejecuta antes de iniciar sesión. Una vez activado, conserva el bundle de la app en su ubicación: antes de moverlo o borrarlo, desactiva el switch. Si lo mueves, abre la app desde la nueva ubicación y vuelve a configurar el inicio de sesión.

No solicita permisos de Accesibilidad ni de grabación de pantalla para estos controles. Una nueva compilación con firma ad hoc puede requerir revalidar el permiso de Monitorización de entrada en Ajustes del Sistema para la recuperación con tres pulsaciones de brillo.

Para explorar sin modificar las pantallas:

```sh
open -n dist/ScreensControl.app --args --demo
```

Para obtener un diagnóstico de sólo lectura:

```sh
dist/ScreensControl.app/Contents/MacOS/ScreensControl --diagnose
```

El campo `builtInDisconnect` indica si se encontró el símbolo privado. Por cada pantalla en línea, el diagnóstico incluye fabricante (`vendor`), modelo, número de serie, tamaño físico en milímetros y `placeholder`, que indica si se trata de una pantalla de relleno. Los perfiles guardados en demostración están separados de los reales. La app no aplica perfiles ni cambios de brillo automáticamente al iniciar.

## Uso y recuperación

Para trabajar sólo en el monitor externo, selecciona la integrada y activa **Desconectar pantalla**. Debe quedar al menos un externo conectado, activo y con imagen visible. El switch muestra el motivo cuando falta ese monitor, las pantallas están en reposo, quedan ajustes anteriores por recuperar o los controles están bloqueados. Antes de retirar la integrada, la app quita su capa negra y, si hay una vuelta de ajuste oscuro pendiente, recupera primero un ajuste visible.

En la primera desconexión aparece **Pantalla integrada desconectada** en un aviso flotante sobre el monitor externo, incluso si usas el atajo ⌃⌥⌘D con los controles cerrados. El aviso muestra cuántos de los **15 segundos** quedan. Pulsa **Conservar** para seguir trabajando sólo en el externo o **Reconectar ahora** para recuperar la integrada. El atajo ⌃⌥⌘D también la reconecta. Si dejas vencer el plazo, la app solicita la reconexión. Una vez confirmada la desconexión, puedes repetirla sin cuenta atrás hasta salir de la app.

El aviso deja el foco en la app que usas y se cierra al conservar la desconexión o cuando la integrada vuelve a conectarse. La misma cuenta atrás aparece en los controles rápidos y en la ventana grande. Puedes probarla con las pantallas simuladas de `--demo`.

La lista conserva **Pantalla integrada · desconectada**. Desactiva su switch para volver a usarla. Mientras tanto, los controles de brillo y color de la integrada quedan deshabilitados y la sincronización de brillo se pausa. La app también solicita reconectarla al perder el último externo, al despertar sin externo, al restaurar, en una recuperación de emergencia y al salir. Al iniciar sesión de nuevo o reiniciar, caduca la configuración solicitada con `.forSession`.

En la prueba física de la **0.8.1**, al retirar el cable del último monitor externo la integrada siguió desconectada. macOS notificó el cambio, pero dejó en línea una pantalla de relleno que la app contaba como monitor. La **0.8.2** excluye las pantallas no integradas con fabricante `0x756E6B6E` (`unkn`). Mientras queda la marca de desconexión, también comprueba cada dos segundos si sigue habiendo un externo real y solicita reconectar la integrada si desaparece. En la prueba física de la 0.8.2, al retirar el cable tras **Conservar**, la integrada volvió en menos de un segundo. Queda pendiente comprobar el despertar del reposo sin monitor externo.

**0.8.3 · Panel por pestañas y tapa cerrada.** El panel de la barra de menús se divide en tres pestañas: **Imagen** (brillo, color, perfiles y sincronización), **Apagar** (todas las formas de apagar) y **Más** (recuperación, inicio de sesión y atajos). En **Apagar**, todos los switches se leen igual: encendido significa pantalla apagada.

- **Mac activo con la tapa cerrada**: macOS sólo lo permite con `pmset disablesleep`, que exige un administrador. La contraseña se escribe en el diálogo de macOS; la app no la ve ni la guarda. Un proceso con privilegios vive mientras el modo está encendido y devuelve el reposo normal al apagar el switch, al salir o caerse la app, con la batería al 20 % o menos, o con el Mac caliente. No guardes el Mac en una funda con este modo encendido. Probado el 7 de diciembre de 2026: el Mac siguió despierto con la tapa cerrada más de 2 minutos y volvió al reposo normal al apagar el switch, al salir de la app y al forzar su cierre. Los cortes por batería y temperatura sólo están probados con pruebas automáticas.
- **Contraseña al despertar**: es un ajuste de seguridad de macOS. La app sólo abre Ajustes del Sistema → Pantalla de bloqueo; no lo cambia.
- **Desconectar un monitor externo: desactivado.** El código existe, pero la app no lo ofrece. En la prueba física del 6 de diciembre de 2026, el Samsung LC34G55T se quedó sin señal y no volvió a dar imagen con el atajo, ni al quitar y poner el cable, ni con su botón; sólo volvió al desenchufar su fuente de alimentación. Para apagar el monitor con el Mac trabajando se usa **Apagar pantallas · Mac activo**, que vuelve con teclado, trackpad o ratón.

Para trabajar con la laptop abierta y ambas pantallas sin iluminación, activa **Pantallas apagadas · Mac activo** en el panel superior o en la ventana principal. Espera dos segundos sin tocar teclado/ratón para que no despierten las pantallas inmediatamente. Se utiliza `pmset displaysleepnow`, sin cambiar ajustes permanentes de energía. Una aserción `PreventUserIdleSystemSleep` evita el reposo automático del sistema mientras las pantallas están dormidas. No impide el reposo manual, cerrar la tapa ni las protecciones de batería/temperatura de macOS.

Teclado o ratón recuperan las pantallas de la forma normal. Como salida adicional, desconecta y reconecta un monitor externo mediante su cable, espera a que macOS detecte cada cambio y repite el ciclo una segunda vez. Puede ser, por ejemplo, una conexión HDMI o USB-C a DisplayPort. La app solicita despertar, quita capas negras y restaura los valores de esta sesión. La recuperación detecta la desaparición y reaparición de monitores externos; no identifica el tipo de cable. Si el primer ciclo despierta macOS, el segundo sigue disponible durante dos minutos para completar la recuperación de emergencia. La reconexión física necesita verificarse con tu monitor/dock.

Para activar la recuperación con el teclado, pulsa **Activar tecla de recuperación** y permite ScreensControl en **Ajustes del Sistema → Privacidad y seguridad → Monitorización de entrada**. Al volver a la app se comprueba el permiso y, al pulsar el botón, que la escucha se puede crear; el panel muestra entonces «Tecla de recuperación lista». Son tres pulsaciones distintas de la tecla con el icono de subir brillo dentro de dos segundos: mantenerla apretada no cuenta. Si usas F1/F2 como teclas de función, puede ser necesario Fn + F2 para enviar el evento de brillo.

**Cuándo escucha (desde el build 14).** La app sólo escucha la tecla mientras ninguna pantalla muestra imagen: con **Pantallas apagadas · Mac activo** encendido, o cuando todas las pantallas están en negro, suspendidas, desconectadas o con un ajuste demasiado oscuro. Sigue escuchando 30 segundos después de que vuelva la imagen, para poder terminar las tres pulsaciones, y luego deja de hacerlo. Con una pantalla visible no hay escucha, así que macOS no muestra su aviso de «teclado y ratón» en la barra de menús y las tres pulsaciones no hacen nada; para eso está Control + Opción + Comando + R. Tampoco escucha cuando es macOS quien apaga las pantallas por inactividad: cualquier tecla las despierta. Si macOS no deja crear la escucha en ese momento, quedan el atajo y los dos ciclos de monitor externo. El DMG de la release v0.8.3 es el build 13, que escucha todo el tiempo.

La escucha es pasiva: no bloquea el ajuste normal de brillo ni registra texto o teclas de escritura. Esta recuperación despierta las pantallas, retira capas negras, restablece el color del sistema y asegura al menos un 50 % de brillo físico cuando ese control está disponible. No puede encender un monitor cuyo firmware haya dejado de aceptar DDC; en ese caso sigue haciendo falta su botón físico. El bloqueo de sesión o Entrada segura de macOS pueden impedir que el observador reciba eventos. El permiso para escuchar desde otras apps está documentado por [Apple](https://support.apple.com/en-md/guide/mac-help/mchl4cedafb6/mac).

Los selectores y controles muestran el nombre que macOS proporciona para cada pantalla. Puede aparecer un nombre genérico si el sistema no informa uno específico; la app no deduce del nombre el cable utilizado.

Selecciona una pantalla y arrastra sus controles. «Restaurar todo» intenta recuperar los valores que existían antes de los primeros cambios de esta sesión, incluyendo brillo y color. Los controles DDC se consultan antes de habilitarse; una petición de entrada o energía enviada al monitor puede cortar el canal y no confirma por sí sola que el firmware la haya aplicado.

Los sliders envían cambios continuamente mientras arrastras, sin esperar a soltar. Brillo nativo y gamma tienen un objetivo de hasta 30 actualizaciones por segundo; DDC limita envíos a 10 por segundo o al ritmo menor que permita el monitor. Sólo se conserva el último valor pendiente por control, para evitar acumular comandos y asegurar que se envía la posición final.

| Atajo | Acción |
| --- | --- |
| Subir brillo tres veces en dos segundos | Recuperación de emergencia, con Monitorización de entrada activada y todas las pantallas apagadas |
| Control + Opción + Comando + R | Recuperación de emergencia y brillo mínimo visible |
| Control + Opción + Comando + D | Alternar la desconexión de la pantalla integrada |
| Control + Opción + Comando + `−` | Bajar brillo de la pantalla bajo el cursor |
| Control + Opción + Comando + `+` (tecla `=`) | Subir brillo de la pantalla bajo el cursor |
| Clic o Escape en la capa negra | Reactivar esa pantalla |

Los atajos usan posiciones de teclas ANSI; pueden variar en otros teclados. Las teclas multimedia no ajustan todavía los monitores externos; opcionalmente se observa subir brillo para la recuperación triple, sólo con todas las pantallas apagadas. No abras a la vez dos instancias reales: los atajos y la propiedad de los ajustes pueden entrar en conflicto.

## Compatibilidad y límites

Activa **DDC/CI** en el menú físico del monitor. La compatibilidad depende del modelo, firmware, puerto, cable y dock. Los controles no disponibles se deshabilitan u ocultan. El transporte DDC actual es para Apple Silicon; DDC en Intel sigue pendiente. Brillo nativo y gamma pueden funcionar en Intel.

El brillo Apple, el transporte DDC y la desconexión de la integrada usan símbolos privados, cargados opcionalmente en ejecución. Para la desconexión se busca `CGSConfigureDisplayEnabled` en CoreGraphics o `SLSConfigureDisplayEnabled` en SkyLight. La disponibilidad y la aceptación de una petición pueden cambiar con macOS. La app no está preparada para distribuir en la Mac App Store.

La temperatura es una aproximación visual por atenuación de canales, sin calibración ICC. Igualar porcentajes de brillo no iguala luminancia ni nits. HDR y DisplayLink pueden limitar gamma. True Tone y Night Shift cambian la apariencia; otras apps que usan gamma pueden sobrescribir los ajustes. Para evaluar el color, evita controles de gamma simultáneos de otras apps.

«Mostrar imagen» sólo oculta el contenido cuando se desactiva; no desconecta la pantalla ni apaga su retroiluminación. Para apagar ambas iluminaciones utiliza el switch global. La suspensión DDC individual pide un cambio de energía al monitor, pero no se promete encendido por software. La restauración de ajustes requiere que el monitor siga accesible; no se garantiza ante cierre forzado o caída del proceso.

## Pruebas

Las [pruebas físicas pendientes](docs/VALIDACION.md#pruebas-pendientes-para-retomar) están guardadas y aplazadas hasta que el usuario indique que puede retomarlas.

```sh
bash scripts/test-portable.sh
```

Ejecuta los tests de color, normalización, persistencia, paquetes DDC y desconexión de la integrada. Esta última usa pantallas y procesos simulados para comprobar la política, el plazo, el guardián y los reintentos. Queda pendiente verificar en el MacBook Pro M2 Pro el traslado de ventanas, el límite del cursor, la retroiluminación y las rutas de reconexión. Con Xcode completo también se puede usar `swift test`.

La compilación y las pruebas de cálculo/protocolo no demuestran compatibilidad física. En la pantalla Retina integrada se comprobaron cambios de brillo nativo, temperatura por gamma, reposo real de pantallas, prevención de reposo del Mac y recuperación; también se verificó el control de brillo desde el panel rápido. El arrastre automatizado fue demasiado breve para medir una frecuencia sostenida. Los monitores DDC externos y la doble reconexión física de un monitor externo siguen pendientes de prueba. Detalle y límites: [VALIDACION.md](docs/VALIDACION.md).

## Estructura

`ScreenCore` contiene ajustes y transformaciones puras; `ScreenHardware` encapsula brillo, gamma y DDC; `ScreensControl` contiene la interfaz, sincronización, recuperación y acceso desde la barra de menú. La sesión y la detección de pantallas se inician con la app y continúan aunque la ventana grande esté cerrada.

## Licencia

ScreensControl se distribuye con la [licencia MIT](LICENSE). El transporte DDC adapta código de m1ddc, también con licencia MIT; su atribución está en [THIRD_PARTY_NOTICES.md](docs/THIRD_PARTY_NOTICES.md).
