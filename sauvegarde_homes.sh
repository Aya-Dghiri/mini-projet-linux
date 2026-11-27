#!/usr/bin/env bash
set -Eeuo pipefail

BACKUP_DIR="/var/backups/etudiants"
LOG="/var/log/sauvegarde_homes.log"
DATE="$(date '+%Y%m%d_%H%M%S')"
ARCHIVE="$BACKUP_DIR/etudiants_$DATE.tar.gz"

if [[ "$EUID" -ne 0 ]]; then
    echo "Erreur : lancez ce script avec sudo ou en root." >&2
    exit 1
fi

mkdir -p "$BACKUP_DIR"
touch "$LOG"
chmod 600 "$LOG"

log() {
    printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" | tee -a "$LOG"
}

if [[ ! -d /home || ! -d /srv/groupes ]]; then
    log "ERREUR : /home ou /srv/groupes est introuvable."
    exit 1
fi

log "Début de la sauvegarde de /home et /srv/groupes."

if tar -czf "$ARCHIVE" -C / home srv/groupes; then
    if tar -tzf "$ARCHIVE" >/dev/null; then
        log "Archive créée et vérifiée : $ARCHIVE"
    else
        rm -f "$ARCHIVE"
        log "ERREUR : l'archive créée est illisible."
        exit 1
    fi
else
    rm -f "$ARCHIVE"
    log "ERREUR : échec de la création de l'archive."
    exit 1
fi

# Trier les archives de la plus récente à la plus ancienne et supprimer au-delà de 7.
find "$BACKUP_DIR" -maxdepth 1 -type f -name 'etudiants_*.tar.gz' \
    -printf '%T@ %p\n' |
    sort -nr |
    tail -n +8 |
    cut -d' ' -f2- |
    while IFS= read -r ancienne_archive; do
        [[ -n "$ancienne_archive" ]] || continue
        rm -f -- "$ancienne_archive"
        log "Ancienne archive supprimée : $ancienne_archive"
    done

NOMBRE="$(find "$BACKUP_DIR" -maxdepth 1 -type f -name 'etudiants_*.tar.gz' | wc -l)"
log "Fin de la sauvegarde. Nombre d'archives conservées : $NOMBRE"
