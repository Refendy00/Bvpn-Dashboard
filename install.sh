#!/usr/bin/env bash
# ==============================================================================
# Bvpn Panel & SSH Sidecar Installer
# Repo    : https://github.com/Refendy00/Bvpn-Dashboard
# Layout  : /opt/bvpn (stack, env, binaries) + /var/lib/bvpn (persistent data)
# CLI     : /usr/local/bin/bvpn
# OS      : Ubuntu 22.04/24.04 & Debian 12+ (amd64 / arm64)
# ==============================================================================
set -euo pipefail

REPO="Refendy00/Bvpn-Dashboard"
REPO_URL="https://github.com/${REPO}.git"
RAW_BASE="https://raw.githubusercontent.com/${REPO}/main"
RELEASE_BASE="https://github.com/${REPO}/releases/latest/download"
DOCKERHUB_IMAGE="anjayaheli/bvpn-dashboard:latest"
GHCR_IMAGE="ghcr.io/refendy00/bvpn-dashboard:latest"

APP_DIR="/opt/bvpn"
DATA_DIR="/var/lib/bvpn"

# CLI flags / defaults
PANEL_DOMAIN=""
SSH_DOMAIN=""
CERT_EMAIL=""
ADMIN_USER=""
ADMIN_PASS=""
NON_INTERACTIVE=0
BUILD_LOCAL=0

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m'

info()  { echo -e "${BLUE}[INFO]${NC} $*"; }
ok()    { echo -e "${GREEN}[ OK ]${NC} $*"; }
warn()  { echo -e "${YELLOW}[WARN]${NC} $*"; }
err()   { echo -e "${RED}[ERR ]${NC} $*" >&2; }

usage() {
  cat <<EOF
Bvpn Installer — https://github.com/${REPO}

Penggunaan:
  sudo bash install.sh [opsi]

Opsi:
  --domain <domain>       Domain utama panel (misal: panel.domainkamu.com)
  --ssh-domain <domain>   Domain SSH-WS (default: sama dengan --domain)
  --email <email>         Email untuk sertifikat SSL Let's Encrypt
  --admin-user <user>     Username admin panel (wajib diisi saat install)
  --admin-pass <pass>     Password admin panel (Enter = acak otomatis 16 karakter)
  --build-local           Paksa build Docker & Go lokal di VPS (bukan GHCR)
  --non-interactive       Jalankan tanpa prompt interaktif
  -h, --help              Tampilkan bantuan ini
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --domain)          PANEL_DOMAIN="${2:-}"; shift 2 ;;
    --ssh-domain)      SSH_DOMAIN="${2:-}"; shift 2 ;;
    --email)           CERT_EMAIL="${2:-}"; shift 2 ;;
    --admin-user)      ADMIN_USER="${2:-admin}"; shift 2 ;;
    --admin-pass)      ADMIN_PASS="${2:-}"; shift 2 ;;
    --build-local)     BUILD_LOCAL=1; shift ;;
    --non-interactive) NON_INTERACTIVE=1; shift ;;
    -h|--help)         usage; exit 0 ;;
    *) err "Argumen tidak dikenal: $1"; usage; exit 1 ;;
  esac
done

# ------------------------------------------------------------------------------
# 1. Pre-flight checks
# ------------------------------------------------------------------------------
if [[ "${EUID}" -ne 0 ]]; then
  err "Installer harus dijalankan sebagai root (sudo bash install.sh)."
  exit 1
fi

if [[ ! -f /etc/os-release ]]; then
  err "Sistem operasi tidak didukung (/etc/os-release tidak ditemukan)."
  exit 1
fi
# shellcheck source=/dev/null
source /etc/os-release
case "${ID:-}" in
  ubuntu|debian) ;;
  *)
    err "OS '${ID:-unknown}' belum didukung. Gunakan Ubuntu 22.04/24.04 atau Debian 12+."
    exit 1
    ;;
esac

case "$(uname -m)" in
  x86_64|amd64)  ARCH="amd64" ;;
  aarch64|arm64) ARCH="arm64" ;;
  *) err "Arsitektur CPU tidak didukung: $(uname -m)"; exit 1 ;;
