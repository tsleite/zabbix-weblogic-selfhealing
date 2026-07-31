# -*- coding: utf-8 -*-
"""
restart_instance.py — WLST self-healing restart for a managed server
====================================================================
Force-stops and starts a single WebLogic managed server, mirroring the
behaviour validated in production:

    Shutting down the server <INSTANCE> with force=true ...
    Instancia: <INSTANCE> desligada com sucesso
    Starting server <INSTANCE> ...
    Instancia: <INSTANCE> iniciada com sucesso

The AdminServer is explicitly protected — the script refuses to restart
it under any circumstance.

Usage (invoked by zbx_weblogic_restart.sh, never manually in prod):
  $WL_HOME/common/bin/wlst.sh restart_instance.py <INSTANCE_NAME>

Exit codes:
  0 = restart completed  |  1 = config/connection error  |  2 = refused/failed

Credentials come from the same properties file used by the collector
(WLS_PROPERTIES environment variable) — nothing sensitive lives here.
"""

import os
import sys


def load_properties(path):
    props = {}
    fh = open(path, "r")
    try:
        for line in fh.readlines():
            line = line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            key, value = line.split("=", 1)
            props[key.strip()] = value.strip()
    finally:
        fh.close()
    return props


if len(sys.argv) < 2:
    print("ERROR: usage: wlst.sh restart_instance.py <INSTANCE_NAME>")
    sys.exit(1)

INSTANCE = sys.argv[1].strip()

# ---- Safety guard: never touch the AdminServer -------------------------------
if INSTANCE.lower() in ("adminserver", "adminserver(admin)"):
    print("REFUSED: restarting the AdminServer is not allowed")
    sys.exit(2)

props_file = os.environ.get("WLS_PROPERTIES", "/opt/zabbix-weblogic/weblogic.properties")
if not os.path.exists(props_file):
    print("ERROR: properties file not found: %s" % props_file)
    sys.exit(1)

props = load_properties(props_file)
ADMIN_URL = props.get("admin.url")
ADMIN_USER = props.get("admin.username")
ADMIN_PASS = props.get("admin.password")

try:
    connect(ADMIN_USER, ADMIN_PASS, ADMIN_URL)
except Exception, e:
    print("ERROR: unable to connect to AdminServer: %s" % e)
    sys.exit(1)

# ---- Validate the target instance exists -------------------------------------
domainRuntime()
known = [s.getName() for s in domainRuntimeService.getServerRuntimes()]
serverConfig()
known += [s.getName() for s in cmo.getServers()]
if INSTANCE not in known:
    print("ERROR: instance '%s' does not exist in this domain" % INSTANCE)
    disconnect()
    sys.exit(2)

# ---- Force shutdown ----------------------------------------------------------
try:
    shutdown(INSTANCE, "Server", force="true", block="true")
    print("Instancia: %s desligada com sucesso" % INSTANCE)
except Exception, e:
    # Instance may already be down (e.g. crashed JVM) — proceed to start.
    print("WARN: shutdown of %s reported: %s" % (INSTANCE, e))

# ---- Start -------------------------------------------------------------------
try:
    start(INSTANCE, "Server", block="true")
    print("Instancia: %s iniciada com sucesso" % INSTANCE)
except Exception, e:
    print("ERROR: start of %s failed: %s" % (INSTANCE, e))
    disconnect()
    sys.exit(2)

disconnect()
exit()
