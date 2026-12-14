<p align="center">
  <img src="assets/logo-64.png" alt="Daemonette Logo" width="64" height="64">
</p>

<h1 align="center">Daemonette</h1>

<p align="center">
  <strong>Gestor ligero para la bandeja del sistema (AppIndicator) para controlar servicios, watchers y procesos locales en Linux sin sobrecoste de memoria.</strong>
</p>

<p align="center">
  <a href="#-características-principales">Características</a> •
  <a href="#-capturas-de-pantalla">Capturas</a> •
  <a href="#-requisitos-del-sistema-y-dependencias">Requisitos</a> •
  <a href="#️-compilación-e-instalación">Instalación</a> •
  <a href="#-uso-rápido">Uso</a> •
  <a href="#-arquitectura-del-proyecto">Arquitectura</a> •
  <a href="README.md">English Version</a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/lenguaje-Vala_%2F_C-blue.svg" alt="Vala">
  <img src="https://img.shields.io/badge/GUI-GTK%2B_3.0-orange.svg" alt="GTK 3">
  <img src="https://img.shields.io/badge/bandeja-Ayatana_AppIndicator-purple.svg" alt="AppIndicator">
  <img src="https://img.shields.io/badge/compilación-Meson_%7C_Make-green.svg" alt="Build">
  <img src="https://img.shields.io/badge/pruebas-57%2F57_pasando-brightgreen.svg" alt="Pruebas">
  <img src="https://img.shields.io/badge/licencia-MIT-blue.svg" alt="Licencia">
</p>

---

## 📸 Capturas de Pantalla

<p align="center">
  <img src="assets/screenshots/log-viewer.png" alt="Visor de Logs y Monitor de Recursos" width="90%">
  <br>
  <em>Visor centralizado de logs con coloreado ANSI, auto-scroll y telemetría de CPU y memoria en tiempo real.</em>
</p>

<p align="center">
  <img src="assets/screenshots/tray-menu.png" alt="Menú de Bandeja del Sistema" width="46%">
  &nbsp;&nbsp;&nbsp;&nbsp;
  <img src="assets/screenshots/service-dialog.png" alt="Configuración de Servicio y Variantes" width="46%">
  <br>
  <em>Izquierda: Control rápido desde la bandeja del sistema. Derecha: Editor modal de servicios, variables de entorno y variantes.</em>
</p>

---

## 🌟 Características Principales

- **Consumo de Memoria Ultrarreducido:** Escrito en **Vala** con **GTK+ 3.0** y **GLib/GObject**, compilando directamente a código nativo en C. Consume únicamente **~6 MB de memoria privada** (`RssAnon`) y **~20–28 MB de RSS total** (donde la mayor parte son librerías compartidas de GTK y del sistema ya residentes en caché), frente a los 150–350+ MB de alternativas basadas en Electron.
- **Cero Procesos Huérfanos (Aislamiento POSIX PGID):** Cada comando se ejecuta en su propio grupo de procesos (`setpgid`). Al detener un servicio (ej. `npm run dev`, `vite`, `fastapi`), se envía la señal de terminación a todo el árbol de subprocesos (`killpg`), garantizando que ningún puerto quede ocupado.
- **Integración Nativa con Docker, Podman y Compose:** Soporte de primer nivel para proyectos Compose (`up -d`, `stop`, `restart`, `logs -f`, `ps`) y contenedores independientes (`start/stop`). Funciona con **Docker Desktop**, **Docker Engine** nativo y **Podman** rootless (con `podman compose` o `podman-compose`); el motor se autodetecta y puede fijarse desde el menú del tray o con `DAEMONETTE_CONTAINER_ENGINE=docker|podman`.
- **Stacks y Agrupación de Servicios:** Agrupa microservicios, bases de datos, APIs backend y frontends web en Stacks organizados. Inicia, detén o reinicia entornos enteros con un solo clic desde el menú del tray, manteniendo intacto el control granular sobre cada servicio individual. ¡Mezcla contenedores Docker, proyectos Compose y procesos locales del host bajo el mismo Stack!
- **Bandeja del Sistema Minimalista y Jerárquica:** Menú de estado rápido en el panel superior (GNOME, MATE, XFCE, Cinnamon) mediante Ayatana AppIndicator, con submenú dedicado para cada servicio registrado.
- **Variantes de Comandos:** Soporte para ejecutar distintas variantes de un mismo servicio (ej. Modo Desarrollo, Modo E2E, Watcher de compilación, etc.) sin duplicar configuraciones base.
- **Variables de Entorno en Cascada:** Carga automática y herencia de variables desde el sistema, archivos `.env` locales del proyecto y variables personalizadas por servicio o variante.
- **Visor de Logs en Tiempo Real con ANSI:** Ventana centralizada con selector de servicios, coloreado ANSI de terminal, auto-scroll inteligente y monitorización en tiempo real de CPU y memoria RAM consultando `/proc`.
- **Integración con el Entorno:** Accesos directos para abrir la URL del servicio en el navegador predeterminado y abrir terminales modernas (`ptyxis`, `gnome-terminal`, `kitty`, `alacritty`, etc.) en el directorio de trabajo del proyecto.
- **Inicio con el Sistema (Autostart):** Activación/desactivación de inicio de sesión con un solo clic en `~/.config/autostart/`.
- **Soporte Bilingüe Nativo (Inglés y Español):** Detección automática del idioma del sistema operativo (inglés como base, español si el sistema operativo está configurado en español) con selector instantáneo y persistente en el menú de la bandeja o en `services.json`.

