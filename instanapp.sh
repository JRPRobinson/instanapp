#!/bin/bash

readonly OPT_PATH="/opt"
readonly DOWNLOAD_PATH="$HOME/Downloads"
readonly APP_DESKTOP="$HOME/.local/share/applications"
readonly DIR_INSTANAPP_INF="$HOME/.local/share/instanapp"
readonly NAME_ARCHIVE="instanapp_apps.txt"
readonly LIST_FILE="$DIR_INSTANAPP_INF/$NAME_ARCHIVE"

usage() {
  cat <<EOF
Uso: $0 [-i archive] [-l] [-p appname] [-v sha256] [-h]

Opciones:
  -i  Instala la aplicación en /opt y crea el .desktop
  -l  Lista las apps instaladas con instanapp
  -p  Purga la aplicacion instalada
  -v  Verifica la integridad del software
  -h  Ayuda
EOF
}

# ---------------------------------------------------------------
# Barra de progreso estilo pacman (escribe a stderr para no
# mezclarse con los valores que se capturan con $(...))
# ---------------------------------------------------------------
progress_bar() {
  local label=$1 current=$2 total=$3
  local cols pct left right width filled bar rest

  cols=$(tput cols 2>/dev/null || echo 80)
  (( total < 1 )) && total=1
  (( current > total )) && current=$total
  pct=$(( current * 100 / total ))

  left=$(printf " %-18.18s %5d/%-5d" "$label" "$current" "$total")
  right=$(printf " %3d%%" "$pct")

  width=$(( cols - ${#left} - ${#right} - 3 ))
  (( width < 10 )) && width=10

  filled=$(( pct * width / 100 ))
  bar=$(printf '%*s' "$filled" '' | tr ' ' '#')
  rest=$(printf '%*s' "$(( width - filled ))" '' | tr ' ' '-')

  printf "\r%s [%s%s]%s" "$left" "$bar" "$rest" "$right" >&2
}

# ---------------------------------------------------------------
# Extrae el archivo mostrando progreso real (por archivo extraído)
# ---------------------------------------------------------------
extract_with_progress() {
  local archive="$1" file_type="$2" tmp="$3"
  local total=0 count=0
  local -a cmd

  case $file_type in
    application/zip)
      total=$(unzip -Z1 "$archive" | wc -l)
      cmd=(unzip -o "$archive" -d "$tmp") ;;
    application/gzip|application/x-xz|application/x-bzip2|application/x-tar)
      total=$(tar -tf "$archive" | wc -l)
      cmd=(tar -xvf "$archive" -C "$tmp") ;;
    *)
      echo "Tipo no soportado: $file_type" >&2
      return 1 ;;
  esac

  "${cmd[@]}" | while IFS= read -r _; do
    count=$(( count + 1 ))
    progress_bar "Extrayendo" "$count" "$total"
  done

  # si la extracción falló, no mostramos 100%
  [[ ${PIPESTATUS[0]} -eq 0 ]] || { echo >&2; return 1; }

  progress_bar "Extrayendo" "$total" "$total"
  echo >&2
}

