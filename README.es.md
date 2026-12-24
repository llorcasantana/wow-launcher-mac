# WoW Launcher para Mac

![WoW Launcher para Mac](docs/banner.png)

**Español** · [English](README.md)

Launcher nativo para macOS que abre **World of Warcraft 3.3.5a** (cliente
Windows de 32 bits, DirectX 9) en Macs con **Apple Silicon**, pensado para
servidores privados. El motor Wine va **integrado dentro de la app**: no
necesitas tener Wine, CrossOver ni Porting Kit instalados.

![Plataforma](https://img.shields.io/badge/macOS-Apple%20Silicon-black)
![Cliente](https://img.shields.io/badge/WoW-3.3.5a-blue)
![Licencia](https://img.shields.io/badge/licencia-MIT-green)

## Características

- **Motor integrado**: [MoBetta](https://github.com/rawdata369/MoBetta)
  v1.0.7, un motor Wine hecho para 3.3.5a en Apple Silicon. Corrige el crash
  ERROR #132 en selección de personaje, acelera la matemática x87 con
  `x87sidecar` y traduce Direct3D 9 a Metal con `mtld3d`.
- **Sin parchear el juego**: no modifica archivos del cliente ni inyecta DLLs
  en el proceso, importante frente a anti-cheats de servidores privados.
- **Selector de carpeta**: eliges la raíz del cliente y el launcher detecta
  `Wow.exe` automáticamente. La carpeta queda guardada.
- **Editor de realm**: escribe el host de tu servidor y actualiza la línea
  `set realmlist` en todos los `realmlist.wtf` detectados (raíz del cliente y
  `Data/<locale>/`), conservando el resto del archivo y creando respaldo
  `.bak`. También puedes editar el archivo completo.
- Botón **Jugar**, botón **Matar Wine** si el juego se cuelga y acceso al log.
- **Pantalla y gráficos**: selector de resolución con muchas dimensiones
  (la nativa de tu pantalla y escalas de su aspecto, más formatos comunes
  16:10 / 16:9 / 21:9 / 4:3), modo de ventana y preset de **calidad
  máxima** (MSAA 8x, filtrado anisotrópico 16x, distancia de visión y
  sombras al máximo). Todo se escribe en tu propio `WTF/Config.wtf` con
  respaldo `.bak`: sin inyectar DLLs ni tocar datos del juego. Si se ve
  achatado, elige una resolución con el aspecto de tu pantalla (la nativa).
- **ReShade (experimental, apagado por defecto)**: shaders de postproceso
  opcionales (sharpening, vibrance, SMAA). A diferencia de todo lo anterior,
  esto **inyecta un `d3d9.dll` en la carpeta y el proceso del juego**, algo
  que el anti-cheat de un servidor privado puede marcar. El launcher descarga
  el instalador oficial de ReShade 6.4.1 (SHA-256 verificado; la 6.5.x no
  compila shaders bajo Wine), lo ejecuta y puede desinstalarlo limpio,
  restaurando un `d3d9.dll` previo si lo había. Úsalo bajo tu riesgo.

## Requisitos

- Mac con Apple Silicon (M1 o posterior).
- Rosetta 2. Si falta, instálalo con:
  `softwareupdate --install-rosetta --agree-to-license`
- Xcode Command Line Tools para compilar: `xcode-select --install`
- Tu propio cliente WoW 3.3.5a. Este repo **no** incluye archivos del juego.
- Opcional: `brew install sevenzip` si la extracción del motor falla.

## Cómo se ejecuta

```bash
git clone https://github.com/llorcasantana/wow-launcher-mac.git
cd wow-launcher-mac
bash build.sh
open "build/WoW Launcher.app"
```

`build.sh` hace todo el trabajo:

1. Descarga el motor MoBetta v1.0.7 desde su release oficial en GitHub
   (con reanudación si la descarga se corta).
2. Verifica su SHA-256 antes de usarlo:
   `c9d298230642a6b045526251e12a24e4eb8a8709e16db3d72a2ec3d165b0d409`
3. Compila el launcher SwiftUI nativo (arm64).
4. Integra el motor en `WoW Launcher.app/Contents/SharedSupport/wine`.
5. Firma la app de forma ad-hoc.

La app resultante pesa varios cientos de MB por el motor integrado. Como no
está notarizada, la primera vez macOS puede bloquearla: clic derecho sobre la
app → **Abrir**.

Si ya descargaste el motor a mano, puedes reutilizarlo:

```bash
ENGINE_ARCHIVE=~/Downloads/WS12WineCX26.3_Mobetta.tar.7z bash build.sh
```

## Uso

1. Abre **WoW Launcher.app**.
2. Pulsa **Elegir carpeta…** y selecciona la carpeta raíz de tu cliente
   3.3.5a (donde está `Wow.exe`).
3. En **Realm** escribe el host de tu servidor, por ejemplo
   `logon.miservidor.com`, y pulsa **Guardar realm**.
4. Pulsa **▶ Jugar**. La primera vez se crea el prefix de Wine y tarda un
   poco más.

El cliente queda donde lo tengas; la app no lo copia. Los datos del launcher
viven fuera de la app:

- Prefix de Wine: `~/Library/Application Support/WoWLauncher/prefix`
- Log: `~/Library/Application Support/WoWLauncher/wine.log`

## Problemas frecuentes

- **«Falta Rosetta 2»**: ejecuta
  `softwareupdate --install-rosetta --agree-to-license` y vuelve a abrir.
- **macOS bloquea la app**: clic derecho → **Abrir** (firma ad-hoc, sin
  notarizar).
- **No detecta `Wow.exe`**: elige la raíz del cliente, no `Data/` ni
  `Interface/`.
- **El juego se cuelga**: pulsa **Matar Wine** y revisa el log con
  **Ver log**.
- **La descarga del motor se corta**: vuelve a correr `bash build.sh`; la
  descarga reanuda desde `build/cache/`.

## Cómo funciona por dentro

```text
WoW Launcher.app/
  Contents/MacOS/WoWLauncher          ← launcher SwiftUI (arm64)
  Contents/SharedSupport/wine/        ← motor MoBetta (Wine x86_64 vía Rosetta 2)
    bin/wine, bin/wineserver, bin/x87sidecar
    lib/wine/…                        ← ntdll parcheado, mtld3d (D3D9 → Metal)
```

El launcher lanza `wine Wow.exe` con un `WINEPREFIX` propio y el directorio
de trabajo en la carpeta del juego. `x87sidecar` se activa solo porque va en
`bin/x87sidecar` del motor; ojo, definir `ROSETTA_X87_PATH=` vacío lo apaga.

## Licencia

El código de este launcher se publica bajo licencia [MIT](LICENSE).

El motor integrado conserva sus propias licencias:

- Motor: [MoBetta](https://github.com/rawdata369/MoBetta) (LGPL-2.1), sobre
  Wine de CrossOver (LGPL-2.1), con
  [x87sidecar](https://github.com/athei/x87sidecar) (MIT) y `mtld3d` (Zlib).
  Las licencias viajan dentro de la app en
  `Contents/SharedSupport/wine/share/doc/`.
- Este proyecto no está afiliado a Blizzard Entertainment ni a ningún
  servidor privado. Úsalo con tu propio cliente y bajo las reglas de tu
  servidor.
