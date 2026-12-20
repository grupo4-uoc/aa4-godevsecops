#!/usr/bin/env bash
# Prepara el servidor de Bastionado para el despliegue de AA4.
# Uso (desde la raíz del repo clonado en el servidor):
#   sudo bash deploy/setup-server.sh ~/deployer_ed25519.pub
# Es idempotente: se puede volver a ejecutar (DRP: reconstrucción del servidor).
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "Ejecutar con sudo"; exit 1; }
PUB="${1:-}"
[[ -f "$PUB" ]] || { echo "Uso: sudo bash deploy/setup-server.sh <clave_publica_deployer>"; exit 1; }
grep -qE '^ssh-ed25519 [A-Za-z0-9+/=]+' "$PUB" || { echo "La clave debe ser ed25519 (ssh-keygen -t ed25519)"; exit 1; }
DIR="$(cd "$(dirname "$0")" && pwd)"
REPO="$(dirname "$DIR")"

echo "==> Paquetes necesarios (curl, jq, sudo)"
if command -v apt-get >/dev/null; then
  apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq curl jq sudo >/dev/null
elif command -v dnf >/dev/null; then
  dnf install -y -q curl jq sudo
fi

echo "==> Usuarios: aa4 (ejecuta la app) y deployer (lo usa el pipeline)"
id aa4 &>/dev/null || useradd --system --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin aa4
id deployer &>/dev/null || useradd --create-home --shell /bin/bash deployer
passwd -l deployer >/dev/null   # sin contraseña: solo entra con la clave

echo "==> Clave SSH del pipeline con 'restrict' (sin PTY, túneles ni agent forwarding)"
install -d -m 700 -o deployer -g deployer /home/deployer/.ssh /home/deployer/incoming
echo "restrict $(head -n1 "$PUB")" > /home/deployer/.ssh/authorized_keys
chown deployer:deployer /home/deployer/.ssh/authorized_keys
chmod 600 /home/deployer/.ssh/authorized_keys

echo "==> sudo limitado a /usr/local/sbin/aa4-deploy"
install -m 0755 -o root -g root "$DIR/aa4-deploy" /usr/local/sbin/aa4-deploy
cat > /etc/sudoers.d/aa4-deployer <<'SUDO'
Defaults:deployer !requiretty, env_reset, secure_path="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
deployer ALL=(root) NOPASSWD: /usr/local/sbin/aa4-deploy
SUDO
chmod 440 /etc/sudoers.d/aa4-deployer
visudo -cf /etc/sudoers.d/aa4-deployer >/dev/null

echo "==> Directorios de releases (de root: la app no puede modificarse a sí misma)"
for e in staging production; do
  install -d -m 0755 -o root -g root "/opt/aa4/$e/releases"
  touch "/opt/aa4/$e/history.log"
  chmod 644 "/opt/aa4/$e/history.log"
done

echo "==> Configuración en /etc/aa4"
install -d -m 0755 /etc/aa4
[[ -f /etc/aa4/staging.env ]]    || printf 'AA4_ENV=staging\nAA4_ADDR=127.0.0.1:8081\n' > /etc/aa4/staging.env
[[ -f /etc/aa4/production.env ]] || printf 'AA4_ENV=production\nAA4_ADDR=0.0.0.0:8080\n' > /etc/aa4/production.env
[[ -f /etc/aa4/alert.env ]]      || printf '# URL del webhook de Discord (es un secreto: permisos 600)\nDISCORD_WEBHOOK_URL=\n' > /etc/aa4/alert.env
chmod 644 /etc/aa4/staging.env /etc/aa4/production.env
chmod 600 /etc/aa4/alert.env

echo "==> Servicios systemd (app y watchdog)"
install -m 0644 "$DIR/aa4@.service" /etc/systemd/system/aa4@.service
install -m 0755 "$REPO/monitoring/aa4-watchdog.sh" /usr/local/bin/aa4-watchdog
install -m 0644 "$REPO/monitoring/aa4-watchdog.service" /etc/systemd/system/aa4-watchdog.service
install -m 0644 "$REPO/monitoring/aa4-watchdog.timer" /etc/systemd/system/aa4-watchdog.timer
systemctl daemon-reload
systemctl enable aa4@staging aa4@production >/dev/null 2>&1 || true
systemctl enable --now aa4-watchdog.timer

echo
echo "Instalación terminada. Pendiente:"
SSHD="$(sshd -T 2>/dev/null || true)"
if grep -qiE '^(allowusers|allowgroups) ' <<<"$SSHD"; then
  echo " - sshd usa AllowUsers/AllowGroups: añade 'deployer' y luego: sudo sshd -t && sudo systemctl reload ssh (o sshd)"
  grep -iE '^(allowusers|allowgroups) ' <<<"$SSHD" | sed 's/^/     actual: /'
fi
if command -v ufw >/dev/null && ufw status 2>/dev/null | grep -q 'Status: active'; then
  echo " - Abrir producción en el firewall: sudo ufw allow 8080/tcp"
elif command -v nft >/dev/null && nft list ruleset 2>/dev/null | grep -q 'policy drop'; then
  echo " - nftables con política drop: añade una regla 'tcp dport 8080 accept'"
else
  echo " - Comprueba que el firewall permite 8080/tcp"
fi
echo " - D: pegar el webhook en /etc/aa4/alert.env"
echo " - Probar desde tu PC: ssh -i deployer_ed25519 -p <puerto> deployer@<ip> 'sudo /usr/local/sbin/aa4-deploy status'"
