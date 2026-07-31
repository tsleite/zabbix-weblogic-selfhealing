# WebLogic Self-Healing with Zabbix

**Automated restart of Oracle WebLogic managed servers, driven by Zabbix triggers on the `OpenSocketsCurrentCount` MBean — with a full audit trail and a ready-to-import Grafana dashboard.**

[![Zabbix](https://img.shields.io/badge/Zabbix-6.0%20LTS-D40000?logo=zabbix&logoColor=white)](https://www.zabbix.com/documentation/6.0/)
[![Oracle WebLogic](https://img.shields.io/badge/Oracle%20WebLogic-11g%2B%20%7C%20WLST-C74634?logo=oracle&logoColor=white)](https://docs.oracle.com/en/middleware/)
[![Grafana](https://img.shields.io/badge/Grafana-9%2B-F46800?logo=grafana&logoColor=white)](https://grafana.com/docs/grafana/latest/)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

A hung WebLogic instance rarely dies loudly. The JVM stays up, the console still shows the server, but the listener stops accepting connections — and users notice before the operations team does. This project turns that failure mode into a **closed monitoring loop**: Zabbix detects the condition, restarts the exact instance affected via WLST, and records every step of the evidence inside Zabbix itself.

Battle-tested in a real corporate portal environment (Oracle WebLogic + WebCenter); everything in this repository is sanitized and generalized for reuse.

## How it works

```mermaid
flowchart LR
    subgraph WLHOST["WebLogic host"]
        CRON["cron */5\nzbx_weblogic_monitor.sh"] -->|WLST t3| ADMIN["AdminServer\n(domain runtime MBeans)"]
        RESTART["zbx_weblogic_restart.sh\n+ restart_instance.py (WLST)"] -->|force shutdown + start| ADMIN
        ADMIN --- I1["WC_Portal"] & I2["WC_Portlet"] & I3["WC_Utilities"]
    end

    CRON -->|"zabbix_sender\ndiscovery + state + sockets"| ZBX["Zabbix Server 6.0\ntrapper items + LLD"]
    ZBX -->|"trigger HIGH:\nsockets <= threshold"| ACT["Zabbix action\nremote command"]
    ACT -->|"system.run\n(instance from event tag)"| RESTART
    RESTART -->|"zabbix_sender\nweblogic.log.restarts (audit)"| ZBX
    ZBX --> GRAF["Grafana dashboard\n(Zabbix plugin)"]
```

1. **Collect (every 5 min).** `scripts/zbx_weblogic_monitor.sh` runs a WLST script against the AdminServer and ships, per managed server: a Low-Level Discovery payload (`weblogic.discovery`), the lifecycle state (`weblogic.state[...]`) and `OpenSocketsCurrentCount` (`weblogic.sockets[...]`) — all as **Zabbix trapper items** via a single `zabbix_sender --input-file` call.
2. **Detect.** The template's trigger prototype fires **HIGH** when an instance reports sockets at/below `{$WEBLOGIC.SOCKETS.MIN}` (default `0`) *while still claiming to be RUNNING* — the hung-listener signature. A second prototype catches instances that leave RUNNING entirely, and `nodata()` watchdogs monitor the integration itself.
3. **Heal.** A Zabbix trigger action executes `scripts/zbx_weblogic_restart.sh <INSTANCE>` on the host (instance name resolved from the event tag). The wrapper serializes executions with `flock`, refuses the AdminServer, and runs `restart_instance.py` under WLST: `shutdown(force=true)` followed by `start()`, both blocking.
4. **Audit.** Every step — start, WLST evidence (`Instancia: WC_Portlet desligada com sucesso` / `iniciada com sucesso`), final result — is sent to the text item `weblogic.log.restarts`. The operator sees the whole story in *Latest data*, and an INFO trigger surfaces restart activity in dashboards.

### Evidence from the original environment (sanitized)

| Step | Screenshot |
|---|---|
| WLST force shutdown + start, trapper confirmations | ![WLST restart](docs/img/wlst_restart_shell.png) |
| Console: `FORCE_SHUTTING_DOWN` | ![Shutdown](docs/img/weblogic_console_shutdown.png) |
| Console: `STARTING` (0 open sockets) | ![Starting](docs/img/weblogic_console_starting.png) |
| Console: `RUNNING` again (sockets recovered) | ![Running](docs/img/weblogic_console_running.png) |
| Zabbix *Latest data*: the audit trail | ![Zabbix trappers](docs/img/zabbix_trapper_messages.png) |

## Repository layout

```
├── scripts/
│   ├── zbx_weblogic_monitor.sh        # cron collector → zabbix_sender
│   ├── zbx_weblogic_restart.sh        # self-healing action (called by Zabbix)
│   └── wlst/
│       ├── monitor_instances.py       # WLST: discovery + state + open sockets
│       └── restart_instance.py        # WLST: force shutdown + start (AdminServer-safe)
├── templates/
│   └── zbx_weblogic_selfhealing_template.yaml   # Zabbix 6.0 template (LLD, triggers, macros)
├── grafana/
│   └── weblogic_selfhealing_dashboard.json      # Grafana dashboard (Zabbix plugin)
├── examples/
│   ├── weblogic.properties.example    # WLST credentials contract (never commit real one)
│   ├── crontab.example
│   └── zabbix_action.md               # step-by-step remote-command action setup
├── .env.example                       # environment contract for both shell scripts
└── docs/img/                          # sanitized evidence + dashboard preview
```

## Installation

### Requirements

* Oracle WebLogic with WLST available (`$WL_HOME/common/bin/wlst.sh`) — tested from 10.3.x onward
* Zabbix **6.0 LTS** (server + agent on the WebLogic host), `zabbix_sender` installed
* Grafana 9+ with the [`alexanderzobnin-zabbix-app`](https://grafana.com/grafana/plugins/alexanderzobnin-zabbix-app/) plugin (optional, for the dashboard)

### 1. Deploy the scripts on the WebLogic host

```bash
sudo mkdir -p /opt/zabbix-weblogic /var/log/zabbix-weblogic
sudo cp -r scripts /opt/zabbix-weblogic/
sudo cp .env.example /opt/zabbix-weblogic/.env
sudo cp examples/weblogic.properties.example /opt/zabbix-weblogic/weblogic.properties
sudo chmod 600 /opt/zabbix-weblogic/.env /opt/zabbix-weblogic/weblogic.properties
```

Edit `.env` (Zabbix server, host name, `WL_HOME`) and `weblogic.properties` (AdminServer URL + a **dedicated service account in the WebLogic Operators group** — it can start/stop servers but not change configuration).

### 2. Import the Zabbix template

*Configuration → Templates → Import* → `templates/zbx_weblogic_selfhealing_template.yaml`, then link **Oracle WebLogic Self-Healing by Zabbix trapper** to the host. The host's *Host name* must match `ZBX_HOSTNAME` exactly (trapper matching is name-based).

### 3. Schedule the collector

```bash
crontab -u zabbix examples/crontab.example
```

Within two cycles the discovery creates the per-instance items and triggers automatically — no manual item creation, ever.

### 4. Create the restart action

Follow [`examples/zabbix_action.md`](examples/zabbix_action.md): allow the exact script via `AllowKey=system.run[...]`, create the trigger action with the remote command `zbx_weblogic_restart.sh {EVENT.TAGS.instance}`, and add a step-2 human escalation.

### 5. Import the Grafana dashboard (optional)

*Dashboards → Import* → `grafana/weblogic_selfhealing_dashboard.json` → select your Zabbix data source.

![Grafana dashboard](docs/img/grafana_dashboard.png)

The dashboard answers the three operational questions in one screen: **is everything RUNNING**, **how are the socket curves trending per instance**, and **what did the self-healing do recently** (restart annotations over the time series + the full audit table).

## Design decisions

**Why trapper + `zabbix_sender` instead of the Java Gateway/JMX?** The collector already needs WLST for the restart path; reusing it for collection keeps a single access mechanism, a single credential, and zero extra Zabbix components. One process ships discovery, states and metrics in one `zabbix_sender` call.

**Why `OpenSocketsCurrentCount`?** It measures the thing users experience: the listener's ability to hold connections. A JVM can be "up" with a dead listener; heap and CPU look normal. Sockets at 0 on a RUNNING instance is the precise, low-noise signature of that failure.

**Why the RUNNING condition on the restart trigger?** Restarting an instance that is intentionally `SHUTDOWN` would fight the operations team. The self-healing only acts on the pathological combination (RUNNING + no sockets); a separate trigger merely *alerts* when an instance is down.

**Why `flock` + AdminServer guard + `AllowKey`?** Remote commands are powerful and dangerous. The design constrains them three ways: only this script can run (`AllowKey`), only one restart at a time (`flock`), and the AdminServer is refused in both the wrapper and the WLST script.

**Why send the audit to a Zabbix item?** The restart itself becomes monitorable data: dashboards count restarts per day, a flapping instance becomes visible as a pattern, and post-incident reviews read the timeline straight from Zabbix history — no ssh, no log hunting.

## Security notes

* Credentials live only in `weblogic.properties` / `.env` (`chmod 600`, gitignored). Consider a secret store (e.g. Vault via Zabbix macros or deploy-time injection) for the password value.
* Use a **least-privilege WebLogic account** (Operators group) and `t3s://` with a proper trust store where available.
* `system.run` on the agent is restricted to the exact wrapper path via `AllowKey`/`DenyKey`.
* Instance names arriving from Zabbix macros are validated against `^[A-Za-z0-9_-]+$` before reaching WLST.

## License

[MIT](LICENSE) — © 2026 Tiago Leite.

## References

* Zabbix 6.0 — trapper items: <https://www.zabbix.com/documentation/6.0/en/manual/config/items/itemtypes/trapper>
* Zabbix 6.0 — Low-Level Discovery: <https://www.zabbix.com/documentation/6.0/en/manual/discovery/low_level_discovery>
* Zabbix 6.0 — remote commands: <https://www.zabbix.com/documentation/6.0/en/manual/config/notifications/action/operation/remote_command>
* `zabbix_sender` manpage: <https://www.zabbix.com/documentation/6.0/en/manpages/zabbix_sender>
* Oracle WLST command reference (`shutdown`, `start`): <https://docs.oracle.com/middleware/1221/wls/WLSTC/reference.htm>
* `ServerRuntimeMBean.OpenSocketsCurrentCount`: <https://docs.oracle.com/middleware/1221/wls/WLMBR/mbeans/ServerRuntimeMBean.html>
* Grafana Zabbix plugin: <https://grafana.com/grafana/plugins/alexanderzobnin-zabbix-app/>
