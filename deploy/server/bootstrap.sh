#!/usr/bin/env bash
# Prepares a fresh Oracle Cloud VM (Ubuntu 22.04/24.04, or Oracle Linux 8/9)
# for the cricket stack. Safe to run again.
#   sudo bash bootstrap.sh
# Does: OS updates and automatic security updates, Docker + compose plugin,
# swap, time zone, the host firewall (80, 443, 1935, 8189; SSH stays open),
# fail2ban for SSH, and SSH password logins off.
# The Oracle VCN security list must also allow these ports: see README.md.
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "Run as root: sudo bash $0" >&2; exit 1; }

TZ_NAME=${TZ_NAME:-Asia/Karachi}
SWAP_GB=${SWAP_GB:-4}
# tcp and udp ports the world may reach (SSH 22 is never touched).
TCP_PORTS=(80 443 1935 8189)
UDP_PORTS=(443 8189)
. /etc/os-release
echo "== $PRETTY_NAME, $(uname -m)"

if command -v apt-get >/dev/null; then
  export DEBIAN_FRONTEND=noninteractive
  # On first boot, cloud-init and unattended-upgrades may still hold the
  # dpkg lock: wait for it instead of failing.
  apt() { apt-get -y -o DPkg::Lock::Timeout=900 -o Dpkg::Options::=--force-confold "$@"; }
  apt update
  apt upgrade
  apt install ca-certificates curl git jq gnupg unattended-upgrades fail2ban \
    iptables-persistent netfilter-persistent htop rsync rclone
  dpkg-reconfigure -f noninteractive unattended-upgrades
  if ! command -v docker >/dev/null; then
    install -m 0755 -d /etc/apt/keyrings
    curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
    chmod a+r /etc/apt/keyrings/docker.asc
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu $VERSION_CODENAME stable" \
      > /etc/apt/sources.list.d/docker.list
    apt update
    apt install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
  fi
elif command -v dnf >/dev/null; then
  dnf -y update
  dnf -y install oracle-epel-release-el"${VERSION_ID%%.*}" || dnf -y install epel-release || true
  dnf -y install ca-certificates curl git jq fail2ban dnf-automatic htop rsync rclone firewalld
  systemctl enable --now dnf-automatic-install.timer firewalld
  if ! command -v docker >/dev/null; then
    dnf -y install dnf-plugins-core
    dnf config-manager --add-repo https://download.docker.com/linux/rhel/docker-ce.repo
    dnf -y install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
  fi
else
  echo "Unsupported OS: use Ubuntu 22.04/24.04 or Oracle Linux 8/9" >&2; exit 1
fi

# Docker: small log files by default, start on boot.
mkdir -p /etc/docker
[ -f /etc/docker/daemon.json ] || cat > /etc/docker/daemon.json <<'JSON'
{ "log-driver": "json-file", "log-opts": { "max-size": "10m", "max-file": "3" }, "live-restore": true }
JSON
systemctl enable --now docker
systemctl restart docker
docker network inspect global-proxy >/dev/null 2>&1 || docker network create global-proxy
# Let the login user run docker without sudo.
login_user=${LOGIN_USER:-${SUDO_USER:-}}
if [ -n "$login_user" ] && [ "$login_user" != root ]; then usermod -aG docker "$login_user"; fi

# Time zone (cron and backup times follow it; Postgres stores UTC).
timedatectl set-timezone "$TZ_NAME" || true

# Swap, so a video encoder spike can't get the database killed.
if ! swapon --show | grep -q /swapfile; then
  fallocate -l "${SWAP_GB}G" /swapfile || dd if=/dev/zero of=/swapfile bs=1M count=$((SWAP_GB*1024))
  chmod 600 /swapfile && mkswap /swapfile && swapon /swapfile
  grep -q '^/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
fi
sysctl -q -w vm.swappiness=10
echo 'vm.swappiness=10' > /etc/sysctl.d/90-cricket.conf
# Bigger UDP buffers for WebRTC video.
cat >> /etc/sysctl.d/90-cricket.conf <<'SYSCTL'
net.core.rmem_max=7500000
net.core.wmem_max=7500000
SYSCTL
sysctl -q --system

# Host firewall. Oracle's Ubuntu image ships iptables rules that REJECT
# everything but SSH; add our ports just above that REJECT, live and in
# /etc/iptables/rules.v4 so they survive a reboot. Oracle Linux: firewalld.
if command -v firewall-cmd >/dev/null && systemctl is-active -q firewalld; then
  for p in "${TCP_PORTS[@]}"; do firewall-cmd -q --permanent --add-port="$p/tcp"; done
  for p in "${UDP_PORTS[@]}"; do firewall-cmd -q --permanent --add-port="$p/udp"; done
  firewall-cmd -q --reload
else
  rules=/etc/iptables/rules.v4
  add_rule() { # proto port
    local spec=(-p "$1" -m state --state NEW -m "$1" --dport "$2" -j ACCEPT)
    if ! iptables -C INPUT "${spec[@]}" 2>/dev/null; then
      local pos
      pos=$(iptables -L INPUT --line-numbers -n | awk '$2=="REJECT"{print $1; exit}')
      if [ -n "$pos" ]; then iptables -I INPUT "$pos" "${spec[@]}"; else iptables -A INPUT "${spec[@]}"; fi
    fi
    if [ -f "$rules" ]; then
      local line="-A INPUT ${spec[*]}"
      if ! grep -qxF -- "$line" "$rules"; then
        if grep -q '^-A INPUT -j REJECT' "$rules"; then
          sed -i "0,/^-A INPUT -j REJECT/s//$(printf '%s' "$line" | sed 's/[\/&]/\\&/g')\n&/" "$rules"
        else
          sed -i "/^COMMIT/i $line" "$rules"   # first COMMIT is the filter table
        fi
      fi
    fi
  }
  for p in "${TCP_PORTS[@]}"; do add_rule tcp "$p"; done
  for p in "${UDP_PORTS[@]}"; do add_rule udp "$p"; done
  [ -f "$rules" ] || netfilter-persistent save
fi

# SSH: keys only, and fail2ban.
if grep -qE '^#?PasswordAuthentication yes' /etc/ssh/sshd_config 2>/dev/null; then
  sed -i 's/^#\?PasswordAuthentication yes/PasswordAuthentication no/' /etc/ssh/sshd_config
  systemctl reload ssh 2>/dev/null || systemctl reload sshd
fi
cat > /etc/fail2ban/jail.d/sshd.local <<'F2B'
[sshd]
enabled = true
maxretry = 5
bantime = 1h
F2B
[ -f /var/log/auth.log ] || echo -e "[sshd]\nbackend = systemd" >> /etc/fail2ban/jail.d/sshd.local
systemctl enable --now fail2ban
systemctl restart fail2ban

echo "== Done. Docker $(docker --version | cut -d' ' -f3 | tr -d ,), compose $(docker compose version --short)"
echo "Log out and back in once so '$login_user' can use docker without sudo."
