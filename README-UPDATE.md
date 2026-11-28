# instanapp-update — Sistema de actualizaciones

Complemento **independiente** para `instanapp` que permite escanear, listar y actualizar aplicaciones instaladas. **No modifica el script original**.

---

## Archivos incluidos

| Archivo | Plataforma | Descripción |
|---------|------------|-------------|
| `instanapp-update` | Linux (bash) | Script principal de actualización |
| `instanapp-update.ps1` | Windows (PowerShell) | Versión nativa Windows |
| `instanapp-add-meta` | Linux (bash) | Helper para añadir metadatos tras instalar |

---

## Instalación

### Linux
```bash
# Dar permisos
chmod +x instanapp-update instanapp-add-meta

# Opcional: poner en PATH
sudo install -Dm755 instanapp-update /usr/local/bin/instanapp-update
sudo install -Dm755 instanapp-add-meta /usr/local/bin/instanapp-add-meta
```

### Windows
```powershell
# Ejecutar directamente (requiere PowerShell 5.1+)
.\instanapp-update.ps1 Check
```

---

## Uso rápido

### 1. Tras instalar una app con `instanapp`, registrar sus metadatos de actualización

```bash
# Linux: apps de GitHub Releases (Postman, VS Code, Obsidian, Discord, etc.)
./instanapp-add-meta Postman github_releases 10.24.0 "" postmanlabs/postman-app-support
./instanapp-add-meta Code github_releases 1.85.0 "" microsoft/vscode
./instanapp-add-meta Obsidian github_releases 1.5.12 "" obsidianmd/obsidian-releases

# Linux: AppImage
./instanapp-add-meta MiApp appimage 1.0.0

# Linux: URL directa
./instanapp-add-meta MiApp custom_url 1.0.0 "https://misitio.com/miapp-latest.tar.gz"
```

```powershell
# Windows: mismo concepto
.\instanapp-update.ps1 Metadata Postman github_releases 10.24.0 "" postmanlabs/postman-app-support
.\instanapp-update.ps1 Metadata MiApp custom_url 1.0.0 "https://misitio.com/miapp-latest.zip"
```

### 2. Escanear actualizaciones disponibles

```bash
# Linux
./instanapp-update -c
# o
instanapp-update --check

# Windows
.\instanapp-update.ps1 Check
```

**Salida ejemplo:**
```
==> Escaneando actualizaciones disponibles...

APP                  ACTUAL       NUEVA        ESTRATEGIA      ESTADO
----                 ------       -----        ----------      ------
Postman              10.24.0      10.25.1      github_releases ✓ Disponible
Obsidian             1.5.12       1.6.0        github_releases ✓ Disponible
MiAppRandom          2.0.0        ?            none            ⚠ Sin info

Actualizables: 2/3
Ejecuta 'instanapp-update -a' para actualizar todo
```

### 3. Actualizar

```bash
# Linux: actualizar todo
./instanapp-update -a

# Linux: actualizar una sola app
./instanapp-update -u Postman

# Windows
.\instanapp-update.ps1 UpdateAll
.\instanapp-update.ps1 Update Postman
```

### 4. Otras utilidades

```bash
# Registrar apps que ya estén en /opt pero no en el registro
./instanapp-update -r

# Listar todo el registro con metadatos
./instanapp-update -l

# Añadir metadatos manualmente (alternativa a add-meta)
./instanapp-update -m Postman github_releases 10.24.0 "" postmanlabs/postman-app-support
```

---

## Estrategias de actualización soportadas

| Estrategia | Funciona en | Qué necesita | Ejemplos |
|------------|-------------|--------------|----------|
| `github_releases` | Linux + Windows | Repo `owner/name` | Postman, VS Code, Obsidian, Discord, GitHub Desktop, etc. |
| `custom_url` | Linux + Windows | URL directa al archivo | Descargas propias, servidores internos |
| `appimage` | Solo Linux | `AppImageUpdate` instalado | Apps distribuidas como AppImage |
| `none` | Ambos | — | Sin auto-actualización |

### Cómo detectar la estrategia

- **GitHub Releases**: La app se descarga de `github.com/owner/repo/releases` → usa `github_releases` con `repo=owner/name`
- **AppImage**: El archivo descargado es `.AppImage` → usa `appimage`
- **URL fija conocida**: Tienes la URL directa del tarball/zip → usa `custom_url` con `url=...`
- **Otro**: Usa `none` y actualiza manual

---

## Formato del registro (JSON)

Ubicación:
- **Linux**: `~/.local/share/instanapp/instanapp_registry.json`
- **Windows**: `%LOCALAPPDATA%\instanapp\instanapp_registry.json`

Estructura:
```json
{
  "apps": {
    "Postman": {
      "name": "Postman",
      "version": "10.24.0",
      "update_strategy": "github_releases",
      "source_url": "",
      "repo": "postmanlabs/postman-app-support",
      "install_path": "/opt/Postman",
      "updated_at": "2026-11-28T10:30:00"
    }
  }
}
```

El script migra automáticamente el antiguo `instanapp_apps.txt` al nuevo formato JSON en la primera ejecución.

---

## Rutas de instalación por plataforma

| Plataforma | Directorio apps | Accesos directos |
|------------|-----------------|------------------|
| Linux | `/opt/<App>` | `~/.local/share/applications/<App>.desktop` |
| Windows | `%LOCALAPPDATA%\Programs\<App>` | `%APPDATA%\Microsoft\Windows\Start Menu\Programs\<App>.lnk` |

> **Windows usa `%LOCALAPPDATA%` (no requiere Admin)** para que funcione sin elevación de privilegios.

---

## Requisitos

### Linux
- `bash`, `jq`, `curl`, `tar`, `unzip`, `file`, `sudo`
- `AppImageUpdate` (opcional, para estrategia `appimage`)

### Windows
- PowerShell 5.1+ / PowerShell 7+
- `tar` (incluido en Windows 10 1803+ / Windows 11)

---

## Flujo típico completo

```bash
# 1. Instalar app con instanapp original
./instanapp -i postman-linux-x64.tar.gz

# 2. Añadir metadatos para actualizaciones futuras
./instanapp-add-meta Postman github_releases 10.24.0 "" postmanlabs/postman-app-support

# 3. Semanas después... comprobar actualizaciones
./instanapp-update -c

# 4. Actualizar si hay novedades
./instanapp-update -a
```

---

## Limitaciones conocidas

1. **Solo apps instaladas con instanapp** (o registradas manualmente con `-r`)
2. **GitHub Releases**: necesita que el asset coincida (`.tar.gz`, `.zip`, `.exe`, `.msi`)
3. **Versiones**: comparación simple de strings (semver básico)
4. **Windows**: no soporta `.AppImage` ni `AppImageUpdate`
5. **Sin dependencias**: no gestiona dependencias entre apps

---

## Licencia

MIT — Igual que `instanapp` original.