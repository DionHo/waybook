# Waybook Copilot Bridge

Lets the Waybook PC companion ask GitHub Copilot (through VS Code's language model API) to
group your work descriptions into topic labels. It listens on `127.0.0.1` only and answers
nobody but the companion, which reads a one-time token from `~/.waybook/vscode-bridge.json`.
The companion shows exactly what it will send before sending it.

Install: VS Code › Extensions › `…` › *Install from VSIX…* › `waybook-copilot-bridge.vsix`
(built by the repository's Companion workflow). VS Code asks once whether the extension may
use Copilot's models.
