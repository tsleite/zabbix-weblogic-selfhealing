#!/usr/bin/env bash
#===============================================================================
# zbx_weblogic_monitor.sh — collect WebLogic metrics and ship them to Zabbix
#===============================================================================
# Runs from cron (see examples/crontab.example). Flow:
#
#   1. Executes the WLST collector (monitor_instances.py) against the
#      AdminServer — discovery + state + OpenSocketsCurrentCount per instance.
#   2. Converts the output into a zabbix_sender input file
#      ("<host> <key> <value>" per line) — no shell interpolation of values,
#      which eliminates escaping/injection issues.
#   3. Ships everything in a single zabbix_sender call (trapper items).
#
# Configuration is 100% environment-driven (see .env.example):
#   ZBX_SERVER        Zabbix server/proxy address (trapper port 10051)
#   ZBX_HOSTNAME      Host name as registered in Zabbix frontend
#   WL_HOME           WebLogic home (contains common/bin/wlst.sh)
#   WLS_PROPERTIES    Path to the WLST credentials/properties file
#===============================================================================
set -euo pipefail

ENV_FILE="${ENV_FILE:-/opt/zabbix-weblogic/.env}"
[[ -f "$ENV_FILE" ]] && source "$ENV_FILE"

: "${ZBX_SERVER:?ZBX_SERVER is required}"
: "${ZBX_HOSTNAME:?ZBX_HOSTNAME is required}"
: "${WL_HOME:?WL_HOME is required}"
: "${WLS_PROPERTIES:?WLS_PROPERTIES is required}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WLST_BIN="${WL_HOME}/common/bin/wlst.sh"
SENDER_FILE="$(mktemp /tmp/zbx_weblogic_monitor.XXXXXX)"
trap 'rm -f "$SENDER_FILE"' EXIT

log() { echo "[$(date '+%F %T')] $*"; }

#-- 1. Collect via WLST --------------------------------------------------------
RAW_OUTPUT="$(WLS_PROPERTIES="$WLS_PROPERTIES" "$WLST_BIN" \
              "${SCRIPT_DIR}/wlst/monitor_instances.py" 2>/dev/null)" || {
  log "ERROR: WLST collector failed"
  echo "${ZBX_HOSTNAME} weblogic.collector.status 0" > "$SENDER_FILE"
  zabbix_sender -z "$ZBX_SERVER" --input-file "$SENDER_FILE" >/dev/null || true
  exit 1
}

#-- 2. Build zabbix_sender input file ------------------------------------------
# Keep only "key value" lines produced by the collector (WLST is chatty).
while IFS= read -r line; do
  case "$line" in
    weblogic.discovery\ *|weblogic.state\[*|weblogic.sockets\[*)
      key="${line%% *}"
      value="${line#* }"
      printf '%s %s %s\n' "$ZBX_HOSTNAME" "$key" "$value" >> "$SENDER_FILE"
      ;;
  esac
done <<< "$RAW_OUTPUT"

echo "${ZBX_HOSTNAME} weblogic.collector.status 1" >> "$SENDER_FILE"

#-- 3. Ship to Zabbix ----------------------------------------------------------
zabbix_sender -z "$ZBX_SERVER" --input-file "$SENDER_FILE" >/dev/null
log "OK: $(grep -c '' "$SENDER_FILE") values sent to ${ZBX_SERVER} for host ${ZBX_HOSTNAME}"
