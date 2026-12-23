# labonsky-bootstrap

## TL;DR

[bootstrap.sh](bootstrap.sh) rebuilds the lab host on Debian 13:

- Installs Git, Codex CLI, Zellij, `btop`, Fastfetch and Micro (default editor).
- Backs up Fish settings, applies CachyOS defaults and switches the login shell to Fish.
- Runs the [fan installer](https://github.com/labonsky/fancontrol-cloud-lab). Sensors work. Fan speed control is unresolved.
- Installs the headless NVIDIA driver and CUDA Toolkit 13.5.
- Runs the [Ethernet installer](https://github.com/labonsky/network-fixes-could-lab). Binds `lan5g` and `lan10g` to permanent MACs and installs the Backports kernel, headers and Realtek firmware for 10 GbE.
- Shortens USB boot timeouts.

**Manual** — Debian, sudo access and Tailscale SSH before the run. Reboots and the Codex sign-in after it.

## Install

- Run in Bash as your regular user. The checksum covers the script, not the packages and tools it downloads.

```bash
sudo apt update && sudo apt install -y curl ca-certificates
```

```bash
(
  set -e
  work=$(mktemp -d)
  trap 'rm -rf "$work"' EXIT
  cd "$work"
  curl -fsSL https://raw.githubusercontent.com/labonsky/labonsky-bootstrap/main/bootstrap.sh -o bootstrap.sh
  echo '320684e03d9ff60e3f07a915e91f1b581d2952aed6e1d25d99a046f5c4eafb81  bootstrap.sh' | sha256sum -c -
  bash bootstrap.sh
)
```

## Verify

- Before closing the original session, open a second one. Expect both editor variables to print `micro`.

```fish
fish --version
zellij --version
codex --version
btop --version
printenv EDITOR VISUAL
```

- Reboot. On a fresh install, rerun the [Ethernet installer](https://github.com/labonsky/network-fixes-could-lab) on the new kernel to name the 10 GbE port, then reboot again.

```fish
ip route show default
ip -br link
nvidia-smi -L
nvcc --version
systemctl is-active coolercontrold
```

- Expect the default route on `lan5g`, both RTX 5090s, CUDA 13.5 and `active`. `lan10g` has no address.
- If the NVIDIA module does not load with Secure Boot on, enroll the DKMS key.

## Start work

```fish
mkdir -p ~/projects
cd ~/projects
git clone https://github.com/labonsky/labonsky-bootstrap.git
git clone https://github.com/labonsky/cloud-lab.git
cd cloud-lab
zellij attach --create lab
```

- Start [Project 1 · OpenStack](https://github.com/labonsky/cloud-lab/blob/main/docs/01-openstack.md).

## Updates and recovery

- Rerun `bootstrap.sh` to update. This can also upgrade the NVIDIA driver and kernel, so stop GPU work first and reboot afterwards.

### Shell and tools

- Keep personal overrides in `config.fish`. Backups and the prior login shell are under `~/.local/state/labonsky-bootstrap/`.
- If a new login fails, run `chsh -s /bin/bash` from the original session.
- `/etc/apt/preferences.d/labonsky-fish.pref` blocks every package except Fish from `download.opensuse.org`.
- `bash bootstrap.sh --fastfetch-only` upgrades older Fastfetch layouts without installing packages. Move `~/.config/fastfetch/config.jsonc` aside first to restore defaults.

### Hardware

- **Ethernet** — if setup fails, stay on the running kernel and follow the [recovery steps](https://github.com/labonsky/network-fixes-could-lab#recovery) before rebooting. The original backup is `/root/interfaces.before-lab-ethernet`.
- **GPU rollback**
  - Find the packages this run added in `/var/log/apt/history.log`. Preview with `sudo apt-get -s remove`, then repeat without `-s`.
  - Remove `cuda-keyring` and `/etc/apt/sources.list.d/labonsky-contrib.list` if unused. Run `sudo apt update`.
- **USB** — port `1-9` still fails. The 500 ms timeout and disabled fallback affect all ports. Slow devices may fail to connect.
- **USB rollback** — run `sudo rm /etc/default/grub.d/99-usb-timeout.cfg`, then `sudo update-grub`. Reboot. A full rerun reapplies both settings.
