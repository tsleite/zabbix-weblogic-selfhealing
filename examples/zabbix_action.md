# Zabbix action — automated restart (remote command)

The self-healing step is a standard Zabbix **trigger action** with a remote
command operation. Nothing custom runs inside the Zabbix server besides the
wrapper shipped in this repository.

## 1. Allow remote commands on the WebLogic host's agent

`/etc/zabbix/zabbix_agentd.conf` (agent) or `zabbix_agent2.conf`:

```ini
# Modern agents (>= 5.0)
AllowKey=system.run[/opt/zabbix-weblogic/scripts/zbx_weblogic_restart.sh *]
DenyKey=system.run[*]
```

Restart the agent afterwards. Restricting `system.run` to this exact script —
instead of allowing everything — keeps the attack surface minimal.

## 2. Create the action

**Configuration → Actions → Trigger actions → Create action**

* **Name:** `WebLogic — self-healing restart`
* **Conditions:**
  * Trigger name contains `open sockets at/below threshold`
  * (optional) Host group = your WebLogic host group

**Operations → Add:**

* **Operation type:** Remote command
* **Execute on:** Zabbix agent
* **Command:**

```bash
/opt/zabbix-weblogic/scripts/zbx_weblogic_restart.sh {EVENT.TAGS.instance}
```

The trigger prototypes in the template tag every event with
`instance = {#INSTANCE}`, so `{EVENT.TAGS.instance}` always resolves to the
exact managed server that crossed the threshold.

* **Steps:** 1 → 1 (single execution; the script serializes itself with `flock`)

**Recovery operations (recommended):** notify your on-call media type so the
team knows an automated restart resolved the problem.

## 3. Escalation pattern used in production

1. **Step 1 (immediate):** remote command — the restart itself.
2. **Step 2 (after 10 min, if still in problem):** notify on-call. If the
   restart did not bring the instance back, a human takes over — the
   `weblogic.log.restarts` item already contains the WLST output they need.
