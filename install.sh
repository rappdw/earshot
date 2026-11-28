#!/usr/bin/env bash
# install.sh - install earshot for the current user.
#
#   bin/earshot      -> ~/.local/bin/earshot            (always updated)
#   python/*.py      -> ~/.local/share/earshot/*.py     (stdlib only; no venv)
#   etc/earshot.conf -> ~/.config/earshot/earshot.conf (preserved if it exists)
#
# earshot needs only python3 and ffmpeg on the Mac; earmark on the DGX Spark
# does the transcription.
#
# Usage:
#   ./install.sh                 # install/update scripts; never clobbers config
#   ./install.sh --force         # also overwrite an existing config (backs it up)
#   ./install.sh --uninstall

set -euo pipefail

SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN_DST="${HOME}/.local/bin/earshot"
CONF_DIR="${HOME}/.config/earshot"
CONF_DST="${CONF_DIR}/earshot.conf"
SHARE_DIR="${HOME}/.local/share/earshot"
VENV_DIR="${SHARE_DIR}/venv"

FORCE=0
UNINSTALL=0
for arg in "$@"; do
  case "$arg" in
    --force)        FORCE=1 ;;
    --uninstall)    UNINSTALL=1 ;;
    --with-python|--with-diarize)
      echo "install.sh: $arg is no longer needed (earshot 0.5 has no venv); ignoring" >&2 ;;
    -h|--help)   sed -n '2,14p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "install.sh: unknown argument: $arg" >&2; exit 1 ;;
  esac
done

if [ "${UNINSTALL}" -eq 1 ]; then
  rm -f "${BIN_DST}"
  echo "removed ${BIN_DST}"
  echo "left config in place: ${CONF_DST} (remove by hand if you want it gone)"
  echo "left share dir in place: ${SHARE_DIR} (remove by hand if you want it gone)"
  exit 0
fi

TOOLS="transcribe.py earmark.py summarize.py meetings.py"
# tools from earlier releases (diarization, the local Whisper path) that a
# stale copy in the share dir would otherwise leave behind
REMOVED="diarize.py speakers.py attribute.py timing.py"

# --- sanity: sources present ------------------------------------------------
for f in bin/earshot etc/earshot.conf; do
  if [ ! -f "${SRC_DIR}/${f}" ]; then
    echo "install.sh: ${SRC_DIR}/${f} not found" >&2; exit 1
  fi
done
for t in ${TOOLS}; do
  if [ ! -f "${SRC_DIR}/python/${t}" ]; then
    echo "install.sh: ${SRC_DIR}/python/${t} not found" >&2; exit 1
  fi
done

# --- install the scripts (always update) ------------------------------------
mkdir -p "${HOME}/.local/bin" "${SHARE_DIR}"
install -m 0755 "${SRC_DIR}/bin/earshot" "${BIN_DST}"
echo "installed ${BIN_DST}"
for t in ${TOOLS}; do
  install -m 0644 "${SRC_DIR}/python/${t}" "${SHARE_DIR}/${t}"
  echo "installed ${SHARE_DIR}/${t}"
done
for t in ${REMOVED}; do
  if [ -f "${SHARE_DIR}/${t}" ]; then
    rm -f "${SHARE_DIR}/${t}"
    echo "removed obsolete ${SHARE_DIR}/${t}"
  fi
done

# --- install the config (preserve existing) ---------------------------------
mkdir -p "${CONF_DIR}"
if [ -f "${CONF_DST}" ] && [ "${FORCE}" -eq 0 ]; then
  echo "kept existing config: ${CONF_DST} (use --force to overwrite)"
else
  if [ -f "${CONF_DST}" ]; then
    BACKUP="${CONF_DST}.bak.$(date +%Y%m%d%H%M%S)"
    cp "${CONF_DST}" "${BACKUP}"
    echo "backed up old config to ${BACKUP}"
  fi
  install -m 0644 "${SRC_DIR}/etc/earshot.conf" "${CONF_DST}"
  echo "installed ${CONF_DST}"
fi

# --- environment checks ------------------------------------------------------
if ! command -v ffmpeg >/dev/null 2>&1; then
  echo "WARNING: ffmpeg not found on PATH. Install it: brew install ffmpeg" >&2
fi

if ! command -v python3 >/dev/null 2>&1; then
  echo "WARNING: python3 not found on PATH (xcode-select --install, or brew install python)" >&2
fi
if [ -d "${VENV_DIR}" ]; then
  echo "NOTE: the old venv at ${VENV_DIR} is no longer used (it holds faster-whisper"
  echo "  and possibly torch). Remove it to reclaim the space:  rm -rf '${VENV_DIR}'"
fi

case ":${PATH}:" in
  *":${HOME}/.local/bin:"*) ;;
  *)
    echo
    echo "NOTE: ${HOME}/.local/bin is not on your PATH. Add this to your shell rc:"
    echo "  export PATH=\"\$HOME/.local/bin:\$PATH\""
    ;;
esac

echo
echo "Done. Try:  earshot devices"
echo "Then set EARSHOT_SPARK_HOST and EARSHOT_EARMARK_TOKEN in ${CONF_DST}."
