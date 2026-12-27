# Oye: asistente de voz con Claude para iPhone

Di "Oye Claude", pide algo y la app responde en voz alta o hace la acción.

## Qué puede hacer

| Petición | Apple Music | YouTube Music |
|---|---|---|
| Poner una canción | Sí, sin salir de la app | Sí, abre YouTube Music |
| Poner un álbum o artista | Sí | Abre la búsqueda y tú eliges |
| Poner una playlist tuya | Sí | Sí, abre YouTube Music |
| Pausar, reanudar o cambiar de canción | Sí | No, iOS no lo permite |
| "Guarda esta canción en…" | Sí, la que esté sonando | Solo la última que abriste desde Oye; si no, di su nombre |
| Guardar una canción por su nombre | Sí | Sí |

También responde preguntas, busca en internet, crea recordatorios y avisos, prepara llamadas y
mensajes, abre rutas y ejecuta los atajos que autorices.

## 1. Compilar la app (sin Mac)

1. Crea una cuenta en [GitHub](https://github.com) y un repositorio vacío. Los repositorios públicos
   compilan gratis; los privados gastan minutos de tu cuota, y los de macOS cuentan más. El código no
   contiene claves.
2. En el repositorio, elige **uploading an existing file** y arrastra todo lo que hay en esta carpeta,
   incluida `.github`. Pulsa **Commit changes**.
3. Abre la pestaña **Actions** y espera a que "Compilar app" termine en verde.
4. Entra en esa ejecución y descarga **Oye-ipa**. Descomprime el ZIP para obtener `Oye.ipa`.

Si sale en rojo, abre el paso **Mostrar errores** y copia el texto para corregirlo.

## 2. Instalarla en el iPhone desde Windows

1. Instala [Sideloadly](https://sideloadly.io) y los programas de Apple que te pida.
2. Conecta el iPhone por cable y acepta confiar en el ordenador.
3. Arrastra `Oye.ipa` a Sideloadly, escribe tu Apple ID y pulsa **Start**.
4. En el iPhone, activa **Ajustes > Privacidad y seguridad > Modo de desarrollador** y reinicia.
5. Confía en tu Apple ID en **Ajustes > General > VPN y gestión de dispositivos**.

Con un Apple ID gratuito la app caduca a los 7 días y hay que reinstalarla. Con una cuenta de
desarrollador de Apple, que es de pago, dura un año. Sideloadly no es de Apple: puedes usar un
Apple ID secundario solo para firmar.

## 3. Conectar Claude

1. Entra en la [consola de Claude](https://platform.claude.com), añade saldo y crea una clave de API.
   La API se paga por uso. Pon un límite de gasto en la consola.
2. Pega la clave en los ajustes de Oye. No la compartas ni la subas a GitHub.

## 4. Activar "Oye Claude"

1. Abre Oye una vez y acepta los permisos.
2. En la app **Atajos**, crea un atajo con la acción **Hablar con Claude** de Oye.
3. Ve a **Ajustes > Accesibilidad > Atajos vocales**, añade ese atajo y graba la frase "Oye Claude".

También puedes asignar el atajo al botón de acción. Con el iPhone bloqueado, iOS pedirá Face ID.

## 5. Conectar YouTube Music (opcional)

Sin este paso, Oye solo puede abrir búsquedas en YouTube Music.

1. En [Google Cloud](https://console.cloud.google.com), crea un proyecto y activa
   **YouTube Data API v3**.
2. Configura la pantalla de consentimiento como **Externa** y añade tu cuenta como usuario de prueba.
3. Crea un **ID de cliente de OAuth** de tipo **iOS** con el identificador `com.personal.oye`.
4. Pega el ID en los ajustes de Oye y pulsa **Conectar YouTube Music**.

En modo de prueba, Google suele cerrar la sesión a los 7 días. La API tiene además un límite diario
gratuito de búsquedas.

## Añadir más acciones

Crea un atajo en la app Atajos, por ejemplo "Apagar luces", y escribe su nombre en
**Ajustes de Oye > Atajos permitidos**. Claude podrá ejecutarlo cuando se lo pidas.
