# AlOndisplay

<img src="Resources/icon-256.png" width="96" alt="Ícono de AlOndisplay">

App de barra de menú para macOS. Mantiene la Mac despierta el tiempo que elijas, también con la tapa cerrada, para que un trabajo no se corte porque la pantalla se durmió.

## Por qué Swift

Está hecha en Swift. AlOndisplay le pide a macOS, desde la propia app, que no duerma la pantalla ni el sistema. No hace falta un programa aparte, ni Electron ni Tauri. El ícono de la barra y el panel flotante son de AppKit; el contenido del panel es SwiftUI, que viene con macOS.

No hace falta Xcode. Alcanza con las Command Line Tools.

## Qué hace

- Vive en la barra de menú. No aparece en el Dock.
- **Un clic en el ícono** abre el panel; no activa nada por sí solo. **Activar** arranca la duración de siempre: la última que elegiste (al principio, 2 horas). Con el panel abierto, Return hace lo mismo.
- El panel queda abierto mientras lo usás: sus botones no lo cierran. Se cierra con un clic afuera, otro clic en el ícono o Esc.
- El panel muestra el tiempo que queda y a qué hora termina, con el mismo aro del ícono. Durante una sesión podés sumar **+30 min** o **+1 h** sin cortarla, o detenerla.
- Duraciones de 15 y 30 minutos, 1, 2, 4 u 8 horas, o sin límite. Las teclas 1 a 7 las eligen con el panel abierto.
- **Hasta que termine una tarea**: lista los comandos que corren en una terminal (una compilación, una descarga, un agente) y mantiene la Mac despierta hasta que el que elijas termine.
- Al terminar suena «Glass» y la Mac vuelve a dormir normalmente. Lo mismo al detenerla o al salir.
- **Pantalla encendida**: si la apagás, la pantalla se apaga sola como siempre y solo la Mac sigue despierta.
- Opción de seguir despierta con la tapa cerrada.
- Opción de abrirse sola al iniciar sesión.
- El ícono es un aro con una pupila. Apagado, se adapta al modo claro u oscuro. Encendido, se ilumina y el aro se va vaciando como un temporizador: lo que queda va de las 12 en sentido horario. En el último minuto pasa a ámbar. Al lado muestra la cuenta regresiva.

## Tapa cerrada

macOS no deja que una app común impida el reposo al cerrar la tapa. Para eso hace falta `pmset -a disablesleep 1`, que corre como administrador.

La primera vez que activás este modo, AlOndisplay pide la contraseña e instala un ayudante. Es una sola vez. Después, cada sesión con la tapa cerrada pide **la huella** (Touch ID, o la contraseña de la Mac si no hay sensor o la tapa está cerrada). Cambiar la duración mientras está activo no pide nada. Si cancelás, la opción se apaga. Mientras está activo, el panel muestra «Tapa cerrada».

El ayudante son dos archivos de root: `/Library/LaunchDaemons/app.AlOndisplay.lid.plist` y `/Library/PrivilegedHelperTools/app.AlOndisplay.lid.sh`. `launchd` lo arranca solo cuando AlOndisplay escribe su archivo de sesión, y lo único que puede hacer es activar o desactivar el reposo con la tapa cerrada. Solo acepta sesiones de un AlOndisplay que esté abierto. macOS puede avisar que se agregó un ítem en segundo plano; si lo desactivás en **Ajustes del Sistema → General → Ítems de inicio y extensiones**, el modo tapa cerrada deja de funcionar. Para borrarlo, usá **Quitar el ayudante de tapa cerrada…** en el botón ⋯ del panel.

El reposo vuelve (`pmset -a disablesleep 0`) cuando:

- termina el tiempo,
- detenés la sesión o desmarcás la opción,
- salís de AlOndisplay (o se cierra de golpe),
- o la batería baja a 15% o menos y no está conectada.

Si la Mac se apaga en medio de una sesión con la tapa cerrada, macOS puede quedar sin reposo al cerrar la tapa. En ese caso el panel muestra un aviso con **Restaurar el reposo…**.

Dejá la Mac ventilada si la usás con la tapa cerrada.

## Instalar

La app no está firmada con un Developer ID, así que macOS avisa la primera vez.

1. Descomprimí `AlOndisplay.zip` y mové `AlOndisplay.app` a **Aplicaciones**.
2. Abrila. Si macOS dice que no puede verificar al desarrollador, dale a **OK**.
3. En **Ajustes del Sistema → Privacidad y seguridad**, bajá y tocá **Abrir de todas formas**.

O, en la terminal:

```sh
xattr -dr com.apple.quarantine /Applications/AlOndisplay.app
```

## Compilar

Hace falta macOS 13 o posterior y las Command Line Tools (`xcode-select --install`).

```sh
./build.sh          # corre los tests y genera AlOndisplay.app
./build.sh --zip    # también escribe AlOndisplay.zip
```

Los tests están en `Tests/`: `ParserTests.swift` cubre la lógica de la sesión, el ícono y la lista de tareas, y `LidTests.sh` prueba el ayudante de tapa cerrada con un `pmset` simulado, sin pedir contraseña.

En la Mac donde la compilás no aparece el aviso de Gatekeeper.

## Licencia

MIT. Ver [LICENSE](LICENSE).
