# bootstrap-cloud-lab

## TL;DR

[bootstrap.sh](bootstrap.sh) rebuilds the lab host on Debian 13.

- Installs Git, Codex CLI, Zellij, Fastfetch and Micro (default editor).
- Builds [btop 1.4.8](https://github.com/aristocratos/btop/tree/v1.4.8) with GPU support in `/usr/local/bin`, then removes Debian’s btop package.
- Shows both RTX 5090s in the CPU panel and uses `k10temp/Tctl` with per-core temperatures off. Quit btop before setup so it cannot overwrite these settings on exit.
- Backs up Fish settings, installs the bundled Debian profile based on the CachyOS defaults and switches the login shell to Fish.
- Sets up sensors with [`fancontrol-cloud-lab-setup.sh`](https://github.com/labonsky/fancontrol-cloud-lab/blob/9caa81d25ca4a4a5a92fae9730924b07c56119e634de92b9e837e88af5ef7acf/fancontrol-cloud-lab-setup.sh).
- Shares [CoolerControl with FW13](https://github.com/labonsky/fancontrol-cloud-lab#fw13-browser-access) over Tailscale Serve on TCP `11987`. Restore the saved fan settings manually after a fresh install.
- Installs the [model library](https://github.com/labonsky/models-cloud-lab/blob/1e9bbc8113c787bf7a59b0690647e3c038f043e8/install.sh) on Tailscale Serve over HTTPS `28443`. An empty library works before installing Basalt or downloading models.
- Runs [`nvidia-cloud-lab-setup.sh`](https://github.com/labonsky/nvidia-cloud-lab/blob/425bba1a873fd4f13352dc5a1cfbd4ae0c6266870d764e0b314ab821015040d3/nvidia-cloud-lab-setup.sh) for the headless NVIDIA driver and CUDA Toolkit 13.5.
- Runs [virtualization-cloud-lab](https://github.com/labonsky/virtualization-cloud-lab/tree/a684bca30f5c9e6cd84f5fee0f20aaa53c4163d5bb40a13ae090f3121103eab2) for KVM and libvirt. Creates a passphrase-free guest SSH key only when both key files are absent. Creates no VMs.
- Names `lan5g` and `lan10g` by MAC with [`network-fixes-cloud-lab-setup.sh`](https://github.com/labonsky/network-fixes-cloud-lab/blob/359f7a72abc74c82f62bef0d3e16429a4ec96f6d9e78def531a5861f021a5d23/network-fixes-cloud-lab-setup.sh).
- Installs the Backports kernel, matching headers and Realtek firmware for 10 GbE. Uses DHCP on `bond0` with `lan10g` preferred and `lan5g` on standby.
- Shortens USB boot timeouts.

## Prerequisites

Setup requires Debian 13, sudo access and working [Tailscale SSH](https://labonsky.com/networking/private-access/tailscale). Enable tailnet HTTPS. Leave port `28443` free or keep only the [existing model library route](https://labonsky.com/local-ai/model-library#verify-access) on that port. Disable Funnel there. Keep the keyboard, video and mouse (KVM) console open. Enable both LAN ports in UEFI and connect 5 GbE with the default ifupdown DHCP configuration. Check [network prerequisites](https://github.com/labonsky/network-fixes-cloud-lab#install) before starting.

If an older bootstrap left a [pending cooling restore](https://github.com/labonsky/fancontrol-cloud-lab#coolercontrol-config-backup), resolve it before continuing.

## Install

- Run in Bash as your regular user. The checksum below covers `bootstrap.sh` only.
- If sudo is missing on a fresh install, use `su -` at the console with the root password. Replace `LOGIN` with the regular account in `apt update && apt install -y sudo && adduser LOGIN sudo`. Exit and log in again.

```bash
sudo apt update && sudo apt install -y curl ca-certificates
```

```bash
(
  set -e
  work=$(mktemp -d)
  trap 'rm -rf "$work"' EXIT
  cd "$work"
  curl -fsSL https://raw.githubusercontent.com/labonsky/bootstrap-cloud-lab/main/bootstrap.sh -o bootstrap.sh
  echo 'd9ec4846e12e26758221ab0135c1c08ffb77c0cac498ecf50e67cc7d7c30327c  bootstrap.sh' | sha256sum -c -
  bash bootstrap.sh
)
```

## Check the new login

- Keep SSH open and check a second login.

```fish
fish --version
zellij --version
codex --version
btop --version
printenv EDITOR VISUAL
```

- Expect both editor variables to print `micro`.
- After a successful install, reboot manually.

### Cooling after reboot

- On a fresh install, keep the host idle until both GPUs are detected. [Restore the saved CoolerControl profile](https://github.com/labonsky/fancontrol-cloud-lab#manual-restore-on-labonsky-lab) manually.
- On an existing installation, keep the current settings. Bootstrap leaves any previous restore job untouched.
- Before running workloads, verify the fan curves, AIO, intake and exhaust speeds, CPU temperature and both GPU temperatures.

### Interrupted cooling setup

If an older bootstrap left a pending or interrupted cooling restore, follow the [original recovery and acknowledgement instructions](https://github.com/labonsky/bootstrap-cloud-lab/blob/e39496bc0a4fbcbab780788788594e8a13d3a1d1a76e4e3ae5157b4634667d83/README.md#interrupted-cooling-setup). Rerunning the current bootstrap will not resume the old job.

## Finish active-backup networking

- Keep the KVM console open. Connect both ports to the same untagged LAN without LACP.
- If the 10 GbE driver required a first reboot, rerun only the pinned network installer when prompted. The same block upgrades a single-port installation.

```fish
begin
    set -l work (mktemp -d)
    and set -l file "$work/network-fixes-cloud-lab-setup.sh"
    and curl -fsSL https://raw.githubusercontent.com/labonsky/network-fixes-cloud-lab/359f7a72abc74c82f62bef0d3e16429a4ec96f6d9e78def531a5861f021a5d23/network-fixes-cloud-lab-setup.sh -o "$file"
    and echo "22867943f3494644ec34baff35816e01917e7ca564e03980bb36c2464fdef3fb  $file" | sha256sum -c -
    and sudo bash "$file"
    and rm -f -- "$file"
    and rmdir "$work"
end
```

- Reboot again only if setup succeeds and requests it.

## Verify hardware

```fish
cat /proc/net/bonding/bond0
ip route show default
ip -br address
nvidia-smi -L
nvcc --version
systemctl is-active coolercontrold
systemctl is-active models-cloud-lab
sudo tailscale serve status
```

- Expect the default route on `bond0` and `lan10g` active. [Verify failover and failback](https://github.com/labonsky/network-fixes-cloud-lab#verify) with KVM open.
- Check for two RTX 5090s and CUDA 13.5.
- Expect `coolercontrold` to report `active`.
- Check that TCP `11987` forwards to `127.0.0.1:11987`.
- Expect `models-cloud-lab` to report `active`. Open the tailnet-only HTTPS URL on port `28443` from FW13.

## Start work

```fish
mkdir -p ~/projects
cd ~/projects
git clone https://github.com/labonsky/bootstrap-cloud-lab.git
git clone https://github.com/labonsky/cloud-lab.git
cd cloud-lab
if not set -q ZELLIJ
    zellij attach --create lab
end
```

- The existing FW13 SSH setup reattaches automatically. Bootstrap installs Zellij but does not configure automatic attachment. Run `codex` in Zellij and sign in.
- After reboot, use a fresh Zellij session and, before creating VMs, run `bash host/lab.sh check` from `cloud-lab` to verify libvirt access and guest prerequisites.
- Start [Project 1 · OpenStack](https://github.com/labonsky/cloud-lab/blob/main/docs/01-openstack.md).

## Updates and recovery

- Stop GPU work before rerunning bootstrap. It can upgrade the driver and kernel.
- **Login** — restore Bash with `chsh -s /bin/bash` in the original session.
- **Fish** — bootstrap installs the profile embedded in `bootstrap.sh`. Update the profile there and keep personal overrides in `config.fish`.
- **Backups** — new snapshots and the prior shell go to `~/.local/state/bootstrap-cloud-lab/`. Earlier backups stay in place.
- **APT** — `/etc/apt/preferences.d/labonsky-fish.pref` allows only Fish from `download.opensuse.org`.
- **Fastfetch** — bootstrap creates the network layout only when no configuration exists. Existing files and symlinks stay untouched.
- To restore Fastfetch defaults, move `~/.config/fastfetch/config.jsonc` aside.
- **btop** — to revert, run `sudo apt-get install btop` before removing `/usr/local/bin/btop`. The next full bootstrap restores the source build.
- **Model library** — [install, verify or remove the dashboard](https://labonsky.com/local-ai/model-library) independently of a full bootstrap. If its installer fails, follow the [component recovery notes](https://github.com/labonsky/models-cloud-lab/tree/1e9bbc8113c787bf7a59b0690647e3c038f043e8) before rerunning bootstrap.
- **Ethernet** — on failure, stay on the running kernel. [Recovery](https://github.com/labonsky/network-fixes-cloud-lab#recovery) uses `/root/interfaces.before-bond0` for the uplink switch.
- **GPU** — see [Secure Boot and driver recovery](https://github.com/labonsky/nvidia-cloud-lab#recovery).

### Pinned installers

- Bootstrap pins the lab component installers by commit and SHA-256 and the Codex setup helper by SHA-256. The helper still resolves the Codex release from the vendor, so the CLI version is not pinned.
- A checksum mismatch stops bootstrap before that installer runs. Earlier steps stay in place. Do not bypass the check. Correct the cause and rerun.
- If the Codex helper changed, download it without running it:

```bash
(
  set -e
  work=$(mktemp -d)
  trap 'rm -rf "$work"' EXIT
  curl -fsSL https://chatgpt.com/codex/install.sh -o "$work/codex-install.sh"
  less "$work/codex-install.sh"
  sha256sum "$work/codex-install.sh"
)
```

- Review its download hosts, checksum verification, install paths and use of `CODEX_INSTALL_DIR` and `CODEX_NON_INTERACTIVE`. Only then update `codex_sha256` in `bootstrap.sh` and the `bootstrap.sh` checksum under [Install](#install).

### Undo USB settings

- Port `1-9` still fails. The 500 ms timeout and disabled fallback can affect slow devices on any port.

```fish
sudo rm /etc/default/grub.d/99-usb-timeout.cfg
and sudo update-grub
```

- Reboot after success. A full rerun reapplies both settings.
