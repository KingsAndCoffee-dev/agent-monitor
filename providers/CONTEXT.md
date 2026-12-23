# Providers: what Agent Monitor may do

Checked 2026-12-07 by web search.
Many sources are secondary;
open the official page before building a row.

## Rules for every provider
1. Never read, copy, store or send another vendor's sign-in token or cookie.
2. Sign-in happens only in the vendor's own unmodified tool, started by a user click.
3. Usage comes only from that tool's own commands or the files it writes on this
- computer.
4. No private endpoints, no scraping, no rate-limit workarounds, no polling faster than today.
5. Network calls of our own only where the vendor publishes a flow for third-party apps.
6. Curated list only. No user-typed commands.

## Providers
| AI | Verdict | Sign in | Usage | Source |
| --- | --- | --- | --- | --- |
| Claude Code | Allowed with care | `claude auth login` | Local transcripts only | https://code.claude.com/docs/en/legal-and-compliance (third-party apps may not offer claude.ai login or use plan credentials) |
| Antigravity | Allowed with care | `agy` in a terminal | `agy usage --json` | https://antigravity.google/docs/faq/ (no use of its credentials in third-party software) |
| Gemini CLI | Local files only, unverified | its own tool | local session logs | https://github.com/google-gemini/gemini-cli/blob/main/docs/resources/tos-privacy.md |
| Codex | Local files only, unverified | `codex login` | to be confirmed; no official docs found | none official |
| OpenRouter | Supported | OAuth PKCE | credits endpoint, to be confirmed | https://openrouter.ai/docs/oauth |
| Grok | No sign-in | none | usage file or Grok Bot cache (unofficial) | no official permission found |

## Avoiding OS warnings
- Mac: Developer ID signing and notarization (paid Apple Developer Program).
- Windows: a code-signing certificate.
- Azure Artifact Signing takes individuals in the USA and Canada;
- SmartScreen can still warn a new publisher.
  https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/code-signing-options
