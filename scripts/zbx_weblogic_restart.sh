#!/usr/bin/env bash
#===============================================================================
# zbx_weblogic_restart.sh — self-healing action fired by the Zabbix server
#===============================================================================
# Called by a Zabbix remote command (Operations step of the trigger action)
# when an instance drops below the OpenSocketsCurrentCount threshold or
# leaves the RUNNING state:
#
#   zbx_weblogic_restart.sh <INSTANCE_NAME>
#
# Flow:
#   1. Refuses AdminServer (defence in depth: the WLST script refuses too).
#   2. Serializes executions with flock — two triggers firing at once will
#      never run two concurrent WLST restarts against the same domain.
#   3. Runs restart_instance.py (force shutdown + start, block until done).
#   4. Sends every relevant line as a trapper message to the item
#      weblogic.log.restarts — the audit trail seen in Latest data.
#
# Same .env contract as the collector (see .env.example).
#===============================================================================
set -euo pipefail

ENV_FILE="${ENV_FILE:-/opt/zabbix-weblogic/.env}"
[[ -f "$ENV_FILE" ]] && source "$ENV_FILE"

: "${ZBX_SERVER:?ZBX_SERVER is required}"
: "${ZBX_HOSTNAME:?ZBX_HOSTNAME is required}"
: "${WL_HOME:?WL_HOME is required}"
: "${WLS_PROPERTIES:?WLS_PROPERTIES is required}"

INSTANCE="${1:?usage: zbx_weblogic_restart.sh <INSTANCE_NAME>}"

# Allow only safe instance names (letters, digits, _ , -) — hard stop on
# anything that smells like injection coming from a macro.
if [[ ! "$INSTANCE" =~ ^[A-Za-z0-9_-]+$ ]]; then
  echo "REFUSED: invalid instance name '${INSTANCE}'" >&2
  exit 2
fi
if [[ "${INSTANCE,,}" == "adminserver" ]]; then
  echo "REFUSED: AdminServer restart is not allowed" >&2
  exit 2
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WLST_BIN="${WL_HOME}/common/bin/wlst.sh"
LOCK_FILE="/var/lock/zbx_weblogic_restart.lock"
SENDER_FILE="$(mktemp /tmp/zbx_weblogic_restart.XXXXXX)"
trap 'rm -f "$SENDER_FILE"' EXIT

send_trap() {  # send_trap "<message>"
  printf '%s weblogic.log.restarts "%s"\n' "$ZBX_HOSTNAME" "$1" > "$SENDER_FILE"
  zabbix_sender -z "$ZBX_SERVER" --input-file "$SENDER_FILE" >/dev/null || true
}

#-- Serialize: one restart at a time per host ----------------------------------
exec 9>"$LOCK_FILE"
if ! flock -n 9; then
  send_trap "Restart de ${INSTANCE} ignorado: outro restart em andamento"
  exit 0
fi

send_trap "Restart automatico da instancia ${INSTANCE} iniciado pelo Zabbix"

#-- Run the WLST restart, streaming its evidence to Zabbix ---------------------
RC=0
WLS_OUTPUT="$(WLS_PROPERTIES="$WLS_PROPERTIES" "$WLST_BIN" \
              "${SCRIPT_DIR}/wlst/restart_instance.py" "$INSTANCE" 2>&1)" || RC=$?

while IFS= read -r line; do
  case "$line" in
    Instancia:*|ERROR:*|WARN:*|REFUSED:*)
      send_trap "$line"
      ;;
  esac
done <<< "$WLS_OUTPUT"

if [[ $RC -eq 0 ]]; then
  send_trap "Restart da instancia ${INSTANCE} concluido com sucesso"
else
  send_trap "Restart da instancia ${INSTANCE} FALHOU (rc=${RC}) - intervencao manual necessaria"
fi
exit "$RC"
