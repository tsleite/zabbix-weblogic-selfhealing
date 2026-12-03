# Security Policy

## Reporting a vulnerability

Found a vulnerability in zabbix-weblogic-selfhealing? Please use GitHub **private vulnerability reporting**: [Report a vulnerability](https://github.com/tsleite/zabbix-weblogic-selfhealing/security/advisories/new). Alternatively, email **tsleite26@proton.me** with the subject "Security zabbix-weblogic-selfhealing".

- **Do not open a public issue** with details before a fix is available.
- Include your Zabbix version, steps to reproduce and the impact you observed.
- Do not include tokens, passwords, hostnames or any real data. Use test data.

You will get a first response within 7 days. Fixes are published in this repository, and reporters are credited if they wish.

## Supported versions

Only the latest version on the `main` branch receives fixes.

## Secure usage

- Keep credentials only in `weblogic.properties` / `.env` with `chmod 600`; both are gitignored. Prefer a secret store or deploy-time injection.
- Use a **least-privilege WebLogic account** (Operators group) and `t3s://` with a proper trust store where available.
- The restart action never targets the AdminServer; keep those safeguards if you adapt the scripts.
- Redact hostnames, IPs and domain names from any screenshot you share.
