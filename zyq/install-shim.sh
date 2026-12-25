#!/usr/bin/env bash
set -e
export DEBIAN_FRONTEND=noninteractive
export LC_ALL=C
APP="$1"
ACTION="$2"
DEF_FILE="$3"
CACHE_DIR="$4"

DEFVER=''; PRETTY_NAME=''; WEBSITE=''; SUMMARY=''; METHOD=''; URL=''; ARCHS_SUPPORTED='amd64'; CODENAMES_SUPPORTED=''
APT_REPO_URL=''; APT_REPO_OPTIONS=''; PPA=''; GPG_KEY_URL=''; ASC_KEY_URL=''; REPO_KEY_URL=''
GITHUB_REPO=''; GITLAB_REPO=''; RELEASE='latest'
HOST_ARCH=$(dpkg --print-architecture 2>/dev/null || echo amd64)
HOST_CPU=$(uname -m 2>/dev/null || echo x86_64)
OS_ID=$( . /etc/os-release 2>/dev/null; echo "${ID:-debian}")
OS_ID_PRETTY=$( . /etc/os-release 2>/dev/null; echo "${NAME:-Debian}")
OS_CODENAME=$( . /etc/os-release 2>/dev/null; echo "${VERSION_CODENAME:-stable}")
UPSTREAM_ID="${OS_ID}"
UPSTREAM_CODENAME="${OS_CODENAME}"
CACHE_FILE="${CACHE_DIR}/${APP}.json"
if [ "$(id -ru)" -eq 0 ]; then ELEVATE=""; elif command -v sudo >/dev/null; then ELEVATE="sudo"; else ELEVATE="doas"; fi

fancy_message() { echo "[deb-get] $*"; }
unroll_url() { curl -w "%{url_effective}" -I -L -s -S "$1" -o /dev/null; }
get_website() { :; }
version_gt() { dpkg --compare-versions "$1" gt "$2"; }
version_ge() { dpkg --compare-versions "$1" ge "$2"; }
version_le() { dpkg --compare-versions "$1" le "$2"; }
version_lt() { dpkg --compare-versions "$1" lt "$2"; }

get_github_releases() {
  GITHUB_REPO="${1:-$GITHUB_REPO}"
  RELEASE="${2:-$RELEASE}"
  mkdir -p "$CACHE_DIR"
  local api="https://api.github.com/repos/${GITHUB_REPO}/releases/${RELEASE}"
  if [ "$RELEASE" = "latest" ] || [ -z "$RELEASE" ]; then
    api="https://api.github.com/repos/${GITHUB_REPO}/releases/latest"
  fi
  local auth=()
  if [ -n "${DEBGET_TOKEN:-}" ]; then auth=(-H "Authorization: token ${DEBGET_TOKEN}"); fi
  if [ ! -s "$CACHE_FILE" ] || [ -n "$(find "$CACHE_FILE" -mmin +60 2>/dev/null)" ]; then
    curl -fsSL "${auth[@]}" -H "Accept: application/vnd.github+json" "$api" -o "$CACHE_FILE" || true
  fi
}

