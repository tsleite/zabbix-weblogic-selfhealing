# -*- coding: utf-8 -*-
"""
monitor_instances.py — WLST collector for Zabbix (discovery + metrics)
=======================================================================
Connects to the WebLogic AdminServer over t3 and, for every managed
server in the domain (AdminServer excluded), collects:

  * Server lifecycle state          -> weblogic.state[<INSTANCE>]
  * OpenSocketsCurrentCount (MBean) -> weblogic.sockets[<INSTANCE>]

It also prints a Zabbix Low-Level Discovery (LLD) JSON payload so the
template can create items/triggers per instance automatically:

  * weblogic.discovery -> {"data":[{"{#INSTANCE}":"WC_Portlet"}, ...]}

Output format: one "<key> <value>" pair per line, consumed by the
zbx_weblogic_monitor.sh wrapper and shipped with zabbix_sender.

Runs under WLST (Jython 2.x):
  $WL_HOME/common/bin/wlst.sh monitor_instances.py

Credentials are NEVER hard-coded: they are read from a Boot Identity
style properties file (see examples/weblogic.properties.example) whose
path comes from the WLS_PROPERTIES environment variable.
"""

import os
import sys


def get_prop(props, key):
    value = props.get(key)
    if value is None or str(value).strip() == "":
        print("ERROR: missing property '%s'" % key)
        sys.exit(1)
    return str(value).strip()


def load_properties(path):
    """Minimal .properties parser (key=value, '#' comments)."""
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


props_file = os.environ.get("WLS_PROPERTIES", "/opt/zabbix-weblogic/weblogic.properties")
if not os.path.exists(props_file):
    print("ERROR: properties file not found: %s" % props_file)
    sys.exit(1)

props = load_properties(props_file)
ADMIN_URL = get_prop(props, "admin.url")        # e.g. t3://weblogic-admin.example.com:9001
ADMIN_USER = get_prop(props, "admin.username")
ADMIN_PASS = get_prop(props, "admin.password")

try:
    connect(ADMIN_USER, ADMIN_PASS, ADMIN_URL)
except Exception, e:
    print("ERROR: unable to connect to AdminServer: %s" % e)
    sys.exit(1)

domainRuntime()

discovery = []
lines = []

servers = domainRuntimeService.getServerRuntimes()
for server in servers:
    name = server.getName()
    if name == "AdminServer":
        continue

    discovery.append('{"{#INSTANCE}":"%s"}' % name)
    lines.append("weblogic.state[%s] %s" % (name, server.getState()))

    try:
        sockets = server.getOpenSocketsCurrentCount()
    except Exception:
        sockets = -1  # instance down: MBean unavailable
    lines.append("weblogic.sockets[%s] %s" % (name, sockets))

print("weblogic.discovery {\"data\":[%s]}" % ",".join(discovery))
for line in lines:
    print(line)

disconnect()
exit()
