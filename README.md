# Bvpn Dashboard & Panel

Bvpn is a self-hosted VPN panel for managing **Xray** (VLESS, VMess, Trojan) and **SSH / SSH-WebSocket** accounts from one unified bilingual (ID/EN) dashboard.

## Quick Install (Ubuntu 22.04/24.04 & Debian 12+)

```bash
curl -fsSL https://raw.githubusercontent.com/Refendy00/Bvpn-Dashboard/main/install.sh -o /tmp/bvpn-install.sh && sudo bash /tmp/bvpn-install.sh
```

### Non-Interactive Install

```bash
curl -fsSL https://raw.githubusercontent.com/Refendy00/Bvpn-Dashboard/main/install.sh -o /tmp/bvpn-install.sh && sudo bash /tmp/bvpn-install.sh \
  --domain panel.yourdomain.com \
  --ssh-domain ssh.yourdomain.com \
  --email admin@yourdomain.com \
  --admin-user admin \
  --non-interactive
```

*(Add `--build-local` to build the Docker image and Go SSH binary locally instead of pulling prebuilt artifacts.)*

## Management CLI (`bvpn`)

```bash
bvpn status                 # Check panel, SSH, Nginx helper, and Nginx status
bvpn up | down | restart    # Start, stop, or restart all services
bvpn logs [panel|ssh|helper|nginx]
bvpn backup                 # Create compressed backup of /var/lib/bvpn
bvpn update                 # Pull latest GHCR image & bvpn-ssh binary
bvpn cli admin create --sudo
bvpn uninstall              # Cleanly remove services & stack
```

## Directory Layout

- **`/opt/bvpn/`** — `docker-compose.yml`, `.env*` (`chmod 600`), `bin/bvpn-ssh`, `nginx-helper/bvpn_nginx_helper.py`
- **`/var/lib/bvpn/`** — persistent data (`db.sqlite3`, `xray_config.json`, `ssh/`, `certs/`, `backups/`, `nginx-helper/`, `telegram.json`)
- **`/usr/local/bin/bvpn`** — host management CLI wrapper
- **`/etc/letsencrypt/`** — Certbot SSL certificates (auto-renewed)

## Architecture

```text
Internet :80/:443
        |
      Nginx + Certbot
        +-- Bvpn Panel (Docker, FastAPI + React) 127.0.0.1:8000
        |     `-- Xray Core (:10000 / :10001 / :10002)
        +-- Bvpn SSH Sidecar (Go) 127.0.0.1:8880 (WS) / :143 (Raw) / UDPGW 7000-7999
        `-- Bvpn Nginx Helper (systemd, hardened) 127.0.0.1:2020
```

## Features

- Unified **Dashboard** with real-time statistics, Xray + SSH user creation, quota limits, expiry, and IP cooldown controls
- **Servers → Monitor**: live VPS telemetry (CPU, RAM, Storage, Speed open-arc dials, ISP/IP, Tunneling health)
- **Servers → Xray Server & SSH Server**: live online sessions, IP cooldown/unblock, inbound & host management, banner editor
- **Network → Domain & SSL**: public domain routing, Certbot SSL issuance/renewal, Node Settings & Nodes Usage trend charts
- **System**: Core Settings (Overview, Xray JSON Config, Live Logs), local Backup & Restore, Telegram Bot alerts

## License & Attribution

Bvpn is distributed under the GNU Affero General Public License v3.0. See [`LICENSE`](LICENSE) and [`NOTICE.md`](NOTICE.md).
