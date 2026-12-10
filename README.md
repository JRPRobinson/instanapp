<p align="center">
  <img src="assets/logo.png" alt="Logo de instanapp" width="320">
</p>

<h1 align="center">Instanapp</h1>

<p align="center">
  <img src="https://img.shields.io/badge/versión-1.0.0-brightgreen" alt="Versión">
  <img src="https://img.shields.io/badge/licencia-MIT-blue" alt="Licencia">
</p>

<p align="center">Instalación y configuración de apps externas desde la terminal.</p>

> **🚧 En desarrollo activo**
> Instanapp ya es usable, pero el script se irá modificando poco a poco ya que me encuentro trabajando y tengo poco tiempo para el desarrollo.

Instanapp es un script en Bash que toma el archivo comprimido de una aplicación (por ejemplo, Postman descargado como `.tar.gz`), la instala en `/opt` y crea automáticamente el lanzador `.desktop`. Así la app aparece en el menú de aplicaciones sin configurar nada a mano. También puede comprobar la integridad del archivo con su hash SHA-256 antes de instalarlo, lista las apps que instaló y las elimina cuando ya no las necesites.

## Características

- Extrae archivos `.zip`, `.tar.gz`, `.tar.xz`, `.tar.bz2` y `.tar`.
- Verifica la integridad del archivo con SHA-256 antes de instalarlo (opción `-c`).
- Muestra una barra de progreso estilo pacman durante la extracción.
- Instala la aplicación en `/opt/<NombreApp>`.
- Detecta el ejecutable principal; si hay varios candidatos, te deja elegir.
- Busca el icono (`.png` o `.svg`) más grande dentro de la app.
- Crea el `.desktop` en `~/.local/share/applications`.
- Si no das la ruta completa, busca el archivo en `~/Downloads`.
- Registra lo que instala en `~/.local/share/instanapp/instanapp_apps.txt`.

## Requisitos

- Linux con entorno de escritorio (GNOME, KDE, XFCE, etc.)
- `bash`, `sudo`, `unzip`, `tar`, `file`, `sha256sum`
- `desktop-file-utils` (para `update-desktop-database`)

## Instalación

```bash
git clone https://github.com/JRPRobinson/instanapp.git
cd instanapp
chmod +x instanapp
```

Opcional, para usarlo desde cualquier carpeta:

```bash
sudo install -Dm755 instanapp /usr/local/bin/instanapp
```

## Uso

```bash
instanapp [-i archivo] [-l] [-r nombre] [-c archivo] [-h]
```

| Opción | Descripción |
|--------|-------------|
| `-i archivo` | Instala la aplicación en `/opt` y crea el `.desktop` |
| `-l` | Lista las apps instaladas con Instanapp |
| `-r nombre` | Elimina la app (borra su carpeta en `/opt` y su `.desktop`) |
| `-c archivo` | Comprueba el hash SHA-256 del archivo y, si coincide, lo instala |
| `-h` | Muestra la ayuda |

### Ejemplos

```bash
# Instalar desde ~/Downloads
instanapp -i postman-linux-x64.tar.gz

# Instalar con ruta completa
instanapp -i /ruta/a/mi-app.zip

# Verificar el hash y luego instalar
instanapp -c postman-linux-x64.tar.gz

# Ver las apps instaladas
instanapp -l

# Eliminar una app (usa el nombre que muestra -l)
instanapp -r Postman
```

Si no lo instalaste en el `PATH`, usa `./instanapp` en lugar de `instanapp`.

## Verificación de integridad

Con `-c`, Instanapp calcula el SHA-256 del archivo y te pide el hash publicado por el desarrollador. Si coinciden, continúa con la instalación; si no, se detiene y no instala nada.

Ten en cuenta:

- Copia el hash desde la página **oficial** del desarrollador, no desde el mismo sitio de descarga de un tercero.
- Un hash coincidente confirma que el archivo no se corrompió ni fue alterado, pero no garantiza por sí solo que el sitio sea confiable.
- Si el desarrollador firma sus instaladores, la firma digital es una verificación más sólida que el hash.

## ¿Cómo funciona?

1. Localiza el archivo (ruta indicada o `~/Downloads`).
2. Si usaste `-c`, verifica su hash SHA-256 antes de continuar.
3. Detecta su tipo y lo extrae en una carpeta temporal.
4. Lo mueve a `/opt`: si trae una sola carpeta usa su nombre; si no, lo deduce del archivo (`postman-linux-x64.tar.gz` → `Postman`).
5. Busca el ejecutable y el icono, y genera el `.desktop`.
6. Registra la app para poder listarla o eliminarla después.

## Notas

- Usa `sudo` para escribir y borrar en `/opt`, así que te pedirá la contraseña.
- Si ya existe una app con el mismo nombre en `/opt`, será reemplazada.
- Solo se pueden eliminar las apps instaladas con Instanapp (las de `-l`).
- La eliminación es definitiva: borra la carpeta completa de la app.
- Las opciones `-p` (purgar) y `-v` (verificar) de versiones anteriores pasaron a ser `-r` y `-c`.

## Contribuir

¿Ideas o errores? Abre un [issue](https://github.com/JRPRobinson/instanapp/issues).

## Licencia

Distribuido bajo la licencia MIT. Consulta el archivo `LICENSE`.

## Autor

**JRPRobinson** · [GitHub](https://github.com/JRPRobinson)