---

## 📋 Requisitos del Sistema y Dependencias

Para compilar Daemonette en distribuciones basadas en **Debian / Ubuntu**:

```bash
sudo apt update
sudo apt install -y \
    meson \
    ninja-build \
    valac \
    gcc \
    make \
    libgtk-3-dev \
    libayatana-appindicator3-dev \
    libjson-glib-dev \
    libgee-0.8-dev
```

En **Fedora**:

```bash
sudo dnf install -y \
    meson \
    ninja-build \
    vala \
    gcc \
    make \
    gtk3-devel \
    libayatana-appindicator-gtk3-devel \
    json-glib-devel \
    gee08-devel
```

En **Arch Linux**:

```bash
sudo pacman -S --needed \
    meson \
    ninja \
    vala \
    gcc \
    make \
    gtk3 \
    libayatana-appindicator \
    json-glib \
    libgee
```

La compilación headless de core/CLI no necesita GTK, AppIndicator ni pantalla.
Solo requiere los paquetes de desarrollo de GLib/GIO, Json-GLib y Gee.

---

## 🛠️ Compilación e Instalación

Daemonette incluye un `Makefile` como interfaz simplificada sobre Meson y Ninja para agilizar el flujo de trabajo:

### Opción A: Flujo rápido con `make` (Recomendado)

```bash
# Compilar el proyecto (configura build/ automáticamente si no existe)
make build
# o simplemente:
make

# Compilar y ejecutar la aplicación inmediatamente
make run

# Ejecutar la suite completa de pruebas unitarias
make test

# Generar paquete instalable .deb para Debian/Ubuntu
make deb

# Generar archivo comprimido universal para Linux .tar.gz
make tarball

# Limpiar binarios y objetos compilados
make clean

# Eliminar completamente el directorio build/
make distclean

# Instalar a nivel de sistema (opcional)
sudo make install

# Desinstalar del sistema
sudo make uninstall
```

### Opción B: Flujo manual con Meson y Ninja directo

```bash
# 1. Configurar el directorio de compilación
meson setup build

# 2. Compilar el ejecutable y las pruebas
ninja -C build

# 3. Ejecutar pruebas unitarias
meson test -C build --verbose

# 4. Instalar / Desinstalar a nivel de sistema
sudo ninja -C build install
sudo ninja -C build uninstall
```

Para compilar y probar solo las capas headless de core y CLI (sin GTK):

```bash
meson setup build-cli -Dgui=disabled
ninja -C build-cli
meson test -C build-cli --verbose

# O mediante make:
make headless
```

La GUI, el daemon y el CLI se pueden seleccionar de forma independiente al
configurar con `-Dgui=enabled|disabled` y `-Dcli=enabled|disabled`.

---

## 🚀 Uso Rápido

Inicia la aplicación de forma inmediata con:

```bash
make run
```

*(O ejecutando `./build/daemonette` o simplemente `daemonette` si ya lo instalaste en el sistema).*

El icono de Daemonette aparecerá inmediatamente en la bandeja del sistema (AppIndicator):
1. Haz clic en el icono para desplegar el menú principal.
2. Selecciona **➕ Register new service...** para configurar un servicio indicando su nombre, directorio de trabajo y comando.
3. Controla tus servicios directamente con los botones de acción rápida (**Start**, **Stop**, **Restart**, **Open in Browser**, **Open Terminal**).
4. Accede al **📋 Global Log Viewer...** para ver la salida y el consumo de recursos en tiempo real.

---

## 🧩 Daemon headless (systemd --user)