extract_app() {
  local archive="$1" file_type tmp name dest
  local -a entries

  file_type=$(file --mime-type -b "$archive")
  tmp=$(mktemp -d)
  trap "rm -rf '$tmp'" INT

  extract_with_progress "$archive" "$file_type" "$tmp" || {
    rm -rf "$tmp"
    trap - INT
    return 1
  }

  echo " Moviendo a $OPT_PATH ..." >&2

  mapfile -t entries < <(find "$tmp" -mindepth 1 -maxdepth 1)

  if [[ ${#entries[@]} -eq 1 && -d ${entries[0]} ]]; then
    name=$(basename "${entries[0]}")
    dest="$OPT_PATH/$name"
    sudo rm -rf "$dest"
    sudo mv "${entries[0]}" "$dest"
  else
    name=$(basename "$archive")
    name="${name%%.*}"   # postman-linux-x64
    name="${name%%-*}"   # postman
    name="${name^}"      # Postman
    dest="$OPT_PATH/$name"
    sudo rm -rf "$dest"
    sudo mkdir -p "$dest"
    sudo mv "$tmp"/* "$dest"/
  fi

  rm -rf "$tmp"
  trap - INT
  echo "$dest"
}

find_executable() {
  local dir="$1" base c choice
  local -a candidates

  base=$(basename "$dir" | tr '[:upper:]' '[:lower:]')
  base="${base%%-*}"

  mapfile -t candidates < <(
    find "$dir" -maxdepth 3 -type f -executable \
      ! -name "*.so*" ! -name "*.sh" ! -name "chrome-sandbox" 2>/dev/null
  )

  [[ ${#candidates[@]} -eq 0 ]] && return 1

  for c in "${candidates[@]}"; do
    if [[ $(basename "$c" | tr '[:upper:]' '[:lower:]') == *"$base"* ]]; then
      echo "$c"
      return 0
    fi
  done

  if [[ ${#candidates[@]} -eq 1 ]]; then
    echo "${candidates[0]}"
    return 0
  fi

  echo "Varios ejecutables encontrados, elige uno:" >&2
  select choice in "${candidates[@]}"; do
    [[ -n $choice ]] && { echo "$choice"; return 0; }
  done
}

find_icon() {
  local dir="$1" base
  base=$(basename "$dir" | tr '[:upper:]' '[:lower:]')
  base="${base%%-*}"

  find "$dir" -type f \
    \( -iname "*icon*.png" -o -iname "*icon*.svg" \
       -o -iname "*logo*.png" -o -iname "*logo*.svg" \
       -o -iname "*${base}*.png" -o -iname "*${base}*.svg" \) \
    -print0 2>/dev/null \
    | xargs -0 -r ls -S 2>/dev/null \
    | head -n1
}

create_desktop_entry() {
  local app_dir="$1" name exec_path icon_path desktop_file

  name=$(basename "$app_dir")
  mkdir -p "$APP_DESKTOP"

  exec_path=$(find_executable "$app_dir") || {
    echo "No se encontró ejecutable en $app_dir" >&2
    return 1
  }
  icon_path=$(find_icon "$app_dir")

  desktop_file="$APP_DESKTOP/${name}.desktop"

  cat > "$desktop_file" <<EOF
[Desktop Entry]
Type=Application
Name=$name
Exec="$exec_path" %U
Icon=${icon_path:-application-x-executable}
Terminal=false
Categories=Utility;
EOF

  chmod +x "$desktop_file"
  update-desktop-database "$APP_DESKTOP" 2>/dev/null
  echo "$name"
}

create_list_files() {
  local name="$1" repeat_app

  mkdir -p "$DIR_INSTANAPP_INF"
  touch "$LIST_FILE"

  repeat_app=$(grep -Fxc -- "$name" "$LIST_FILE")
  [[ "$repeat_app" -ge 1 ]] && return 1

  echo "$name" >> "$LIST_FILE"
}

verify_integrity() {
  local archive="$1" archive_convert hashcript
  
  [[ -f $archive ]] || archive = "$DOWNLOAD_PATH/$archive"
  [[ -f $archive ]] || { echo "Archivo no encontrado: $1" >&2; return 1; }

  archive_convert=$(sha256sum "$archive" | awk '{print $1}')
  
  read -rp "Hash Criptografico: " hashcript
  

  if [[ "${hashcript,,}" == "$archive_convert" ]]; then
    echo "La integridad del software es legitima\n
    Continuamos con la instalación de la app ..."
    install_app "$archive"
  else
    echo "El software no es confiable"
  fi
}

install_app() {
  local archive="$1" app_dir name

  sudo -v || return 1   # pide la contraseña antes, para no ensuciar la barra

  [[ -f $archive ]] || archive="$DOWNLOAD_PATH/$archive"
  [[ -f $archive ]] || { echo "Archivo no encontrado: $1" >&2; return 1; }

  app_dir=$(extract_app "$archive") || return 1

  echo " Creando acceso directo ..." >&2
  name=$(create_desktop_entry "$app_dir") || return 1

  create_list_files "$name" || true   # si ya estaba registrada, no es error
  echo " Instalada: $name" >&2
}

list_apps() {
  if [[ ! -s $LIST_FILE ]]; then
    echo "No hay apps instaladas con instanapp"
    return 0
  fi
  cat "$LIST_FILE"
}

delete_app() {
  local app="$1"

  if [[ -z "$app" ]]; then
    echo "Debes indicar el nombre de la app" >&2
    return 1
  fi

  if [[ ! -f $LIST_FILE ]] || ! grep -qxF -- "$app" "$LIST_FILE"; then
    echo "Esa app no se instaló con nosotros" >&2
    return 1
  fi

  sudo rm -rf "$OPT_PATH/$app"
  rm -f "$APP_DESKTOP/$app.desktop"
  grep -vxF -- "$app" "$LIST_FILE" > "$LIST_FILE.tmp"
  mv "$LIST_FILE.tmp" "$LIST_FILE"
  update-desktop-database "$APP_DESKTOP" 2>/dev/null
  echo "Se acaba de eliminar la app $app"
}

[[ $# -eq 0 ]] && { usage; exit 1; }

while getopts "i:lp:hv:" option; do
  case $option in
    i) install_app "$OPTARG" ;;
    l) list_apps ;;
    p) delete_app "$OPTARG" ;;
    v) verify_integrity "$OPTARG" ;;
    h) usage; exit 0 ;;
    \?) usage; exit 1 ;;
  esac
done
