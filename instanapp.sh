#!/bin/bash

readonly INSTALL_DIR="/opt"
readonly DOWNLOADS_DIR="$HOME/Downloads"
readonly DESKTOP_ENTRIES_DIR="$HOME/.local/share/applications"
readonly DATA_DIR="$HOME/.local/share/instanapp"
readonly REGISTRY_NAME="instanapp_apps.txt"
readonly REGISTRY_FILE="$DATA_DIR/$REGISTRY_NAME"

usage() {
  cat <<EOF
Uso: $0 [-i archivo] [-l] [-r nombre_app] [-c archivo] [-h]

Opciones:
  -i  Instala la aplicación en /opt y crea su acceso directo (.desktop)
  -l  Lista las aplicaciones instaladas con instanapp
  -r  Elimina (remove) una aplicación instalada con instanapp
  -c  Comprueba (check) el hash SHA-256 del archivo y, si es válido, lo instala
  -h  Muestra esta ayuda
EOF
}

# ---------------------------------------------------------------
# Barra de progreso estilo pacman (escribe a stderr para no
# mezclarse con los valores que se capturan con $(...))
# ---------------------------------------------------------------
progress_bar() {
  local label=$1 current=$2 total=$3
  local term_cols percent left_text right_text bar_width filled_width filled_bar empty_bar

  term_cols=$(tput cols 2>/dev/null || echo 80)
  (( total < 1 )) && total=1
  (( current > total )) && current=$total
  percent=$(( current * 100 / total ))

  left_text=$(printf " %-18.18s %5d/%-5d" "$label" "$current" "$total")
  right_text=$(printf " %3d%%" "$percent")

  bar_width=$(( term_cols - ${#left_text} - ${#right_text} - 3 ))
  (( bar_width < 10 )) && bar_width=10

  filled_width=$(( percent * bar_width / 100 ))
  filled_bar=$(printf '%*s' "$filled_width" '' | tr ' ' '#')
  empty_bar=$(printf '%*s' "$(( bar_width - filled_width ))" '' | tr ' ' '-')

  printf "\r%s [%s%s]%s" "$left_text" "$filled_bar" "$empty_bar" "$right_text" >&2
}

# ---------------------------------------------------------------
# Extrae el archivo mostrando progreso real (por archivo extraído)
# ---------------------------------------------------------------
extract_with_progress() {
  local archive_path="$1" mime_type="$2" tmp_dir="$3"
  local total_files=0 extracted_count=0
  local -a extract_cmd

  case $mime_type in
    application/zip)
      total_files=$(unzip -Z1 "$archive_path" | wc -l)
      extract_cmd=(unzip -o "$archive_path" -d "$tmp_dir") ;;
    application/gzip|application/x-xz|application/x-bzip2|application/x-tar)
      total_files=$(tar -tf "$archive_path" | wc -l)
      extract_cmd=(tar -xvf "$archive_path" -C "$tmp_dir") ;;
    *)
      echo "Error: tipo de archivo no soportado ($mime_type)" >&2
      return 1 ;;
  esac

  "${extract_cmd[@]}" | while IFS= read -r _; do
    extracted_count=$(( extracted_count + 1 ))
    progress_bar "Extrayendo" "$extracted_count" "$total_files"
  done

  # si la extracción falló, no mostramos 100%
  [[ ${PIPESTATUS[0]} -eq 0 ]] || { echo >&2; return 1; }

  progress_bar "Extrayendo" "$total_files" "$total_files"
  echo >&2
}

