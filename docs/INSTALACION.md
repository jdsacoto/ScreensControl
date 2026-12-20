# Instalar ScreensControl

La versión 0.8.3 está publicada como `ScreensControl-0.8.3-AppleSilicon.dmg` en la [release v0.8.3](https://github.com/jdsacoto/ScreensControl/releases/tag/v0.8.3) y se instala sin compilar. Las versiones anteriores siguen disponibles en las releases. El repositorio es público: no necesitas una cuenta de GitHub para descargarlo. [Releases de ScreensControl](https://github.com/jdsacoto/ScreensControl/releases)

El repositorio también conserva los scripts, las pruebas y la documentación. [Repositorio jdsacoto/ScreensControl](https://github.com/jdsacoto/ScreensControl)

## Instalar desde el DMG

Requiere un Mac con **Apple Silicon (arm64)**. El ejecutable declara macOS 13.0 como mínimo; la validación actual se realizó en macOS 27. Este DMG no es para Intel. No necesitas Xcode, Command Line Tools ni un compilador para usar la app empaquetada.

1. Si ya utilizas ScreensControl, desactiva **Abrir al iniciar sesión** antes de sustituir o mover esa copia y utiliza **Salir y restaurar** para cerrarla. Evita abrir dos copias reales a la vez.
2. Descarga el DMG para Apple Silicon desde los adjuntos de la versión elegida.
3. Abre el DMG y arrastra **ScreensControl.app** a **Aplicaciones**. Si sustituyes una instalación anterior, debe estar cerrada.
4. Expulsa el DMG y abre **ScreensControl.app** desde **Aplicaciones**. Usa la copia instalada, no la imagen montada, para configurar el inicio de sesión.
5. Activa **Abrir al iniciar sesión** desde esa copia si quieres que se abra con tu usuario. En el equipo original se había registrado la app de `dist/`; el registro debe reconfigurarse desde su ubicación instalada.

ScreensControl muestra su icono en la barra superior, sin ventana ni icono en el Dock. Pulsa el icono para abrir los controles rápidos; **Abrir app** muestra la ventana grande. Cerrar esa ventana mantiene la app en ejecución. **Salir y restaurar** intenta restaurar los ajustes y termina el proceso.

## Firma y primera apertura

La compilación local predeterminada tiene **firma ad hoc y Hardened Runtime**, sin excepciones para inyección, bibliotecas sin firmar ni depuración. No está firmada con Developer ID ni notarizada por Apple, por lo que Gatekeeper puede bloquear la primera apertura. Una comprobación correcta de la firma local no garantiza que otro Mac permita abrirla automáticamente. `BUILD-INFO.json` registra la firma real, el Team ID si existe, Hardened Runtime y si se validó un ticket de notarización de la app incluida.

Si confías en el origen del archivo y macOS bloquea su apertura, revisa **Ajustes del Sistema → Privacidad y seguridad** después del intento. Si macOS ofrece **Abrir igualmente**, puedes utilizar esa excepción manual para esta app y confirmar su apertura. La disponibilidad de esa opción depende del sistema y de sus políticas. Consulta la [guía de Apple](https://support.apple.com/es-es/102445).

## Inicio de sesión y ubicación de la app

**Abrir al iniciar sesión** registra voluntariamente `SMAppService.mainApp`. Al entrar en tu sesión de usuario, ScreensControl aparece en la barra sin abrir la ventana. El mismo switch permite desactivarlo. Si el estado está pendiente de autorización, revisa **Ajustes del Sistema → General → Ítems de inicio** y comprueba después el estado mostrado por la app.

El registro y los permisos son locales a cada Mac: descargar un DMG o clonar el repositorio no los transfiere a otro equipo. Tampoco se transfieren los perfiles personales. No se instala un LaunchAgent ni se requiere un servicio privilegiado; la app se inicia dentro de tu sesión de usuario.

Conserva la app en la misma ubicación después de activar el inicio de sesión. Antes de moverla o borrarla, desactiva el switch. Tras moverla, vuelve a abrirla desde su nueva ubicación y configura de nuevo el registro.

## Permisos y recuperación

Para la recuperación opcional con tres pulsaciones de subir brillo, utiliza **Activar tecla de recuperación** y autoriza ScreensControl en **Ajustes del Sistema → Privacidad y seguridad → Monitorización de entrada**. El permiso se concede en cada Mac. Sustituir la app por otra compilación con firma ad hoc puede requerir revalidarlo; comprueba el estado de la app antes de confiar en esa recuperación.

El modo **Mac activo con la tapa cerrada** pide tu contraseña de administrador en el diálogo de macOS cada vez que lo enciendes. No instala ningún servicio: el proceso con privilegios termina al apagar el switch o al cerrarse la app, y devuelve el reposo normal.

La escucha es pasiva y no sustituye las teclas de brillo para controlar monitores externos. Desde el build 14 sólo existe mientras todas las pantallas están apagadas y 30 segundos después; con una pantalla visible, macOS no muestra su aviso de «teclado y ratón». La recuperación puede verse limitada por la pantalla bloqueada, Entrada segura o un teclado que envíe F2 en vez del evento de brillo. Los detalles y las otras vías de recuperación están en el [README](../README.md#uso-y-recuperación).

## Compilar desde fuentes como alternativa

La compilación requiere Command Line Tools de Apple con Swift 5.9 o posterior, o una instalación compatible de Xcode. La versión de las herramientas debe admitir el macOS donde compilas. Si faltan las herramientas, ejecuta y completa su instalación:

```sh
xcode-select --install
```

Para compilar 0.8.3, ejecuta el siguiente comando desde la carpeta del proyecto.

```sh
bash scripts/build-app.sh
```

La autenticación de Git se configura en cada Mac; el proyecto no incluye credenciales. Puedes consultar el compilador disponible con `swift --version`. No necesitas una cuenta de desarrollador de Apple para esta compilación local con firma ad hoc.

El script compila las fuentes, genera el icono, crea `dist/ScreensControl.app` y comprueba su firma local. No descarga dependencias de código durante la compilación. El transporte DDC actual está implementado para Apple Silicon; DDC para Intel está pendiente, aunque brillo nativo y gamma pueden funcionar al compilar para Intel.

### Firma Developer ID y notarización opcionales

Esta ruta está preparada, pero requiere que el propietario disponga de un certificado **Developer ID Application** válido con su clave privada en el Llavero y de un perfil de `notarytool` previamente configurado por él. En la revisión de este equipo no se encontró ninguna identidad válida disponible para firma. Los scripts no crean cuentas, compran membresías, conceden permisos ni guardan contraseñas o certificados en el proyecto.

Para firmar con tu certificado, indica su nombre completo de forma explícita:

```sh
SCREENSCONTROL_SIGN_IDENTITY='Developer ID Application: Tu nombre (TEAMID)' bash scripts/build-app.sh
```

Para enviar la app y el DMG al servicio de notarización de Apple, utiliza además el nombre de tu perfil existente del Llavero:

```sh
SCREENSCONTROL_SIGN_IDENTITY='Developer ID Application: Tu nombre (TEAMID)' \
SCREENSCONTROL_NOTARY_PROFILE='Tu perfil existente' \
bash scripts/package-installer.sh --notarize
```

`--notarize` realiza un envío a Apple; empaquetar sin ese argumento no envía la app. La ruta Developer ID utiliza sello de tiempo seguro, espera la aceptación de Apple y adjunta y valida los tickets de la app y del DMG antes de dejar el instalador final. Si falta el certificado, el perfil, las herramientas o la aceptación de Apple, el proceso termina con error y no afirma que el producto esté notarizado. Una firma local no sustituye esta validación. Referencia: [flujo de notarización de Apple](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow).

Conserva la misma identidad de desarrollador entre versiones. Una identidad estable ayuda a que macOS reconozca la app, pero no garantiza por sí sola que todos los permisos sigan concedidos después de una actualización; hay que comprobarlos.

Puedes mover la app compilada a `~/Applications` desde Finder antes de registrar el inicio de sesión. Cierra antes la copia abierta y abre después la de su ubicación definitiva.

## Fuentes, empaquetado y pruebas guardadas

`dist/` y `.build/` están excluidos de Git. Las fuentes y los scripts se conservan en el repositorio; los instaladores se distribuyen como adjuntos de Releases. El script de empaquetado es `scripts/package-installer.sh`. Generar un DMG y publicarlo en GitHub son pasos separados.

Para generar otro instalador desde una app compilada:

```sh
bash scripts/build-app.sh
bash scripts/package-installer.sh
```

El resultado queda en `dist/installers/`, junto con `SHA256SUMS.txt` y `BUILD-INFO.json`. El primero permite comprobar la integridad del DMG; el segundo identifica la arquitectura, la firma, el estado de Hardened Runtime, la evidencia de notarización de la app, el ejecutable y el commit de las fuentes. El campo `apple_notarized` sólo es verdadero si se ha validado un ticket adjunto a la app empaquetada; no se deduce de tener Developer ID.

Para volver a compilar más adelante, conserva la carpeta del proyecto y repite `bash scripts/build-app.sh`. Para sustituir una copia instalada, sal de ScreensControl y conserva su ubicación definitiva. Tras reemplazarla, comprueba el inicio de sesión y Monitorización de entrada.

Las [pruebas físicas pendientes](VALIDACION.md#pruebas-pendientes-para-retomar) están guardadas y aplazadas hasta que el usuario pueda retomarlas. La instalación no las ejecuta ni demuestra compatibilidad con un monitor concreto. Los controles DDC y la doble reconexión física de monitores externos requieren su propia validación. El firmware, el cable y el dock pueden limitar DDC/CI, que debe estar activado en el monitor.

Las pruebas puras permanecen disponibles mediante `bash scripts/test-portable.sh`; no modifican las pantallas. Con Xcode completo también se puede usar `swift test`, mientras que algunas instalaciones de Command Line Tools no incluyen XCTest. La [validación registrada](VALIDACION.md) distingue las comprobaciones realizadas de las pendientes.

La app mantiene los límites del README y no ofrece paridad completa con Lunar. Las atribuciones del transporte DDC se conservan en [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
