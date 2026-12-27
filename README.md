# bootstrap-cloud-lab

## TL;DR

[bootstrap.sh](bootstrap.sh) rebuilds the lab host on Debian 13.

- Installs Git, Codex CLI, Zellij, Fastfetch and Micro (default editor).
- Builds [btop 1.4.8](https://github.com/aristocratos/btop/tree/v1.4.8) with GPU support in `/usr/local/bin`, then removes Debian’s btop package.
- Shows both RTX 5090s in the CPU panel and uses `k10temp/Tctl` with per-core temperatures off. Quit btop before setup so it cannot overwrite these settings on exit.
- Backs up Fish settings, applies CachyOS defaults and switches the login shell to Fish.
- Sets up sensors with [`fancontrol-cloud-lab-setup.sh`](https://github.com/labonsky/fancontrol-cloud-lab/blob/7e53017f94777766aaf57f9d645cdae31d9f9f0f9a3667a04a96407e1216dae5/fancontrol-cloud-lab-setup.sh).
- Shares [CoolerControl with FW13](https://github.com/labonsky/fancontrol-cloud-lab#fw13-browser-access) over Tailscale Serve on TCP `11987`.
- Runs [`nvidia-cloud-lab-setup.sh`](https://github.com/labonsky/nvidia-cloud-lab/blob/8387a6362eaaa641d085da4c8e0a96df858832b6708cb9d34f287fa7d6da0ef8/nvidia-cloud-lab-setup.sh) for the headless NVIDIA driver and CUDA Toolkit 13.5.
- On fresh installs, stages the [CoolerControl snapshot](https://github.com/labonsky/fancontrol-cloud-lab#first-boot-after-cuda-installation) after CUDA. Existing CoolerControl installations are skipped.
- Runs [virtualization-cloud-lab](https://github.com/labonsky/virtualization-cloud-lab/tree/4e443c72d054bd6b23b2862513b6ce2c046173f55503bea357d99eaac6787170) for KVM and libvirt. Creates a passphrase-free guest SSH key only when both key files are absent. Creates no VMs.
- Names `lan5g` and `lan10g` by MAC with [`network-fixes-cloud-lab-setup.sh`](https://github.com/labonsky/network-fixes-cloud-lab/blob/d2aebdb32537a7e9b7d6c1e0a7bfeae72d8df176032ff2605937321569f48401/network-fixes-cloud-lab-setup.sh).
- Installs the Backports kernel, matching headers and Realtek firmware for 10 GbE. Uses DHCP on `bond0` with `lan10g` preferred and `lan5g` on standby.
- Shortens USB boot timeouts.

**Before setup** — Debian 13, sudo access and working [Tailscale SSH](https://labonsky.com/networking/tailscale). Keep KVM open. Enable both LAN ports in UEFI and connect 5 GbE with the default ifupdown DHCP configuration. Check [network prerequisites](https://github.com/labonsky/network-fixes-cloud-lab#install) before starting.

## Install

- Run in Bash as your regular user. The checksum below covers `bootstrap.sh` only.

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
  echo 'e7dbd90b37389b7e83747b9069e4409c2523b0e44a7b014a8fb41605fb02d136  bootstrap.sh' | sha256sum -c -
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
- After a successful install, reboot manually. Leave cooling settings unchanged until then.
- On first boot, the restore job checks IT8696E and both GPU temperatures before starting CoolerControl.
- Check `sudo journalctl -b -u lab-cooling.service` after a fresh install. Verify AIO, intake and exhaust RPM in CoolerControl. For a missed or failed restore, see [recovery](https://github.com/labonsky/fancontrol-cloud-lab#coolercontrol-config-backup).

## Finish active-backup networking

- Keep KVM open. Connect both ports to the same untagged LAN without LACP.
- If the 10 GbE driver required a first reboot, rerun only the pinned network installer when prompted. The same block upgrades a single-port installation.

```fish
begin
    set -l work (mktemp -d)
    and set -l file "$work/network-fixes-cloud-lab-setup.sh"
    and curl -fsSL https://raw.githubusercontent.com/labonsky/network-fixes-cloud-lab/d2aebdb32537a7e9b7d6c1e0a7bfeae72d8df176032ff2605937321569f48401/network-fixes-cloud-lab-setup.sh -o "$file"
    and echo "538199ef4b206769baaab52c77739c663bf733e4e769352cd75237baf792072a  $file" | sha256sum -c -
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
sudo tailscale serve status
```

- Expect the default route on `bond0` and `lan10g` active. [Verify failover and failback](https://github.com/labonsky/network-fixes-cloud-lab#verify) with KVM open.
- Check for two RTX 5090s and CUDA 13.5.
- Expect `coolercontrold` to report `active`.
- Check that TCP `11987` forwards to `127.0.0.1:11987`.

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

- FW13 already reattaches over SSH. Run `codex` in Zellij and sign in.
- After reboot, use a fresh Zellij session and, before creating VMs, run `bash host/lab.sh check` from `cloud-lab` to verify libvirt access and guest prerequisites.
- Start [Project 1 · OpenStack](https://github.com/labonsky/cloud-lab/blob/main/docs/01-openstack.md).

## Updates and recovery

- Stop GPU work before rerunning bootstrap. It can upgrade the driver and kernel.
- **Login** — restore Bash with `chsh -s /bin/bash` in the original session.
- **Fish** — keep overrides in `config.fish`.
- **Backups** — new snapshots and the prior shell go to `~/.local/state/bootstrap-cloud-lab/`. Earlier backups stay in place.
- **APT** — `/etc/apt/preferences.d/labonsky-fish.pref` allows only Fish from `download.opensuse.org`.
- **Fastfetch** — run `bash ~/projects/bootstrap-cloud-lab/bootstrap.sh --fastfetch-only` to upgrade an old layout without installing packages.
- To restore Fastfetch defaults, move `~/.config/fastfetch/config.jsonc` aside.
- **btop** — to revert, run `sudo apt-get install btop` before removing `/usr/local/bin/btop`. The next full bootstrap restores the source build.
- **Ethernet** — on failure, stay on the running kernel. [Recovery](https://github.com/labonsky/network-fixes-cloud-lab#recovery) uses `/root/interfaces.before-bond0` for the uplink switch.
- **GPU** — see [Secure Boot and driver recovery](https://github.com/labonsky/nvidia-cloud-lab#recovery).

### Undo USB settings

- Port `1-9` still fails. The 500 ms timeout and disabled fallback can affect slow devices on any port.

```fish
sudo rm /etc/default/grub.d/99-usb-timeout.cfg
and sudo update-grub
```

- Reboot after success. A full rerun reapplies both settings.