extract_app() {
  local archive_path="$1" mime_type tmp_dir app_name dest_dir
  local -a extracted_entries

  mime_type=$(file --mime-type -b "$archive_path")
  tmp_dir=$(mktemp -d)
  trap "rm -rf '$tmp_dir'" INT

  extract_with_progress "$archive_path" "$mime_type" "$tmp_dir" || {
    rm -rf "$tmp_dir"
    trap - INT
    return 1
  }

  echo " Moviendo archivos a $INSTALL_DIR ..." >&2

  mapfile -t extracted_entries < <(find "$tmp_dir" -mindepth 1 -maxdepth 1)

  if [[ ${#extracted_entries[@]} -eq 1 && -d ${extracted_entries[0]} ]]; then
    app_name=$(basename "${extracted_entries[0]}")
    dest_dir="$INSTALL_DIR/$app_name"
    sudo rm -rf "$dest_dir"
    sudo mv "${extracted_entries[0]}" "$dest_dir"
  else
    app_name=$(basename "$archive_path")
    app_name="${app_name%%.*}"   # postman-linux-x64
    app_name="${app_name%%-*}"   # postman
    app_name="${app_name^}"      # Postman
    dest_dir="$INSTALL_DIR/$app_name"
    sudo rm -rf "$dest_dir"
    sudo mkdir -p "$dest_dir"
    sudo mv "$tmp_dir"/* "$dest_dir"/
  fi

  rm -rf "$tmp_dir"
  trap - INT
  echo "$dest_dir"
}

find_executable() {
  local app_dir="$1" base_name candidate selected
  local -a executables

  base_name=$(basename "$app_dir" | tr '[:upper:]' '[:lower:]')
  base_name="${base_name%%-*}"

  mapfile -t executables < <(
    find "$app_dir" -maxdepth 3 -type f -executable \
      ! -name "*.so*" ! -name "*.sh" ! -name "chrome-sandbox" 2>/dev/null
  )

  [[ ${#executables[@]} -eq 0 ]] && return 1

  for candidate in "${executables[@]}"; do
    if [[ $(basename "$candidate" | tr '[:upper:]' '[:lower:]') == *"$base_name"* ]]; then
      echo "$candidate"
      return 0
    fi
  done

  if [[ ${#executables[@]} -eq 1 ]]; then
    echo "${executables[0]}"
    return 0
  fi

  echo "Se encontraron varios ejecutables, elige uno:" >&2
  select selected in "${executables[@]}"; do
    [[ -n $selected ]] && { echo "$selected"; return 0; }
  done
}

find_icon() {
  local app_dir="$1" base_name
  base_name=$(basename "$app_dir" | tr '[:upper:]' '[:lower:]')
  base_name="${base_name%%-*}"

  find "$app_dir" -type f \
    \( -iname "*icon*.png" -o -iname "*icon*.svg" \
       -o -iname "*logo*.png" -o -iname "*logo*.svg" \
       -o -iname "*${base_name}*.png" -o -iname "*${base_name}*.svg" \) \
    -print0 2>/dev/null \
    | xargs -0 -r ls -S 2>/dev/null \
    | head -n1
}

create_desktop_entry() {
  local app_dir="$1" app_name exec_path icon_path desktop_file

  app_name=$(basename "$app_dir")
  mkdir -p "$DESKTOP_ENTRIES_DIR"

  exec_path=$(find_executable "$app_dir") || {
    echo "Error: no se encontró un ejecutable en $app_dir" >&2
    return 1
  }
  icon_path=$(find_icon "$app_dir")

  desktop_file="$DESKTOP_ENTRIES_DIR/${app_name}.desktop"

  cat > "$desktop_file" <<EOF
[Desktop Entry]
Type=Application
Name=$app_name
Exec="$exec_path" %U
Icon=${icon_path:-application-x-executable}
Terminal=false
Categories=Utility;
EOF

  chmod +x "$desktop_file"
  update-desktop-database "$DESKTOP_ENTRIES_DIR" 2>/dev/null
  echo "$app_name"
}

create_list_files() {
  local app_name="$1" already_registered

  mkdir -p "$DATA_DIR"
  touch "$REGISTRY_FILE"

  already_registered=$(grep -Fxc -- "$app_name" "$REGISTRY_FILE")
  [[ "$already_registered" -ge 1 ]] && return 1

  echo "$app_name" >> "$REGISTRY_FILE"
}

verify_integrity() {
  local archive_path="$1" computed_hash expected_hash

  [[ -f $archive_path ]] || archive_path="$DOWNLOADS_DIR/$archive_path"
  [[ -f $archive_path ]] || { echo "Error: archivo no encontrado ($1)" >&2; return 1; }

  computed_hash=$(sha256sum "$archive_path" | awk '{print $1}')

  read -rp "Ingresa el hash SHA-256 publicado por el desarrollador: " expected_hash

  if [[ "${expected_hash,,}" == "$computed_hash" ]]; then
    echo "Verificación exitosa: el hash coincide, el archivo es íntegro."
    echo "Continuando con la instalación ..."
    install_app "$archive_path"
  else
    echo "Verificación fallida: el hash no coincide. No se instalará el archivo." >&2
    return 1
  fi
}

install_app() {
  local archive_path="$1" app_dir app_name

  sudo -v || return 1   # pide la contraseña antes, para no ensuciar la barra

  [[ -f $archive_path ]] || archive_path="$DOWNLOADS_DIR/$archive_path"
  [[ -f $archive_path ]] || { echo "Error: archivo no encontrado ($1)" >&2; return 1; }

  app_dir=$(extract_app "$archive_path") || return 1

  echo " Creando acceso directo ..." >&2
  app_name=$(create_desktop_entry "$app_dir") || return 1

  create_list_files "$app_name" || true   # si ya estaba registrada, no es error
  echo " Instalación completada: $app_name" >&2
}

list_apps() {
  if [[ ! -s $REGISTRY_FILE ]]; then
    echo "No hay aplicaciones instaladas con instanapp."
    return 0
  fi
  cat "$REGISTRY_FILE"
}

delete_app() {
  local app_name="$1"

  if [[ -z "$app_name" ]]; then
    echo "Error: debes indicar el nombre de la aplicación." >&2
    return 1
  fi

  if [[ ! -f $REGISTRY_FILE ]] || ! grep -qxF -- "$app_name" "$REGISTRY_FILE"; then
    echo "Error: '$app_name' no fue instalada con instanapp." >&2
    return 1
  fi

  sudo rm -rf "$INSTALL_DIR/$app_name"
  rm -f "$DESKTOP_ENTRIES_DIR/$app_name.desktop"
  grep -vxF -- "$app_name" "$REGISTRY_FILE" > "$REGISTRY_FILE.tmp"
  mv "$REGISTRY_FILE.tmp" "$REGISTRY_FILE"
  update-desktop-database "$DESKTOP_ENTRIES_DIR" 2>/dev/null
  echo "Aplicación desinstalada: $app_name"
}

[[ $# -eq 0 ]] && { usage; exit 1; }

while getopts "i:lr:c:h" option; do
  case $option in
    i) install_app "$OPTARG" ;;
    l) list_apps ;;
    r) delete_app "$OPTARG" ;;
    c) verify_integrity "$OPTARG" ;;
    h) usage; exit 0 ;;
    \?) usage; exit 1 ;;
  esac
done
