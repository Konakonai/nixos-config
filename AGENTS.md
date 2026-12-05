# Agent Notes

- Do not restart network/proxy (`mihomo`, NetworkManager, Tailscale), session/display (`niri`, Noctalia, SDDM, portal), PipeWire, D-Bus, or PAM/login services. Never reboot or log out autonomously.
- Cross-layer features belong in a single dual-layer module under `modules/{core,services,desktop,user}/`; never manage or overwrite GUI-owned state (`noctalia/settings.toml`, `zed/settings.json`).
- Simple changes go to `main`; risky/runtime changes use `wip/<topic>` and `--ff-only` merge after `rebuild`. Push `main` only; imperative English commit messages.
- Verify with `nix build .#checks.x86_64-linux.{lint,configuration,niri-config} --no-link` (`nix fmt` formats Nix files).