esac

echo -e "${CYAN}${BOLD}"
echo "======================================================"
echo "             Bvpn Panel & SSH Installer               "
echo "    https://github.com/${REPO}    "
echo "======================================================"
echo -e "${NC}"
info "OS terdeteksi: ${PRETTY_NAME:-$ID} (${ARCH})"

# Detect public IPv4
PUBLIC_IP="$(curl -4 -fsSL --max-time 5 https://api.ipify.org 2>/dev/null || curl -4 -fsSL --max-time 5 https://ifconfig.me 2>/dev/null || true)"
[[ -n "${PUBLIC_IP}" ]] && info "IP Publik VPS: ${PUBLIC_IP}"

# ------------------------------------------------------------------------------
# 2. Interactive prompts (if not provided via flags)
# ------------------------------------------------------------------------------
if [[ "${NON_INTERACTIVE}" -eq 0 ]]; then
  if [[ -z "${PANEL_DOMAIN}" ]]; then
    read -r -p "Domain Panel (contoh: panel.domainkamu.com): " PANEL_DOMAIN
  fi
  if [[ -z "${SSH_DOMAIN}" ]]; then
    read -r -p "Domain SSH-WS [Enter = sama dengan ${PANEL_DOMAIN}]: " SSH_DOMAIN
  fi
  if [[ -z "${CERT_EMAIL}" ]]; then
    read -r -p "Email SSL Let's Encrypt (opsional, Enter untuk lewati): " CERT_EMAIL
  fi
  while [[ -z "${ADMIN_USER}" ]]; do
    read -r -p "Buat Username Admin Panel (contoh: bossku, min 3 karakter): " input_admin
    input_admin="$(echo "${input_admin}" | xargs)"
    if [[ "${input_admin}" =~ ^[a-zA-Z0-9_.-]{3,32}$ ]]; then
      ADMIN_USER="${input_admin}"
    else
      warn "Username harus 3-32 karakter (huruf, angka, _, ., -)."
    fi
  done
  if [[ -z "${ADMIN_PASS}" ]]; then
    read -r -s -p "Buat Password Admin (min 6 karakter, Enter = acak otomatis): " input_pass
    echo ""
    if [[ -n "${input_pass}" ]]; then
      if [[ "${#input_pass}" -lt 6 ]]; then
        warn "Password kurang dari 6 karakter — akan dibuatkan password acak yang aman."
      else
        ADMIN_PASS="${input_pass}"
      fi
    fi
  fi
fi

PANEL_DOMAIN="$(echo "${PANEL_DOMAIN}" | tr '[:upper:]' '[:lower:]' | xargs)"
SSH_DOMAIN="$(echo "${SSH_DOMAIN:-$PANEL_DOMAIN}" | tr '[:upper:]' '[:lower:]' | xargs)"
ADMIN_USER="$(echo "${ADMIN_USER}" | xargs)"

if [[ -z "${PANEL_DOMAIN}" ]]; then
  err "Domain panel wajib diisi (gunakan --domain panel.domainkamu.com)."
  exit 1
fi

if [[ -z "${ADMIN_USER}" ]]; then
  err "Username admin wajib diisi (gunakan --admin-user <username>)."
  exit 1
fi

GENERATED_PASS=0
if [[ -z "${ADMIN_PASS}" ]]; then
  ADMIN_PASS="$(openssl rand -base64 16 | tr -dc 'A-Za-z0-9' | head -c 16)"
  GENERATED_PASS=1
fi

# ------------------------------------------------------------------------------
# 3. Check port conflicts (warn only for non-nginx/non-bvpn listeners)
# ------------------------------------------------------------------------------
info "Memeriksa port yang dibutuhkan (80, 443, 143, 8000, 8880)..."
for port in 80 443 143 8000 8880; do
  if ss -tlnp 2>/dev/null | grep -qE ":${port}\b"; then
    proc="$(ss -tlnp 2>/dev/null | grep -E ":${port}\b" | head -n1)"
    if ! echo "${proc}" | grep -qiE "nginx|bvpn|python|docker"; then
      warn "Port ${port} sedang dipakai proses lain: ${proc}"
    fi
  fi