`daemonette-daemon` es un supervisor por usuario que controla los procesos de
los servicios, la configuración, las métricas y los logs. No depende de GTK ni
de una pantalla, así que funciona igual en una sesión de escritorio y en un
Ubuntu Server headless. Los clientes se comunican con él por un socket Unix, de
modo que todos comparten un único estado en lugar de supervisar cada uno su
propia copia de los servicios.

```bash
# Ejecutarlo en primer plano durante el desarrollo
./build/daemonette-daemon --allow-shutdown

# Instalar el binario y la unidad de usuario (el prefijo por defecto es /usr/local)
ninja -C build install
systemctl --user daemon-reload
systemctl --user enable --now daemonette.service

# Mantener el gestor de usuario activo tras cerrar sesión / en un servidor headless
loginctl enable-linger "$USER"
```

El daemon guarda su estado en rutas XDG:

- `~/.config/daemonette/services.json` — configuración (solo la escribe el daemon)
- `~/.local/state/daemonette/logs/<stack>/<service>.log` — logs durables en JSON Lines
- `$XDG_RUNTIME_DIR/daemonette/control.sock` — socket de control (directorio `0700`, socket `0600`)

Usa `--socket`, `--config-dir`, `--logs-dir`, `--no-autostart` y
`--allow-shutdown` para cambiar los valores por defecto. `--allow-shutdown`
está deshabilitado por defecto. El socket verifica las credenciales del par con
`SO_PEERCRED` y el daemon nunca se ejecuta como root. Consulta
[docs/daemon.md](docs/daemon.md) y [docs/ipc-protocol.md](docs/ipc-protocol.md)
para más detalles.

Paquetes de distribución:

| Paquete | Contenido |
| --- | --- |
| `daemonette-cli` | daemon, `daemonettectl` y unidad systemd de usuario (sin GTK) |
| `daemonette` | GUI GTK; depende de `daemonette-cli` |
| `daemonette-full` | todo en un solo paquete; proporciona y entra en conflicto con los paquetes split |
| `daemonette-<version>-linux-<arch>.tar.gz` | bundle portable; `install.sh [--cli-only\|--gui-only]` |

### Skill para agentes

`skills/daemonettectl/SKILL.md` es una skill portable para que los agentes usen
la CLI de forma segura (registrar, iniciar, detener, reiniciar, logs, stacks y
manejo de errores). Copia o enlaza la carpeta en el directorio de skills de tu
agente, por ejemplo `~/.config/opencode/skills/daemonettectl` o
`.opencode/skills/daemonettectl` dentro de un proyecto. La skill trata
`daemonettectl schema --json` como el contrato autoritativo.

> La GUI y `daemonettectl` son clientes del daemon, así que comparten un único
> estado: cerrar la ventana de la GUI deja los servicios en ejecución. Consulta
> [docs/cli.md](docs/cli.md) para el cliente de línea de comandos.

---

## 🧪 Pruebas Automatizadas

El proyecto cuenta con una suite completa de pruebas unitarias implementadas sobre el framework `GLib.Test`, verificando:
- Modelos de datos (`ServiceDefinition`, `ServiceVariant`, `ProcessMetrics`, `AppSettings`).
- Buffer circular de logs en memoria (`LogRingBuffer`) y políticas FIFO de descarte.
- Parseo de archivos de variables `.env` (comentarios, comillas, espacios).
- Serialización y persistencia de configuración JSON (`services.json`).
- Ciclo de vida de subprocesos, señales y aislamiento de grupo de procesos (`PGID`).
- Gestor de internacionalización (`I18n`), detección de locale del sistema, diccionarios y señales dinámicas.
- Resolución de rutas XDG para configuración, estado, logs y socket de control.
- Tokenización ANSI sin GTK y renderizado de etiquetas en el búfer de GTK.
- Filtrado de líneas de log prefijadas por contenedor.
- Protocolo JSON-RPC, framing NDJSON, permisos del socket Unix, suscripciones a eventos y reconexión del cliente.
- Manejo de peticiones del daemon, escritura atómica de configuración, persistencia/rotación y recarga de logs, autostart, apagado ordenado y reconexión de clientes de extremo a extremo.

Las pruebas están separadas por capa: `core`, `ipc` y `daemon` se ejecutan
headless sin GTK, mientras que `gui` cubre el renderer GTK y los diálogos.

Ejecutar pruebas:
```bash
make test
# o con meson:
meson test -C build --verbose

# Solo la suite headless de core/IPC/daemon/CLI:
make headless
```

---

## 🏗️ Arquitectura del Proyecto

