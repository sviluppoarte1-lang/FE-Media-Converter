#!/usr/bin/env bash
# Unica fonte di verità per la versione dell'app: pubspec.yaml.
# Tutti gli script di packaging (deb, AUR/pacman) devono leggere da qui
# invece di hard-coded costanti, così un bump di versione in pubspec.yaml
# si propaga automaticamente a tutti i formati di pacchetto.
#
# Uso:  source "$(dirname "$0")/scripts/version.sh" [percorso/pubspec.yaml]
# Esporta: APP_VERSION (es. "2.0.6"), PKGREL (build number, es. "1")

set -euo pipefail

_version_script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
_pubspec_file="${1:-$(dirname "$_version_script_dir")/pubspec.yaml}"

if [[ ! -f "$_pubspec_file" ]]; then
    echo "[version.sh] ERRORE: pubspec.yaml non trovato in $_pubspec_file" >&2
    return 1 2>/dev/null || exit 1
fi

# "version: 2.0.6+1" → APP_VERSION=2.0.6, PKGREL=1
_version_line="$(grep -m1 -E '^[[:space:]]*version:' "$_pubspec_file" || true)"
if [[ -z "$_version_line" ]]; then
    echo "[version.sh] ERRORE: riga 'version:' non trovata in $_pubspec_file" >&2
    return 1 2>/dev/null || exit 1
fi

# Rimuove il prefisso "version:" e gli spazi, poi normalizza "+N" → "N.N.N N"
_version_field="${_version_line#version:}"
_version_field="$(echo "$_version_field" | tr -d '[:space:]' | tr -d "\"'" | sed -E 's/\+/_/')"

APP_VERSION="${_version_field%%_*}"
PKGREL="1"
[[ "$_version_field" == *_* ]] && PKGREL="${_version_field#*_}"

if ! [[ "$APP_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "[version.sh] ERRORE: formato versione inatteso in pubspec.yaml: '$APP_VERSION' (atteso X.Y.Z)" >&2
    return 1 2>/dev/null || exit 1
fi

export APP_VERSION PKGREL

echo "[version.sh] Versione da pubspec.yaml: APP_VERSION=$APP_VERSION PKGREL=$PKGREL" >&2