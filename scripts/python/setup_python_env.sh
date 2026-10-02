#!/usr/bin/env bash
# Creates the optional Python virtual environment for DRUNet / PySceneDetect.
#
# The venv target defaults to ./venv next to this script (dev tree), but the
# app always passes VENV_DIR pointing at a per-user writable location
# (~/.local/share/fe-media-converter/python-venv). Never create the venv
# under /usr/share: it is root-owned and a normal user cannot write there.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VENV_DIR="${VENV_DIR:-${SCRIPT_DIR}/venv}"
REQ_BASE="${SCRIPT_DIR}/requirements.txt"
REQ_DRUNET="${SCRIPT_DIR}/requirements-drunet.txt"

echo "Setting up Python environment in: ${VENV_DIR}"

if ! command -v python3 >/dev/null 2>&1; then
  echo "ERROR: python3 not found. Install it with: sudo apt update && sudo apt install python3" >&2
  exit 1
fi

PY_VERSION="$(python3 -c 'import sys; print(f"{sys.version_info.major}.{sys.version_info.minor}")')"
PY_VENV_PKG="python3-venv"
if [ -n "${PY_VERSION}" ]; then
  PY_VENV_PKG="python${PY_VERSION}-venv"
fi

# Debian/Ubuntu split ensurepip out of the base python3 package. Detect it
# BEFORE creating a half-broken venv (this is the "ensurepip is not
# available" failure seen on fresh installs).
if ! python3 -c "import ensurepip" >/dev/null 2>&1; then
  echo "ERROR: the virtual environment was not created because ensurepip is not available." >&2
  echo "On Debian/Ubuntu systems, install it with:" >&2
  echo "  sudo apt update && sudo apt install ${PY_VENV_PKG} python3-pip" >&2
  exit 2
fi

# The target (or its parent) must be writable by the current user.
if [ -e "${VENV_DIR}" ] && [ ! -w "${VENV_DIR}" ]; then
  echo "ERROR: ${VENV_DIR} exists but is not writable by the current user." >&2
  echo "If this is a leftover system-wide venv under /usr/share, remove it (as root)" >&2
  echo "and let the app recreate it in your home directory." >&2
  exit 3
fi
if ! mkdir -p "${VENV_DIR}" 2>/dev/null; then
  echo "ERROR: cannot write to ${VENV_DIR}. Run the app as a normal user so the" >&2
  echo "environment is created in your home directory, not under /usr/share." >&2
  exit 3
fi

cleanup_partial() {
  # python -m venv may leave a broken dir behind on failure; remove it so a
  # retry starts clean. Only removes dirs created empty by this run.
  if [ ! -f "${VENV_DIR}/bin/python3" ]; then
    rm -rf "${VENV_DIR}"
  fi
}

if [ ! -f "${VENV_DIR}/bin/python3" ]; then
  rm -rf "${VENV_DIR}"
  if ! python3 -m venv "${VENV_DIR}"; then
    cleanup_partial
    echo "ERROR: 'python3 -m venv' failed. On Debian/Ubuntu you usually need:" >&2
    echo "  sudo apt update && sudo apt install ${PY_VENV_PKG} python3-pip" >&2
    exit 2
  fi
fi

# shellcheck disable=SC1091
source "${VENV_DIR}/bin/activate"
python -m pip install --upgrade pip setuptools wheel

if [ -f "${REQ_BASE}" ]; then
  python -m pip install -r "${REQ_BASE}"
fi

if [ -f "${REQ_DRUNET}" ]; then
  python -m pip install -r "${REQ_DRUNET}"
fi

echo "Done."
echo "Use: source ${VENV_DIR}/bin/activate"
