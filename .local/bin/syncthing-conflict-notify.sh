#!/usr/bin/env bash
set -uo pipefail

WATCH_DIR="${HOME}/.passwords"
NOTIF_ID=9901

command -v dunstify >/dev/null 2>&1 || { echo "Falta dunstify (dunst)" >&2; exit 1; }
[ -d "$WATCH_DIR" ] || { echo "No existe $WATCH_DIR" >&2; exit 1; }

conflicts() {
  # Solo conflictos en el nivel superior del folder. Los archivos de
  # .stversions son versiones/relíquias antiguas de Syncthing, no conflictos activos.
  find "$WATCH_DIR" -mindepth 1 -maxdepth 1 -type f -name '*.sync-conflict-*' 2>/dev/null | sort
}

confirm_and_delete() {
  mapfile -t files < <(conflicts)
  if ((${#files[@]} == 0)); then
    dunstify -r "$NOTIF_ID" -a syncthing-watch "Syncthing" "No hay conflictos en ~/.passwords"
    return 0
  fi

  local list
  list=$(printf '• %s\n' "${files[@]##*/}")

  local confirmed=1
  if command -v zenity >/dev/null 2>&1; then
    if zenity --question --width=520 --title="Conflictos de Syncthing" \
      --text="¿Ya has resuelto el merge en ~/.passwords?\n\nSe eliminarán estos archivos de conflicto:\n\n$list" \
      --ok-label="Sí, eliminar conflictos" --cancel-label="Cancelar"; then
      confirmed=0
    fi
  elif command -v kdialog >/dev/null 2>&1; then
    if kdialog --title "Conflictos de Syncthing" --yesno \
      "¿Ya has resuelto el merge en ~/.passwords?\n\nSe eliminarán estos archivos de conflicto:\n\n$list"; then
      confirmed=0
    fi
  else
    local ans
    ans=$(dunstify -u critical -r 9902 -a syncthing-watch \
      -A "yes,Sí, merge resuelto: eliminar" \
      -A "no,Cancelar" \
      "¿Merge resuelto?" \
      "Se eliminarán ${#files[@]} conflicto(s) en ~/.passwords. Pulsa para confirmar.")
    [[ "$ans" == "yes" ]] && confirmed=0
  fi

  ((confirmed == 0)) || return 0

  # Re-list just before deletion to only remove current conflict files
  mapfile -t files < <(conflicts)
  if ((${#files[@]} == 0)); then
    dunstify -r "$NOTIF_ID" -a syncthing-watch "Syncthing" "No había conflictos que eliminar"
    return 0
  fi

  printf '%s\0' "${files[@]}" | xargs -0 rm -f --
  dunstify -r "$NOTIF_ID" -a syncthing-watch "Syncthing" "Eliminados ${#files[@]} archivo(s) de conflicto en ~/.passwords"
}

notify() {
  mapfile -t files < <(conflicts)
  ((${#files[@]} == 0)) && return 0

  local action example count
  count=${#files[@]}
  example=${files[0]##*/}
  action=$(dunstify -u critical -r "$NOTIF_ID" -a syncthing-watch \
    -A "delete,Eliminar conflictos" \
    -A "open,Abrir carpeta" \
    "Conflicto de Syncthing en ~/.passwords" \
    "${count} archivo(s) de conflicto. Ej.: ${example}\n(clic derecho para ver acciones)")

  case "$action" in
    delete) confirm_and_delete ;;
    open)   xdg-open "$WATCH_DIR" >/dev/null 2>&1 & ;;
  esac
}

watch_poll() {
  local seen=""
  while true; do
    mapfile -t files < <(conflicts)
    if ((${#files[@]} > 0)); then
      local sig
      sig=$(printf '%s\n' "${files[@]}" | sha1sum | awk '{print $1}')
      if [[ "$sig" != "$seen" ]]; then
        seen="$sig"
        notify &
      fi
    else
      seen=""
    fi
    sleep 10
  done
}

# Notify on startup if conflicts already exist
notify

if command -v inotifywait >/dev/null 2>&1; then
  inotifywait -m -q -r -e create,moved_to --format '%w%f' "$WATCH_DIR" |
  while IFS= read -r path; do
    # Solo conflictos directamente en el nivel superior del folder. Los
    # archivos dentro de .stversions/.stfolder son versiones/relíquias antiguas
    # de Syncthing, no conflictos activos, así que no los mostramos.
    [[ "$(dirname "$path")" == "$WATCH_DIR" ]] || continue
    [[ "$(basename "$path")" == *.sync-conflict-* ]] || continue
    # small debounce to coalesce bursts
    sleep 0.5
    notify &
  done
else
  echo "inotifywait no disponible; usando sondeo cada 10s" >&2
  watch_poll
fi
