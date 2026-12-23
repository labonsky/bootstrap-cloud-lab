# labonsky-bootstrap

## TL;DR

[bootstrap.sh](bootstrap.sh) rebuilds the lab host on Debian 13:

- Installs Git, Codex CLI, Zellij, `btop`, Fastfetch and Micro (default editor).
- Backs up Fish settings, applies CachyOS defaults and switches the login shell to Fish.
- Runs [`fancontrol-cloud-lab-setup.sh`](https://github.com/labonsky/fancontrol-cloud-lab/blob/db262cb83875e210bb1f5ddaccba18d76204613034deb89131b0e354255eb6c0/fancontrol-cloud-lab-setup.sh). Sensors work. Fan speed control is unresolved.
- Runs [`nvidia-cloud-lab-setup.sh`](https://github.com/labonsky/nvidia-cloud-lab/blob/dba3ea8c578332c40500b1e2a5276ad375153da51e52a491105ebb4c294318b0/nvidia-cloud-lab-setup.sh) for the headless NVIDIA driver and CUDA Toolkit 13.5.
- Runs [`network-fixes-could-lab-setup.sh`](https://github.com/labonsky/network-fixes-could-lab/blob/cb5ee0c890a108ddd860e4b3ea3886c73c175e755fe7e8339abc6dbbfd9d450f/network-fixes-could-lab-setup.sh). Binds `lan5g` and `lan10g` to permanent MACs and installs the Backports kernel, headers and Realtek firmware for 10 GbE.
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
  echo '20e4ca96e9e0ad66b9ba54d7242f6ba83fb4f44d3ae3048b0503a4527c791ae9  bootstrap.sh' | sha256sum -c -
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

- Reboot. On a fresh install, rerun [`network-fixes-could-lab-setup.sh`](https://github.com/labonsky/network-fixes-could-lab/blob/cb5ee0c890a108ddd860e4b3ea3886c73c175e755fe7e8339abc6dbbfd9d450f/README.md#install) on the new kernel to name the 10 GbE port, then reboot again.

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
- **GPU** — see [driver and CUDA recovery](https://github.com/labonsky/nvidia-cloud-lab/blob/dba3ea8c578332c40500b1e2a5276ad375153da51e52a491105ebb4c294318b0/README.md#recovery).
- **USB** — port `1-9` still fails. The 500 ms timeout and disabled fallback affect all ports. Slow devices may fail to connect.
- **USB rollback** — run `sudo rm /etc/default/grub.d/99-usb-timeout.cfg`, then `sudo update-grub`. Reboot. A full rerun reapplies both settings.