done

# ------------------------------------------------------------------------------
# 4. Auto-create 1GB swap on small VPS (< 1.8 GB RAM & no swap)
# ------------------------------------------------------------------------------
TOTAL_RAM_MB="$(awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo)"
SWAP_MB="$(awk '/SwapTotal/ {print int($2/1024)}' /proc/meminfo)"
if [[ "${TOTAL_RAM_MB}" -lt 1800 && "${SWAP_MB}" -lt 256 ]]; then
  info "RAM VPS ${TOTAL_RAM_MB} MB tanpa swap — membuat swapfile 1 GB agar stabil..."
  if fallocate -l 1G /swapfile 2>/dev/null || dd if=/dev/zero of=/swapfile bs=1M count=1024 status=none; then
    chmod 600 /swapfile
    mkswap /swapfile >/dev/null
    swapon /swapfile
    grep -q '/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
    ok "Swap 1 GB aktif."
  else
    warn "Gagal membuat swapfile (mungkin dibatasi container/OpenVZ), lanjut..."
  fi
fi

# ------------------------------------------------------------------------------
# 5. Install base packages + Docker + Nginx + Certbot
# ------------------------------------------------------------------------------
info "Memasang dependensi sistem (nginx, certbot, curl, openssl, python3)..."
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq \
  ca-certificates curl gnupg lsb-release openssl python3 git \
  nginx certbot python3-certbot-nginx

if ! command -v docker >/dev/null 2>&1; then
  info "Memasang Docker Engine & Docker Compose plugin..."
  curl -fsSL https://get.docker.com | sh
  systemctl enable --now docker
else
  ok "Docker sudah terpasang ($(docker --version | cut -d',' -f1))."
fi

if ! docker compose version >/dev/null 2>&1; then
  apt-get install -y -qq docker-compose-plugin || true
fi

# ------------------------------------------------------------------------------
# 6. Create standard directories (/opt/bvpn & /var/lib/bvpn)
# ------------------------------------------------------------------------------
info "Menyiapkan struktur standar ${APP_DIR} & ${DATA_DIR}..."
install -d -m 0755 \
  "${APP_DIR}" \
  "${APP_DIR}/bin" \
  "${APP_DIR}/nginx-helper" \
  /var/www/certbot \
  /etc/letsencrypt \
  /var/log/letsencrypt

install -d -m 0700 "${DATA_DIR}"
install -d -m 0755 \
  "${DATA_DIR}/ssh" \
  "${DATA_DIR}/certs" \
  "${DATA_DIR}/backups" \
  "${DATA_DIR}/nginx-helper"

