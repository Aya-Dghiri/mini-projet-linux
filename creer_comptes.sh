#!/usr/bin/env bash
set -Eeuo pipefail

LOG="/var/log/creer_comptes.log"
CREDENTIALS=""
SIMULATION=0
CREES=0
IGNORES=0
ERREURS=0

usage() {
    echo "Usage : sudo $0 [-n] fichier.csv"
    echo "  -n : mode simulation, aucune modification"
}
help() {
    usage
    echo
    echo "Description : crée les groupes et les comptes à partir d'un fichier CSV."
    echo "Format CSV : login;nom;prenom;groupe"
    echo "Options :"
    echo "  -n  Affiche les opérations prévues sans modifier le système."
    echo "  -h  Affiche cette aide."
}

log() {
    local message="$1"
    local date_heure
    date_heure="$(date '+%Y-%m-%d %H:%M:%S')"
    printf '[%s] %s\n' "$date_heure" "$message" | tee -a "$LOG"
}

if [[ "${EUID}" -ne 0 ]]; then
    echo "Erreur : ce script doit être exécuté avec sudo ou en root." >&2
    exit 1
fi
if [[ "${1:-}" == "-h" ]]; then
    help
    exit 0
fi

if [[ "${1:-}" == "-n" ]]; then
    SIMULATION=1
    shift
fi

if [[ "$#" -ne 1 ]]; then
    usage >&2
    exit 2
fi

CSV="$1"
if [[ ! -f "$CSV" || ! -r "$CSV" ]]; then
    echo "Erreur : fichier CSV introuvable ou illisible : $CSV" >&2
    exit 2
fi

if [[ "$SIMULATION" -eq 0 ]]; then
    touch "$LOG"
    chmod 600 "$LOG"
    CREDENTIALS="/root/identifiants_initiaux_$(date '+%Y%m%d_%H%M%S').csv"
    (umask 077; : > "$CREDENTIALS")
    chmod 600 "$CREDENTIALS"
    log "Début de la création des comptes à partir de $CSV"
else
    echo "[SIMULATION] Lecture de $CSV : aucune modification ne sera effectuée."
fi

while IFS=';' read -r login nom prenom groupe extra || [[ -n "${login:-}" ]]; do
    login="${login//$'\r'/}"
    nom="${nom//$'\r'/}"
    prenom="${prenom//$'\r'/}"
    groupe="${groupe//$'\r'/}"

    [[ -z "${login//[[:space:]]/}" ]] && continue
    [[ "$login" == "login" ]] && continue

    if [[ -z "${nom:-}" || -z "${prenom:-}" || -z "${groupe:-}" || -n "${extra:-}" ]]; then
        ((ERREURS+=1))
        message="Ligne invalide ignorée (champs manquants ou supplémentaires) : $login"
        if [[ "$SIMULATION" -eq 1 ]]; then echo "[SIMULATION] $message"; else log "$message"; fi
        continue
    fi

    if [[ ! "$login" =~ ^[a-z0-9]{3,16}$ ]]; then
        ((ERREURS+=1))
        message="Login invalide : $login (3 à 16 caractères, minuscules et chiffres uniquement)"
        if [[ "$SIMULATION" -eq 1 ]]; then echo "[SIMULATION] $message"; else log "$message"; fi
        continue
    fi

    if [[ ! "$groupe" =~ ^[a-zA-Z0-9_-]+$ ]]; then
        ((ERREURS+=1))
        message="Nom de groupe invalide pour $login : $groupe"
        if [[ "$SIMULATION" -eq 1 ]]; then echo "[SIMULATION] $message"; else log "$message"; fi
        continue
    fi

    if getent group "$groupe" >/dev/null; then
        :
    else
        if [[ "$SIMULATION" -eq 1 ]]; then
            echo "[SIMULATION] Création du groupe : $groupe"
        elif groupadd "$groupe"; then
            log "Groupe créé : $groupe"
        else
            ((ERREURS+=1))
            log "ERREUR : impossible de créer le groupe $groupe"
            continue
        fi
    fi

    if id "$login" >/dev/null 2>&1; then
        ((IGNORES+=1))
        message="Compte déjà existant, aucune modification : $login"
        if [[ "$SIMULATION" -eq 1 ]]; then echo "[SIMULATION] $message"; else log "$message"; fi
    else
        if [[ "$SIMULATION" -eq 1 ]]; then
            echo "[SIMULATION] Création du compte $login ($prenom $nom), groupe $groupe, shell /bin/bash, home /home/$login, droits 700."
            echo "[SIMULATION] Génération d'un mot de passe aléatoire et changement obligatoire à la première connexion."
            ((CREES+=1))
        else
            mot_de_passe="$(openssl rand -base64 12)"
            if useradd -m -s /bin/bash -c "$prenom $nom" -g "$groupe" "$login"; then
                if printf '%s:%s\n' "$login" "$mot_de_passe" | chpasswd \
                    && chage -d 0 "$login" \
                    && chmod 700 "/home/$login"; then
                    printf '%s;%s\n' "$login" "$mot_de_passe" >> "$CREDENTIALS"
                    ((CREES+=1))
                    log "Compte créé : $login (groupe principal : $groupe, home protégé en 700)"
                else
                    ((ERREURS+=1))
                    log "ERREUR : configuration du mot de passe ou des droits impossible pour $login"
                    unset mot_de_passe
                    continue
                fi
            else
                ((ERREURS+=1))
                log "ERREUR : création impossible pour le compte $login"
                unset mot_de_passe
                continue
            fi
            unset mot_de_passe
        fi
    fi

    if [[ "$SIMULATION" -eq 1 ]]; then
        echo "[SIMULATION] Préparation du répertoire partagé /srv/groupes/$groupe (droits 2770, SGID)."
    elif install -d -o root -g "$groupe" -m 2770 "/srv/groupes/$groupe"; then
        log "Répertoire partagé vérifié : /srv/groupes/$groupe (propriétaire root:$groupe, mode 2770)"
    else
        ((ERREURS+=1))
        log "ERREUR : impossible de préparer /srv/groupes/$groupe"
    fi
done < <(tail -n +2 "$CSV")

if [[ "$SIMULATION" -eq 1 ]]; then
    echo
    echo "BILAN SIMULATION : comptes à créer : $CREES ; comptes ignorés : $IGNORES ; erreurs : $ERREURS"
else
    log "BILAN : comptes créés : $CREES ; comptes ignorés : $IGNORES ; erreurs : $ERREURS"
    echo "Fichier des identifiants initiaux : $CREDENTIALS"
    echo "Accès réservé à root (permissions 600)."
fi

if [[ "$ERREURS" -gt 0 ]]; then
    exit 1
fi
exit 0
