# Instalar ScreensControl 0.6.0 desde sus fuentes

El [repositorio privado jdsacoto/ScreensControl](https://github.com/jdsacoto/ScreensControl) conserva el código Swift, los scripts, las pruebas y la documentación para reconstruir la app cuando quieras. Requiere acceso a ese repositorio desde tu cuenta de GitHub. La autenticación de Git se configura en cada Mac; el proyecto no incluye credenciales.

## Requisitos

- macOS 13 o posterior como objetivo de la app.
- Command Line Tools de Apple con Swift 5.9 o posterior, o una instalación compatible de Xcode. La versión de las herramientas debe admitir el macOS donde compilas.
- Apple Silicon para el transporte DDC actual de monitores externos. Brillo nativo y gamma pueden funcionar en Intel; el transporte DDC para Intel está pendiente.
- Para controles externos, un monitor con DDC/CI activado y una conexión compatible. El firmware, el cable y el dock pueden limitar las funciones disponibles.

Si faltan las herramientas de desarrollo, ejecuta y completa su instalación antes de compilar:

```sh
xcode-select --install
```

Puedes consultar el compilador disponible con `swift --version`. No se necesita una cuenta de desarrollador de Apple para esta compilación local con firma ad hoc.

## Descargar, compilar y abrir

Desde la carpeta en la que quieras conservar el proyecto:

```sh
git clone https://github.com/jdsacoto/ScreensControl.git
cd ScreensControl
bash scripts/build-app.sh
open dist/ScreensControl.app
```

El script compila las fuentes, genera el icono, crea `dist/ScreensControl.app` y comprueba su firma local. Los binarios y los archivos de compilación se generan en tu Mac; `dist/` y `.build/` están excluidos de Git. El proyecto no descarga dependencias de código durante la compilación.

ScreensControl abre su icono en la barra superior, sin ventana ni icono en el Dock. Pulsa el icono para ver los controles rápidos; **Abrir app** muestra la ventana grande. Cerrar esa ventana mantiene la app en ejecución. **Salir y restaurar** intenta restaurar los ajustes y termina el proceso.

## Elegir la ubicación e iniciar con tu sesión

Puedes conservar la app en `dist/` o moverla a `~/Applications` desde Finder. Si decides moverla, utiliza antes **Salir y restaurar** y abre después la copia de su ubicación definitiva. Hazlo antes de activar el inicio de sesión y evita abrir dos copias reales a la vez.

En la app, **Abrir al iniciar sesión** registra voluntariamente `SMAppService.mainApp`. Al entrar en tu sesión de usuario, ScreensControl aparecerá en la barra sin abrir la ventana. El mismo switch permite desactivarlo. Si el estado está pendiente de autorización, revisa **Ajustes del Sistema → General → Ítems de inicio** y comprueba después el estado mostrado por la app.

Este registro es un ajuste local de cada Mac: guardarlo en GitHub o clonar el repositorio no lo activa en otro equipo. Tampoco se transfieren los permisos ni los perfiles personales. No se instala un LaunchAgent ni se requiere un servicio privilegiado; la app se inicia dentro de tu sesión de usuario.

Una vez registrado el inicio de sesión, conserva la app en la misma ubicación. Antes de moverla o borrarla, desactiva el switch. Después de moverla, vuelve a abrirla desde la nueva ubicación y configura de nuevo el registro.

## Permisos y recuperación

Para la recuperación opcional con tres pulsaciones de subir brillo, utiliza **Activar tecla de recuperación** y autoriza ScreensControl en **Ajustes del Sistema → Privacidad y seguridad → Monitorización de entrada**. El permiso se concede en cada Mac. Una nueva compilación con firma ad hoc puede requerir revalidarlo; comprueba el estado de la app antes de confiar en esa recuperación.

La escucha es pasiva y no sustituye las teclas de brillo para controlar monitores externos. La recuperación puede verse limitada por la pantalla bloqueada, Entrada segura o un teclado que envíe F2 en vez del evento de brillo. Los detalles y las otras vías de recuperación están en el [README](../README.md#uso-y-recuperación).

## Pruebas y comprobaciones pendientes

Para ejecutar las pruebas de cálculo, estado y protocolo sin modificar las pantallas:

```sh
bash scripts/test-portable.sh
```

Con Xcode completo también se puede usar `swift test`; algunas instalaciones de Command Line Tools no incluyen XCTest.

Las [pruebas físicas pendientes](VALIDACION.md#pruebas-pendientes-para-retomar) están guardadas y aplazadas hasta que el usuario pueda retomarlas. Clonar, compilar o ejecutar las pruebas puras no demuestra compatibilidad con un monitor concreto. Los controles DDC y la doble reconexión física de monitores externos requieren su propia validación. La [validación registrada](VALIDACION.md) distingue las comprobaciones realizadas de las pendientes.

## Volver a compilar más adelante

Conserva la carpeta del proyecto. Desde ella puedes repetir `bash scripts/build-app.sh`; no necesitas guardar un binario en Git para reconstruir la app. Para sustituir una copia instalada, sal de ScreensControl y conserva su ubicación definitiva. Tras reemplazarla, comprueba el estado del inicio de sesión y el permiso de Monitorización de entrada.

La app sigue teniendo los límites descritos en el README y no ofrece paridad completa con Lunar. Las atribuciones del transporte DDC se conservan en [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