# Helper to read existing env key so re-running install.sh preserves secrets
read_env_val() {
  local file="$1" key="$2"
  [[ -f "${file}" ]] || return 0
  grep -E "^${key}=" "${file}" 2>/dev/null | head -n1 | cut -d= -f2- | tr -d '"'\''' || true
}

SSH_SECRET="$(read_env_val "${APP_DIR}/.env" "SSH_SERVICE_SECRET")"
[[ -z "${SSH_SECRET}" ]] && SSH_SECRET="$(openssl rand -hex 32)"

HELPER_SECRET="$(read_env_val "${APP_DIR}/.env" "DOMAIN_NGINX_HELPER_SECRET")"
[[ -z "${HELPER_SECRET}" ]] && HELPER_SECRET="$(openssl rand -hex 32)"

# Write /opt/bvpn/.env (preserve custom entries if re-run, create clean if new)
if [[ ! -f "${APP_DIR}/.env" ]]; then
  cat > "${APP_DIR}/.env" <<EOF
SQLALCHEMY_DATABASE_URL="sqlite:////var/lib/bvpn/db.sqlite3"
UVICORN_HOST="127.0.0.1"
UVICORN_PORT=8000
XRAY_JSON="/var/lib/bvpn/xray_config.json"
XRAY_EXECUTABLE_PATH="/usr/local/bin/xray"
XRAY_ASSETS_PATH="/usr/local/share/xray"
SSH_SERVICE_API_URL="http://127.0.0.1:8881"
SSH_SERVICE_SECRET="${SSH_SECRET}"
DOMAIN_PANEL_DOMAIN="${PANEL_DOMAIN}"
DOMAIN_AUTO_RENEW=true
DOMAIN_NGINX_HELPER_URL="http://127.0.0.1:2020"
DOMAIN_NGINX_HELPER_SECRET="${HELPER_SECRET}"
EOF
  chmod 600 "${APP_DIR}/.env"
  ok "Membuat ${APP_DIR}/.env"
else
  ok "Mempertahankan ${APP_DIR}/.env yang sudah ada."
fi

# Write /opt/bvpn/.env.ssh
cat > "${APP_DIR}/.env.ssh" <<EOF
SSH_WS_LISTEN=127.0.0.1:8880
SSH_TLS_LISTEN=
SSH_RAW_LISTEN=0.0.0.0:143
SSH_INTERNAL_API=127.0.0.1:8881
SSH_DB_PATH=/var/lib/bvpn/db.sqlite3
SSH_HOST_KEY_PATH=/var/lib/bvpn/ssh/ssh_host_ed25519_key
SSH_SERVICE_SECRET=${SSH_SECRET}
EOF
chmod 600 "${APP_DIR}/.env.ssh"

# Write /opt/bvpn/.env.nginx-helper
cat > "${APP_DIR}/.env.nginx-helper" <<EOF
BVPN_NGINX_HELPER_SECRET=${HELPER_SECRET}
BVPN_NGINX_HELPER_PORT=2020
BVPN_NGINX_STATE_FILE=/var/lib/bvpn/nginx-helper/state.json
BVPN_FALLBACK_CERT_DIR=/var/lib/bvpn/certs
EOF
chmod 600 "${APP_DIR}/.env.nginx-helper"

# Default Xray config if missing
if [[ ! -f "${DATA_DIR}/xray_config.json" ]]; then
  cat > "${DATA_DIR}/xray_config.json" <<'EOF'
{
  "log": {
    "loglevel": "warning"
  },
  "routing": {
    "rules": [
      {
        "ip": ["geoip:private"],
        "outboundTag": "BLOCK",
        "type": "field"
      }
    ]
  },
  "inbounds": [
    {
      "tag": "VLESS-WS",
      "listen": "127.0.0.1",
      "port": 10000,
      "protocol": "vless",
      "settings": {
        "clients": [],
        "decryption": "none"
      },
      "streamSettings": {
        "network": "ws",
        "security": "none",
        "wsSettings": {
          "path": "/vless"
        }
      }
    },
    {
      "tag": "VMESS-WS",
      "listen": "127.0.0.1",
      "port": 10001,
      "protocol": "vmess",
      "settings": {
        "clients": []
      },
      "streamSettings": {
        "network": "ws",
        "security": "none",
        "wsSettings": {
          "path": "/vmess"
        }
      }
    },
    {
      "tag": "TROJAN-WS",
      "listen": "127.0.0.1",
      "port": 10002,
      "protocol": "trojan",
      "settings": {
        "clients": []
      },
      "streamSettings": {
        "network": "ws",
        "security": "none",
        "wsSettings": {
          "path": "/trojan"
        }
      }
    }
  ],
  "outbounds": [
    {
      "protocol": "freedom",
      "tag": "DIRECT"
    },
    {
      "protocol": "blackhole",
      "tag": "BLOCK"
    }
  ]
}
EOF
  ok "Membuat konfigurasi awal ${DATA_DIR}/xray_config.json"
fi

# ------------------------------------------------------------------------------
# 7. Download / build bvpn-panel image, bvpn-ssh binary, helper & CLI
# ------------------------------------------------------------------------------
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

PANEL_IMAGE="${DOCKERHUB_IMAGE}"
NEED_LOCAL_CLONE=0

if [[ "${BUILD_LOCAL}" -eq 1 ]]; then
  NEED_LOCAL_CLONE=1
else
  info "Menarik image Docker panel (${DOCKERHUB_IMAGE})..."
  if docker pull "${DOCKERHUB_IMAGE}"; then
    PANEL_IMAGE="${DOCKERHUB_IMAGE}"
    ok "Image Docker Hub berhasil ditarik."
  elif info "Mencoba mirror GHCR (${GHCR_IMAGE})..." && docker pull "${GHCR_IMAGE}"; then
    PANEL_IMAGE="${GHCR_IMAGE}"
    ok "Image GHCR berhasil ditarik."
  else
    warn "Image prebuilt belum tersedia — beralih ke build lokal dari repo."
    NEED_LOCAL_CLONE=1
  fi
fi

SSH_DOWNLOADED=0
if [[ "${BUILD_LOCAL}" -eq 0 ]]; then
  info "Mengunduh binary bvpn-ssh (${ARCH}) dari GitHub Releases..."
  if curl -fsSL "${RELEASE_BASE}/bvpn-ssh-linux-${ARCH}" -o "${TMP_DIR}/bvpn-ssh" \
     && curl -fsSL "${RELEASE_BASE}/SHA256SUMS.txt" -o "${TMP_DIR}/SHA256SUMS.txt"; then
    expected="$(grep "bvpn-ssh-linux-${ARCH}" "${TMP_DIR}/SHA256SUMS.txt" | awk '{print $1}' | head -n1 || true)"
    actual="$(sha256sum "${TMP_DIR}/bvpn-ssh" | awk '{print $1}')"
    if [[ -n "${expected}" && "${expected}" == "${actual}" ]]; then
      install -m 0755 "${TMP_DIR}/bvpn-ssh" "${APP_DIR}/bin/bvpn-ssh"
      SSH_DOWNLOADED=1
      ok "Binary bvpn-ssh terverifikasi (SHA-256 cocok)."
    else
      warn "Checksum bvpn-ssh tidak cocok — akan build lokal."
      NEED_LOCAL_CLONE=1
    fi
  else
    warn "Release binary bvpn-ssh belum tersedia — akan build lokal."
    NEED_LOCAL_CLONE=1
  fi
else
  NEED_LOCAL_CLONE=1
fi

if [[ "${NEED_LOCAL_CLONE}" -eq 1 ]]; then
  info "Mengkloning source repo ${REPO} untuk build lokal..."
  git clone --depth 1 "${REPO_URL}" "${TMP_DIR}/repo"
  if [[ "${BUILD_LOCAL}" -eq 1 ]] || ! docker image inspect "${PANEL_IMAGE}" >/dev/null 2>&1; then
    info "Building Docker image bvpn-panel:latest secara lokal..."
    docker build -t bvpn-panel:latest "${TMP_DIR}/repo"
    PANEL_IMAGE="bvpn-panel:latest"
    ok "Image lokal bvpn-panel:latest selesai di-build."
  fi
  if [[ "${SSH_DOWNLOADED}" -eq 0 ]]; then
    info "Building binary Go bvpn-ssh secara lokal (via Docker golang)..."
    docker run --rm \
      -v "${TMP_DIR}/repo/ssh-server:/src" \
      -w /src \
      golang:1.22-alpine \
      sh -c "CGO_ENABLED=0 GOOS=linux GOARCH=${ARCH} go build -trimpath -ldflags='-s -w' -o /src/bvpn-ssh ."
    install -m 0755 "${TMP_DIR}/repo/ssh-server/bvpn-ssh" "${APP_DIR}/bin/bvpn-ssh"
    ok "Binary bvpn-ssh selesai di-build."
  fi
  install -m 0755 "${TMP_DIR}/repo/nginx-helper/bvpn_nginx_helper.py" "${APP_DIR}/nginx-helper/bvpn_nginx_helper.py"
  install -m 0755 "${TMP_DIR}/repo/scripts/bvpn" /usr/local/bin/bvpn
else
  curl -fsSL "${RAW_BASE}/nginx-helper/bvpn_nginx_helper.py" -o "${APP_DIR}/nginx-helper/bvpn_nginx_helper.py"
  chmod 755 "${APP_DIR}/nginx-helper/bvpn_nginx_helper.py"
  curl -fsSL "${RAW_BASE}/scripts/bvpn" -o /usr/local/bin/bvpn
  chmod 755 /usr/local/bin/bvpn
fi

ln -sf "${APP_DIR}/bin/bvpn-ssh" /usr/local/bin/bvpn-ssh

# Write /opt/bvpn/docker-compose.yml
cat > "${APP_DIR}/docker-compose.yml" <<EOF
services:
  bvpn-panel:
    image: ${PANEL_IMAGE}
    container_name: bvpn-panel
    restart: always
    env_file: ${APP_DIR}/.env
    network_mode: host
    volumes:
      - ${DATA_DIR}:${DATA_DIR}
      - /etc/os-release:/host/etc/os-release:ro
    logging:
      driver: json-file
      options:
        max-size: "10m"
        max-file: "3"
EOF

# ------------------------------------------------------------------------------
# 8. Install systemd services (bvpn-ssh & bvpn-nginx-helper)
# ------------------------------------------------------------------------------
cat > /etc/systemd/system/bvpn-ssh.service <<EOF
[Unit]
Description=Bvpn SSH/SSH-WS service
After=network.target docker.service

[Service]
Type=simple
User=root
EnvironmentFile=${APP_DIR}/.env.ssh
ExecStart=${APP_DIR}/bin/bvpn-ssh
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF

cat > /etc/systemd/system/bvpn-nginx-helper.service <<EOF
[Unit]
Description=Bvpn Domain Manager Nginx/Certbot helper
After=network.target nginx.service
Wants=nginx.service

[Service]
Type=simple
User=root
EnvironmentFile=${APP_DIR}/.env.nginx-helper
ExecStart=/usr/bin/python3 ${APP_DIR}/nginx-helper/bvpn_nginx_helper.py
Restart=on-failure
RestartSec=3
PrivateTmp=true
ProtectHome=true
ProtectSystem=full
ReadWritePaths=/etc/nginx /etc/letsencrypt /var/lib/bvpn/certs /var/lib/bvpn/nginx-helper /var/www/certbot /var/log/letsencrypt

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable --now bvpn-nginx-helper.service

# ------------------------------------------------------------------------------
# 9. Start panel container & SSH service
# ------------------------------------------------------------------------------
info "Menjalankan container bvpn-panel..."
docker compose -f "${APP_DIR}/docker-compose.yml" up -d

# Wait until panel finishes alembic migration & starts listening (up to 30s)
for _ in $(seq 1 15); do
  if curl -fsS http://127.0.0.1:8000/dashboard/ >/dev/null 2>&1; then
    break
  fi
  sleep 2
done
systemctl enable --now bvpn-ssh.service

# Create sudo admin via BVPN_ADMIN_PASSWORD env var (non-interactive)
info "Menyiapkan akun admin panel (${ADMIN_USER})..."
if docker exec -e BVPN_ADMIN_PASSWORD="${ADMIN_PASS}" bvpn-panel   bvpn-cli admin create --sudo --username "${ADMIN_USER}" --telegram-id "" --discord-webhook "" >/dev/null 2>&1; then
  ok "Admin '${ADMIN_USER}' berhasil dibuat."
elif docker exec bvpn-panel bvpn-cli admin list 2>/dev/null | grep -qw "${ADMIN_USER}"; then
  warn "Admin '${ADMIN_USER}' sudah ada — melewati pembuatan admin baru."
  GENERATED_PASS=0
else
  warn "Gagal membuat admin otomatis — buat manual dengan: bvpn cli admin create --sudo --username ${ADMIN_USER}"
  GENERATED_PASS=0
fi

# ------------------------------------------------------------------------------
# 10. SSL Certificate (DNS check -> Certbot or self-signed fallback) + Nginx
# ------------------------------------------------------------------------------
CERT_FULLCHAIN=""
CERT_PRIVKEY=""
SSL_MODE="self-signed"

DNS_IP="$(python3 -c "import socket,sys; print(socket.gethostbyname(sys.argv[1]))" "${PANEL_DOMAIN}" 2>/dev/null || true)"
if [[ -n "${PUBLIC_IP}" && "${DNS_IP}" == "${PUBLIC_IP}" ]]; then
  info "DNS ${PANEL_DOMAIN} cocok dengan IP VPS (${PUBLIC_IP}) — meminta sertifikat Let's Encrypt..."
  # Temporary HTTP-only webroot server for ACME challenge
  cat > /etc/nginx/sites-available/bvpn-managed.conf <<EOF
server {
    listen 80;
    listen [::]:80;
    server_name ${PANEL_DOMAIN} ${SSH_DOMAIN};
    location /.well-known/acme-challenge/ {
        root /var/www/certbot;
    }
    location / {
        return 301 https://\$host\$request_uri;
    }
}
EOF
  ln -sf /etc/nginx/sites-available/bvpn-managed.conf /etc/nginx/sites-enabled/bvpn-managed.conf
  nginx -t && systemctl reload nginx

  EMAIL_ARG="--register-unsafely-without-email"
  [[ -n "${CERT_EMAIL}" ]] && EMAIL_ARG="--email ${CERT_EMAIL}"

  DOMAIN_ARGS="-d ${PANEL_DOMAIN}"
  if [[ "${SSH_DOMAIN}" != "${PANEL_DOMAIN}" ]]; then
    SSH_DNS_IP="$(python3 -c "import socket,sys; print(socket.gethostbyname(sys.argv[1]))" "${SSH_DOMAIN}" 2>/dev/null || true)"
    if [[ "${SSH_DNS_IP}" == "${PUBLIC_IP}" ]]; then
      DOMAIN_ARGS="${DOMAIN_ARGS} -d ${SSH_DOMAIN}"
    fi
  fi

  # shellcheck disable=SC2086
  if certbot certonly --webroot -w /var/www/certbot --non-interactive --agree-tos ${EMAIL_ARG} ${DOMAIN_ARGS}; then
    CERT_FULLCHAIN="/etc/letsencrypt/live/${PANEL_DOMAIN}/fullchain.pem"
    CERT_PRIVKEY="/etc/letsencrypt/live/${PANEL_DOMAIN}/privkey.pem"
    SSL_MODE="letsencrypt"
    ok "Sertifikat Let's Encrypt terbit untuk ${PANEL_DOMAIN}."
  else
    warn "Certbot gagal — menggunakan sertifikat fallback sementara (bisa renew nanti dari menu Domain & SSL)."
  fi
else
  warn "DNS ${PANEL_DOMAIN} (${DNS_IP:-belum diset}) belum mengarah ke IP VPS (${PUBLIC_IP:-?}) — memakai SSL fallback sementara."
fi

if [[ -z "${CERT_FULLCHAIN}" ]]; then
  CERT_FULLCHAIN="${DATA_DIR}/certs/fallback-fullchain.pem"
  CERT_PRIVKEY="${DATA_DIR}/certs/fallback-privkey.pem"
  if [[ ! -f "${CERT_FULLCHAIN}" || ! -f "${CERT_PRIVKEY}" ]]; then
    openssl req -x509 -nodes -newkey rsa:2048 -days 365 \
      -subj "/CN=${PANEL_DOMAIN}" \
      -keyout "${CERT_PRIVKEY}" \
      -out "${CERT_FULLCHAIN}" >/dev/null 2>&1
    chmod 600 "${CERT_PRIVKEY}"
  fi
fi

# Render managed Nginx reverse proxy config
cat > /etc/nginx/sites-available/bvpn-managed.conf <<EOF
server {
    listen 80;
    listen [::]:80;
    server_name ${PANEL_DOMAIN} ${SSH_DOMAIN};

    location /.well-known/acme-challenge/ {
        root /var/www/certbot;
    }

    location /vless {
        proxy_pass http://127.0.0.1:10000;
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
    }

    location /vmess {
        proxy_pass http://127.0.0.1:10001;
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
    }

    location /trojan {
        proxy_pass http://127.0.0.1:10002;
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
    }

    location /ssh {
        proxy_pass http://127.0.0.1:8880;
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_read_timeout 86400s;
    }

    location / {
        return 301 https://\$host\$request_uri;
    }
}

server {
    listen 443 ssl http2;
    listen [::]:443 ssl http2;
    server_name ${PANEL_DOMAIN} ${SSH_DOMAIN};

    ssl_certificate     ${CERT_FULLCHAIN};
    ssl_certificate_key ${CERT_PRIVKEY};
    ssl_protocols       TLSv1.2 TLSv1.3;

    client_max_body_size 128m;

    location /vless {
        proxy_pass http://127.0.0.1:10000;
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
    }

    location /vmess {
        proxy_pass http://127.0.0.1:10001;
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
    }

    location /trojan {
        proxy_pass http://127.0.0.1:10002;
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
    }

    location /ssh {
        proxy_pass http://127.0.0.1:8880;
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_read_timeout 86400s;
    }

    location / {
        proxy_pass http://127.0.0.1:8000;
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
    }
}
EOF

ln -sf /etc/nginx/sites-available/bvpn-managed.conf /etc/nginx/sites-enabled/bvpn-managed.conf
nginx -t && systemctl enable --now nginx && systemctl reload nginx
ok "Nginx aktif & tersinkron."

# ------------------------------------------------------------------------------
# 11. Firewall (UFW — only add rules if UFW is installed & active; keep SSH 22!)
# ------------------------------------------------------------------------------
if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q "Status: active"; then
  info "Membuka port Bvpn di UFW (SSH 22 tetap aman)..."
  ufw allow 22/tcp >/dev/null || true
  ufw allow 80/tcp >/dev/null || true
  ufw allow 443/tcp >/dev/null || true
  ufw allow 143/tcp >/dev/null || true
  ufw allow 7000:7999/udp >/dev/null || true
  ok "Aturan UFW diterapkan."
fi

# ------------------------------------------------------------------------------
# 12. Final Summary
# ------------------------------------------------------------------------------
echo ""
echo -e "${GREEN}${BOLD}======================================================${NC}"
echo -e "${GREEN}${BOLD}            Bvpn Berhasil Diinstal!                   ${NC}"
echo -e "${GREEN}${BOLD}======================================================${NC}"
echo -e "  Dashboard URL  : ${CYAN}https://${PANEL_DOMAIN}/dashboard/${NC}"
echo -e "  SSL Mode       : ${SSL_MODE}"
echo -e "  Admin Username : ${BOLD}${ADMIN_USER}${NC}"
if [[ "${GENERATED_PASS}" -eq 1 ]]; then
  echo -e "  Admin Password : ${YELLOW}${BOLD}${ADMIN_PASS}${NC}  (simpan sekarang!)"
fi
echo -e "  SSH-WS Domain  : ${SSH_DOMAIN} (WS :80/:443 path /ssh, Raw :143)"
echo -e "  Config & Stack : ${APP_DIR}"
echo -e "  Data Persisten : ${DATA_DIR}"
echo ""
echo -e "${BOLD}Perintah cepat:${NC}"
echo "  bvpn status        — cek status semua layanan"
echo "  bvpn logs          — lihat log panel"
echo "  bvpn restart       — restart semua layanan"
echo "  bvpn update        — update ke versi terbaru"
echo "  bvpn backup        — buat backup data"
echo "  bvpn cli --help    — manajemen admin/user via CLI"
if [[ "${SSL_MODE}" != "letsencrypt" ]]; then
  echo ""
  echo -e "${YELLOW}Catatan SSL:${NC} Arahkan DNS A record ${PANEL_DOMAIN} ke ${PUBLIC_IP:-IP VPS},"
  echo "lalu buka menu Jaringan -> Domain & SSL di dashboard untuk menerbitkan Let's Encrypt."
fi
echo -e "${GREEN}${BOLD}======================================================${NC}"
