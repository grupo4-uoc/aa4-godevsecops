#!/usr/bin/env bash
# Provoca fallos para comprobar que el watchdog los detecta y avisa.
# Uso: sudo bash scripts/simular-fallos.sh <escaneo|caida|crash|logs> <staging|production>
set -euo pipefail
PRUEBA="${1:-}"; ENV_="${2:-production}"
[[ "$ENV_" == staging || "$ENV_" == production ]] || { echo "Entorno no válido"; exit 1; }
[[ "$ENV_" == production ]] && PORT=8080 || PORT=8081
UNIT="aa4@$ENV_"

case "$PRUEBA" in
  escaneo)
    echo "Simulando un escaneo: 60 rutas inexistentes contra $ENV_"
    for p in admin wp-login.php .env .git/config phpmyadmin backup.zip; do
      for i in $(seq 1 10); do curl -s -o /dev/null "http://127.0.0.1:$PORT/$p?$i"; done
    done
    echo "Espera 1 minuto: debe llegar un WARNING de 4xx a Discord." ;;
  caida)
    echo "Parando $UNIT"
    systemctl stop "$UNIT"
    echo "Espera 1 minuto: debe llegar un CRITICAL."
    echo "Después: sudo systemctl start $UNIT  (llegará RECOVERED)" ;;
  crash)
    PID=$(systemctl show -p MainPID --value "$UNIT")
    [[ "$PID" -gt 0 ]] || { echo "$UNIT no está en marcha"; exit 1; }
    echo "Matando el proceso $PID con SIGKILL (simula un crash)"
    kill -KILL "$PID"
    echo "systemd lo reinicia solo (Restart=on-failure). Espera 1 minuto: debe llegar el WARNING de reinicio." ;;
  logs)
    echo "== Estado";              systemctl --no-pager status "$UNIT" | head -n 5
    echo "== Errores (1 h)";       journalctl -u "$UNIT" --since "-1h" -o cat | jq -c 'select(.level=="ERROR")' 2>/dev/null | tail -n 10
    echo "== 404 por ruta (1 h)";  journalctl -u "$UNIT" --since "-1h" -o cat | jq -r 'select(.status==404) | .path' 2>/dev/null | sort | uniq -c | sort -rn | head
    echo "== Alertas del watchdog"; journalctl -t aa4-watchdog --since "-1h" --no-pager -o short-iso | tail -n 15
    echo "== Auditoría de despliegues"; journalctl -t aa4-deploy -n 10 --no-pager -o short-iso
    echo "== history.log";         tail -n 10 "/opt/aa4/$ENV_/history.log" ;;
  *) echo "Uso: sudo bash scripts/simular-fallos.sh <escaneo|caida|crash|logs> <staging|production>"; exit 1 ;;
esac