```
daemonette/
├── assets/
│   ├── logo.png                      # Logo principal del proyecto (512x512)
│   ├── logo-64.png                   # Variante del logo (64x64)
│   ├── logo-32.png                   # Variante del logo (32x32)
│   └── screenshots/                  # Capturas de pantalla de la interfaz
│       ├── log-viewer.png            # Captura de la ventana principal de logs
│       ├── tray-menu.png             # Captura del menú de la bandeja
│       └── service-dialog.png        # Captura del diálogo de configuración
├── src/
│   ├── core/                         # Capa compartida sin GTK (daemon/CLI/GUI)
│   │   ├── models/
│   │   │   ├── service_definition.vala # Modelos de servicios, variantes y métricas
│   │   │   └── app_settings.vala       # Configuración global de la aplicación
│   │   ├── config/
│   │   │   └── service_manager.vala    # Persistencia JSON y parseo de .env
│   │   ├── runtime/
│   │   │   ├── process_runner.vala     # Subprocesos POSIX (PGID), pipes y señales
│   │   │   ├── resource_monitor.vala   # Lector de métricas RSS/CPU desde /proc
│   │   │   ├── container_runtime.vala  # Detección Docker/Podman, prefijo compose y socket
│   │   │   ├── docker_runner.vala      # Consultas y estadísticas de Docker/Podman/Compose
│   │   │   ├── log_buffer.vala         # Buffer circular en memoria
│   │   │   └── log_filter.vala         # Filtrado de logs prefijados por contenedor
│   │   ├── ansi/
│   │   │   └── ansi_tokenizer.vala     # Tokenizador ANSI puro (sin GTK)
│   │   └── util/
│   │       ├── i18n.vala               # Gestor de internacionalización (inglés/español)
│   │       └── paths.vala              # Rutas XDG de configuración/estado/runtime/logs
│   ├── ipc/                          # Protocolo JSON-RPC, framing y cliente/servidor (DAE-10)
│   ├── daemon/main.vala              # Punto de entrada del daemon de usuario (DAE-11)
│   ├── cli/                          # daemonettectl: comandos, salida JSON y esquema (DAE-3)
│   └── gui/                          # Capa GTK
│       ├── main.vala                 # Ciclo de vida de Gtk.Application
│       ├── ansi_renderer.vala        # Tokenizer ANSI → etiquetas de Gtk.TextBuffer
│       ├── terminal_launcher.vala    # Detección y lanzamiento de emuladores de terminal
│       ├── tray_indicator.vala       # Menús dinámicos con Ayatana AppIndicator
│       ├── log_viewer_window.vala    # Ventana minimalista de logs y monitorización
│       └── service_editor_dialog.vala# Diálogo de configuración y variantes de servicio
├── tests/
│   ├── core/                         # Pruebas headless de GLib (sin GTK ni Xvfb)
│   ├── gui/                          # Pruebas del renderer GTK y diálogos
│   └── support/test_utils.vala       # Utilidades de prueba y directorios temporales
├── data/
│   ├── gui/
│   │   ├── io.github.edpmath.Daemonette.desktop     # Lanzador de escritorio FreeDesktop
│   │   ├── io.github.edpmath.Daemonette.metainfo.xml# Metadatos de catálogo AppStream
│   │   └── icons/hicolor/                           # Iconos del sistema (16px a 512px)
│   └── systemd/user/daemonette.service.in           # Plantilla de unidad systemd de usuario
├── .github/
│   └── workflows/ci.yml              # CI de build, headless y empaquetado
├── packaging/
│   ├── debian/                       # Scripts de control y hooks postinst/postrm de Debian
│   │   ├── control
│   │   ├── postinst
│   │   └── postrm
│   ├── rpm/                          # Archivo de especificación .spec para Fedora/RPM
│   │   └── daemonette.spec
│   └── tarball/                      # Scripts para el archivo portable universal Linux
│       ├── install.sh
│       └── uninstall.sh
├── scripts/
│   ├── build_deb.sh                  # Generador automatizado de paquetes .deb
│   ├── build_tarball.sh              # Generador automatizado de archivo .tar.gz universal
│   └── mock_service.py               # Generador de servicios simulados para pruebas
├── Makefile                          # Wrapper de compilación rápida (build, test, headless)
├── meson.build                       # Targets Meson, dependencias por capa y pruebas
├── meson_options.txt                 # Opciones gui / cli
├── LICENSE
└── README.md
```

---

## 📄 Licencia

Este proyecto está distribuido bajo la licencia [MIT](LICENSE).
