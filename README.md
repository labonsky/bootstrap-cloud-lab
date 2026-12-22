# labonsky-bootstrap

Debian 13 remote bootstrap for quick deployment.

Set up a fresh amd64 Debian 13 login after Tailscale SSH already works. The script leaves Tailscale, SSH and network settings alone. No automatic reboot or Zellij launch.

## Run over SSH

Use your regular sudo-enabled account. Keep this connection open until you verify a second login. Install curl and ca-certificates first if missing.

```bash
curl -fsSL https://raw.githubusercontent.com/labonsky/labonsky-bootstrap/main/bootstrap.sh -o bootstrap.sh &&
echo '8a3be4a93cabb874191da31953537bc1b91a4ee2ee44d3e532fe04de177102af  bootstrap.sh' | sha256sum -c - &&
bash bootstrap.sh
```

The checksum covers the script. It fetches current upstream packages, the OpenAI Codex installer, Zellij, Fisher and plugins during setup. Review the script before running it.

## Updating

Run the installer again to refresh Fish and the CachyOS configuration. Each run selects the stable Fish release channel using upstream metadata, refreshes APT and installs its newest eligible Fish package. APT can lag upstream. The script reports this and checks the minimum version required by Autopair. If a new channel lacks a Debian 13 repository, setup stops.

The installer fetches the latest default branch of CachyOS Fish on each run. It records the resolved commit for troubleshooting, checks Debian compatibility and validates Fish syntax. Changes upstream can affect your login shell. There is no background updater or fetch on login.

## Open another SSH session

```fish
fish --version
zellij attach --create lab
```

Inside Zellij, run `codex` and complete the prompted sign-in. Select a Nerd Font in your client terminal for directory icons.

## Changes and recovery

- Installs Debian command-line utilities and adds the signed stable Fish APT source for the latest upstream major release. The APT preference deprioritizes other packages from download.opensuse.org, so review it if you already use that host for other software.
- Installs Codex and Zellij in ~/.local/bin. Checks Zellij against the GitHub release digest.
- Adds `/usr/local/sbin` and `/usr/sbin` to your Fish `PATH` for both interactive and noninteractive sessions. Commands that need root still require `sudo`.
- Uses [CachyOS Fish](https://github.com/CachyOS/cachyos-fish-config) with Debian package aliases, Pure, Fisher, Autopair, eza and Fastfetch. Omits desktop notifications and Arch-specific maintenance helpers.
- Backs up Fish settings under ~/.local/state/labonsky-bootstrap/ and records your previous login shell. Personal config.fish is retained. The login shell switches only after the Fish checks pass.
- If a new login misbehaves, use the original session to restore the previous shell shown in the installer output. For a standard Bash account run `chsh -s /bin/bash`. Inspect the saved backup before restoring any custom Fish settings.
