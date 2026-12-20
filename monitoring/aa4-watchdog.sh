#!/usr/bin/env bash
# aa4-watchdog: se ejecuta cada minuto (aa4-watchdog.timer) y avisa a Discord.
# Señales: servicio caído, /healthz sin responder, reinicios inesperados,
# errores 5xx, ráfagas de 4xx (escaneo o fuerza bruta) y errores en el log.
set -uo pipefail
export PATH=/usr/local/bin:/usr/bin:/bin

STATE="${STATE_DIRECTORY:-/var/lib/aa4-watchdog}"
THRESHOLD_4XX="${THRESHOLD_4XX:-30}"
mkdir -p "$STATE"

notify() { # nivel mensaje
  local msg="[$1] $(hostname -s) · $2"
  logger -t aa4-watchdog -- "$msg"
  echo "$msg"
  if [[ -n "${DISCORD_WEBHOOK_URL:-}" ]]; then
    jq -n --arg c "$msg" '{content:$c}' | curl -sS --max-time 10 -H "Content-Type: application/json" -d @- "$DISCORD_WEBHOOK_URL" >/dev/null || true
  fi
}

# Guarda un valor y devuelve el anterior (vacío la primera vez).
swap() { local f="$STATE/$1" old=""; [[ -f "$f" ]] && old=$(cat "$f"); echo "$2" > "$f"; echo "$old"; }

metric() { awk -v k="$1" '$1==k {print $2}' <<<"$2"; }

check_env() {
  local env="$1" port unit
  [[ "$env" == production ]] && port=8080 || port=8081
  unit="aa4@$env"
  # Si el entorno aún no tiene ninguna versión desplegada, no hay nada que vigilar.
  [[ -e "/opt/aa4/$env/current" ]] || return 0

  # 1) Servicio activo y /healthz respondiendo
  local down=""
  systemctl is-active --quiet "$unit" || down="servicio $(systemctl is-active "$unit")"
  if [[ -z "$down" ]] && ! curl -fsS --max-time 3 "http://127.0.0.1:$port/healthz" >/dev/null 2>&1; then
    down="/healthz no responde"
  fi
  local prev; prev=$(swap "$env.down" "${down:-ok}")
  if [[ -n "$down" && "$prev" != "${down}" ]]; then
    notify CRITICAL "$env caído: $down"
  elif [[ -z "$down" && -n "$prev" && "$prev" != ok ]]; then
    notify RECOVERED "$env vuelve a responder"
  fi

  # 2) Reinicios inesperados (crash con autorreinicio de systemd)
  local nr; nr=$(systemctl show -p NRestarts --value "$unit" 2>/dev/null || echo 0)
  local nr_prev; nr_prev=$(swap "$env.restarts" "$nr")
  if [[ -n "$nr_prev" && "$nr" =~ ^[0-9]+$ && "$nr_prev" =~ ^[0-9]+$ && "$nr" -gt "$nr_prev" ]]; then
    notify WARNING "$env se ha reiniciado $((nr - nr_prev)) vez/veces de forma inesperada (NRestarts=$nr)"
  fi

  [[ -n "$down" ]] && return 0

  # 3) Métricas: 5xx y 4xx por minuto
  local m; m=$(curl -fsS --max-time 3 "http://127.0.0.1:$port/metrics" 2>/dev/null) || return 0
  local c5 c4
  c5=$(metric 'aa4_http_responses_total{code="5xx"}' "$m"); c4=$(metric 'aa4_http_responses_total{code="4xx"}' "$m")
  local p5 p4; p5=$(swap "$env.5xx" "${c5:-0}"); p4=$(swap "$env.4xx" "${c4:-0}")
  # Si el contador ha bajado, la app se ha reiniciado: se toma el valor actual como base.
  if [[ -n "$p5" && "${c5:-0}" -ge "$p5" && $(( ${c5:-0} - p5 )) -gt 0 ]]; then
    notify WARNING "$env: $(( c5 - p5 )) errores 5xx en el último minuto"
  fi
  if [[ -n "$p4" && "${c4:-0}" -ge "$p4" && $(( ${c4:-0} - p4 )) -gt "$THRESHOLD_4XX" ]]; then
    notify WARNING "$env: $(( c4 - p4 )) respuestas 4xx en el último minuto (posible escaneo o fuerza bruta)"
  fi

  # 4) Errores en el log estructurado del último minuto
  local errs
  errs=$(journalctl -u "$unit" --since "-1min" -o cat 2>/dev/null | jq -Rc 'fromjson? | select(.level=="ERROR")' 2>/dev/null | wc -l)
  if [[ "$errs" -gt 0 ]]; then
    notify WARNING "$env: $errs línea(s) con level=ERROR en el último minuto"
  fi
}

check_env production
check_env staging
exit 0
