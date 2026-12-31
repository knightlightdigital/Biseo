# Security Policy

## Reporting a Vulnerability

If you discover a security vulnerability in Biseo, please **do not** open a public GitHub issue.

Instead, report it privately using one of the following channels:

- **GitHub Private Vulnerability Reporting:** Use the **Security → Advisories → Report a vulnerability** tab in this repository.
- **Email:** [david@knightlight.digital](mailto:david@knightlight.digital)

Please include a clear description of the issue, steps to reproduce, and any relevant impact details. Reports are handled on a best-effort basis, as Biseo is currently alpha software without an SLA.

## Scope & Credential Hygiene

- Never commit API keys, signing certificates (`.p12`, `.cer`), or personal vault data to pull requests.
- Biseo stores user AI provider API keys locally in an owner-only (`0600`) file at `~/Library/Application Support/Biseo/credentials.json` (never inside Markdown vault directories).