get_gitlab_releases() {
  GITLAB_REPO="${1:-$GITLAB_REPO}"
  RELEASE="${2:-$RELEASE}"
  mkdir -p "$CACHE_DIR"
  local project="$GITLAB_REPO"
  local api
  if [[ "$project" == https://* ]]; then
    local enc
    enc=$(python3 -c "import urllib.parse,sys; print(urllib.parse.quote(sys.argv[1], safe=''))" "$project")
    api="https://gitlab.com/api/v4/projects/${enc}/releases"
  else
    local enc
    enc=$(python3 -c "import urllib.parse,sys; print(urllib.parse.quote(sys.argv[1], safe=''))" "$project")
    api="https://gitlab.com/api/v4/projects/${enc}/releases"
  fi
  if [ "$RELEASE" = "latest" ] || [ -z "$RELEASE" ] || [ "$RELEASE" = "permalink/latest" ]; then
    api="${api}/permalink/latest"
  else
    api="${api}/${RELEASE}"
  fi
  local auth=()
  if [ -n "${DEBGET_TOKEN:-}" ]; then auth=(-H "PRIVATE-TOKEN: ${DEBGET_TOKEN}"); fi
  if [ ! -s "$CACHE_FILE" ] || [ -n "$(find "$CACHE_FILE" -mmin +60 2>/dev/null)" ]; then
    curl -fsSL "${auth[@]}" "$api" -o "$CACHE_FILE" || true
  fi
}

get_website() { :; }

# Source def (helpers above are available)
# shellcheck source=/dev/null
set +e
. "$DEF_FILE"
set -e

# infer method if missing
if [ -z "$METHOD" ]; then
  if [ -n "$PPA" ]; then METHOD="ppa";
  elif [ -n "$APT_REPO_URL" ] || [ -n "$ASC_KEY_URL" ]; then METHOD="apt";
  elif [ -n "$GITHUB_REPO" ]; then METHOD="github";
  elif [ -n "$GITLAB_REPO" ]; then METHOD="gitlab";
  elif [ -n "$URL" ]; then METHOD="direct";
  else
    if grep -q "get_github_releases" "$DEF_FILE" 2>/dev/null; then METHOD="github"; fi
    if [ -z "$METHOD" ] && grep -q "get_gitlab_releases" "$DEF_FILE" 2>/dev/null; then METHOD="gitlab"; fi
    if [ -z "$METHOD" ] && grep -q "get_website" "$DEF_FILE" 2>/dev/null; then METHOD="website"; fi
  fi
fi

# extract github repo from def content if needed
if [ -z "$GITHUB_REPO" ] && grep -q "get_github_releases" "$DEF_FILE" 2>/dev/null; then
  GITHUB_REPO=$(grep -oE 'get_github_releases[[:space:]]+"[^"]+"' "$DEF_FILE" | head -n1 | sed -E 's/.*"([^"]+)".*/\1/')
fi

github_asset_url() {
  local repo="$1"
  local api="https://api.github.com/repos/${repo}/releases/${RELEASE}"
  if [ "$RELEASE" = "latest" ] || [ -z "$RELEASE" ]; then
    api="https://api.github.com/repos/${repo}/releases/latest"
  fi
  local auth=()
  if [ -n "${DEBGET_TOKEN:-}" ]; then auth=(-H "Authorization: token ${DEBGET_TOKEN}"); fi
  local json
  if [ -s "$CACHE_FILE" ]; then json=$(cat "$CACHE_FILE"); else json=$(curl -fsSL "${auth[@]}" -H "Accept: application/vnd.github+json" "$api"); fi
  local url
  url=$(printf '%s' "$json" | grep -oE '"browser_download_url"[^"]*"[^"]+\.deb"' | sed -E 's/.*"(https:[^"]+)"/\1/' | grep -i "$HOST_ARCH" | grep -vi musl | head -n1)
  if [ -z "$url" ]; then
    url=$(printf '%s' "$json" | grep -oE '"browser_download_url"[^"]*"[^"]+\.deb"' | sed -E 's/.*"(https:[^"]+)"/\1/' | grep -i "$HOST_ARCH" | head -n1)
  fi
  if [ -z "$url" ]; then
    url=$(printf '%s' "$json" | grep -oE '"browser_download_url"[^"]*"[^"]+\.deb"' | sed -E 's/.*"(https:[^"]+)"/\1/' | head -n1)
  fi
  printf '%s' "$url"
}

install_deb_file() {
  local deb="$1"
  $ELEVATE dpkg -i "$deb" || $ELEVATE apt-get -f install -y
}

setup_apt_repo() {
  if [ -n "$ASC_KEY_URL" ] && [ -n "$APT_REPO_URL" ]; then
    local keyring="/usr/share/keyrings/${APP}-archive-keyring"
    $ELEVATE mkdir -p /usr/share/keyrings
    curl -fsSL "$ASC_KEY_URL" | $ELEVATE tee "${keyring}.asc" >/dev/null
    local list="/etc/apt/sources.list.d/${APP}.list"
    echo "deb [signed-by=${keyring}.asc] ${APT_REPO_URL} ${APT_REPO_OPTIONS}" | $ELEVATE tee "$list" >/dev/null
    $ELEVATE apt-get update || true
  elif [ -n "$GPG_KEY_URL" ] && [ -n "$APT_REPO_URL" ]; then
    local keyring="/usr/share/keyrings/${APP}-archive-keyring.gpg"
    $ELEVATE mkdir -p /usr/share/keyrings
    curl -fsSL "$GPG_KEY_URL" | $ELEVATE gpg --dearmor -o "$keyring" 2>/dev/null || curl -fsSL "$GPG_KEY_URL" | $ELEVATE tee "$keyring" >/dev/null
    local list="/etc/apt/sources.list.d/${APP}.list"
    echo "deb [signed-by=${keyring}] ${APT_REPO_URL} ${APT_REPO_OPTIONS}" | $ELEVATE tee "$list" >/dev/null
    $ELEVATE apt-get update || true
  fi
}

remove_apt_repo() {
  $ELEVATE rm -f "/etc/apt/sources.list.d/${APP}.list" "/usr/share/keyrings/${APP}-archive-keyring.asc" "/usr/share/keyrings/${APP}-archive-keyring.gpg" || true
  if [ -n "$PPA" ]; then
    $ELEVATE add-apt-repository --remove -y "$PPA" || true
  fi
}

case "$METHOD" in
  apt)
    if [ "$ACTION" = "install" ] || [ "$ACTION" = "reinstall" ]; then
      setup_apt_repo
      $ELEVATE apt-get install -y "$APP"
    elif [ "$ACTION" = "remove" ]; then
      $ELEVATE apt-get remove -y "$APP"
      [ "${REMOVE_REPO:-0}" = "1" ] && remove_apt_repo || true
    elif [ "$ACTION" = "purge" ]; then
      $ELEVATE apt-get purge -y "$APP"
      [ "${REMOVE_REPO:-0}" = "1" ] && remove_apt_repo || true
    fi
    ;;
  ppa)
    if [ "$ACTION" = "install" ] || [ "$ACTION" = "reinstall" ]; then
      if [ -n "$PPA" ]; then
        $ELEVATE add-apt-repository -y -n "$PPA" || true
        $ELEVATE apt-get update || true
      fi
      $ELEVATE apt-get install -y "$APP"
    elif [ "$ACTION" = "remove" ]; then
      $ELEVATE apt-get remove -y "$APP"
      [ "${REMOVE_REPO:-0}" = "1" ] && remove_apt_repo || true
    elif [ "$ACTION" = "purge" ]; then
      $ELEVATE apt-get purge -y "$APP"
      [ "${REMOVE_REPO:-0}" = "1" ] && remove_apt_repo || true
    fi
    ;;
  direct|website)
    if [ "$ACTION" = "install" ] || [ "$ACTION" = "reinstall" ]; then
      if [ -z "$URL" ]; then echo "No URL for direct package" >&2; exit 2; fi
      tmp="$CACHE_DIR/${APP}.deb"
      mkdir -p "$CACHE_DIR"
      curl -fL -o "$tmp" "$URL"
      install_deb_file "$tmp"
    elif [ "$ACTION" = "remove" ]; then
      $ELEVATE apt-get remove -y "$APP"
    elif [ "$ACTION" = "purge" ]; then
      $ELEVATE apt-get purge -y "$APP"
    fi
    ;;
  github)
    if [ "$ACTION" = "install" ] || [ "$ACTION" = "reinstall" ]; then
      if [ -z "$URL" ]; then
        if [ -z "$GITHUB_REPO" ]; then echo "No GITHUB_REPO for $APP" >&2; exit 2; fi
        URL=$(github_asset_url "$GITHUB_REPO")
      fi
      if [ -z "$URL" ]; then echo "No .deb asset found for $GITHUB_REPO" >&2; exit 2; fi
      tmp="$CACHE_DIR/${APP}.deb"
      mkdir -p "$CACHE_DIR"
      curl -fL -o "$tmp" "$URL"
      install_deb_file "$tmp"
    elif [ "$ACTION" = "remove" ]; then
      $ELEVATE apt-get remove -y "$APP"
    elif [ "$ACTION" = "purge" ]; then
      $ELEVATE apt-get purge -y "$APP"
    fi
    ;;
  gitlab)
    if [ "$ACTION" = "install" ] || [ "$ACTION" = "reinstall" ]; then
      if [ -z "$URL" ]; then echo "No URL for gitlab package $APP (zyq port shim)" >&2; exit 3; fi
      tmp="$CACHE_DIR/${APP}.deb"
      mkdir -p "$CACHE_DIR"
      curl -fL -o "$tmp" "$URL"
      install_deb_file "$tmp"
    elif [ "$ACTION" = "remove" ]; then
      $ELEVATE apt-get remove -y "$APP"
    elif [ "$ACTION" = "purge" ]; then
      $ELEVATE apt-get purge -y "$APP"
    fi
    ;;
  *)
    echo "Method '$METHOD' not fully supported by zyq port shim for $APP (action=$ACTION)." >&2
    echo "Definition: $DEF_FILE" >&2
    exit 3
    ;;
esac
