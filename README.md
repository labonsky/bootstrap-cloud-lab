# bootstrap-cloud-lab

## TL;DR

[bootstrap.sh](bootstrap.sh) rebuilds the lab host on Debian 13.

- Installs Git, Codex CLI, Zellij, `btop`, Fastfetch and Micro (default editor).
- Backs up Fish settings, applies CachyOS defaults and switches the login shell to Fish.
- Sets up sensors with [`fancontrol-cloud-lab-setup.sh`](https://github.com/labonsky/fancontrol-cloud-lab/blob/7e53017f94777766aaf57f9d645cdae31d9f9f0f9a3667a04a96407e1216dae5/fancontrol-cloud-lab-setup.sh).
- Shares [CoolerControl with FW13](https://github.com/labonsky/fancontrol-cloud-lab#fw13-browser-access) over Tailscale Serve on TCP `11987`.
- Runs [`nvidia-cloud-lab-setup.sh`](https://github.com/labonsky/nvidia-cloud-lab/blob/8387a6362eaaa641d085da4c8e0a96df858832b6708cb9d34f287fa7d6da0ef8/nvidia-cloud-lab-setup.sh) for the headless NVIDIA driver and CUDA Toolkit 13.5.
- On fresh installs, stages the [CoolerControl snapshot](https://github.com/labonsky/fancontrol-cloud-lab#first-boot-after-cuda-installation) after CUDA. Existing CoolerControl installations are skipped.
- Names `lan5g` and `lan10g` by MAC with [`network-fixes-cloud-lab-setup.sh`](https://github.com/labonsky/network-fixes-cloud-lab/blob/bb702c38ad5e2a7075ab30fde7bc99dd68752d8620245bb3fb8b3d13496257ec/network-fixes-cloud-lab-setup.sh).
- Installs the Backports kernel, matching headers and Realtek firmware for 10 GbE. Stages DHCP on `lan10g` only when it negotiates 10000 Mb/s.
- Shortens USB boot timeouts.

**Before setup** — Debian 13, sudo access and Tailscale SSH.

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
  echo '4d9dec17bf7a5cc08270f56ebe4fc3643d0987108da9d36effc7577d98806a10  bootstrap.sh' | sha256sum -c -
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

## Finish 10 GbE setup

- Keep KVM open and 5 GbE connected until the new route works. The 10 GbE network must provide DHCP and a gateway.
- If still using `lan5g` after reboot, connect 10 GbE and run `sudo ip link set dev lan10g up`. Wait for `cat /sys/class/net/lan10g/speed` to show `10000`.
- Rerun just the pinned network installer in Fish to stage the switch.

```fish
begin
    set -l work (mktemp -d)
    and set -l file "$work/network-fixes-cloud-lab-setup.sh"
    and curl -fsSL https://raw.githubusercontent.com/labonsky/network-fixes-cloud-lab/bb702c38ad5e2a7075ab30fde7bc99dd68752d8620245bb3fb8b3d13496257ec/network-fixes-cloud-lab-setup.sh -o "$file"
    and echo "da7525051e2afbddb30139259db41ecf87bbb41afd77b75e2a6ae76ad17f8dd3  $file" | sha256sum -c -
    and sudo bash "$file"
    and rm -f -- "$file"
    and rmdir "$work"
end
```

- Reboot again only if setup succeeds and requests it.

## Verify hardware

```fish
ip route show default
ip -br address
nvidia-smi -L
nvcc --version
systemctl is-active coolercontrold
sudo tailscale serve status
```

- After migration, expect the default route on `lan10g` and no DHCP lease on `lan5g`. Verify SSH from FW13 before unplugging 5 GbE.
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
zellij attach --create lab
```

- Run `codex` in Zellij and sign in.
- Start [Project 1 · OpenStack](https://github.com/labonsky/cloud-lab/blob/main/docs/01-openstack.md).

## Updates and recovery

- Stop GPU work before rerunning bootstrap. It can upgrade the driver and kernel.
- **Login** — restore Bash with `chsh -s /bin/bash` in the original session.
- **Fish** — keep overrides in `config.fish`.
- **Backups** — new snapshots and the prior shell go to `~/.local/state/bootstrap-cloud-lab/`. Earlier backups stay in place.
- **APT** — `/etc/apt/preferences.d/labonsky-fish.pref` allows only Fish from `download.opensuse.org`.
- **Fastfetch** — run `bash ~/projects/bootstrap-cloud-lab/bootstrap.sh --fastfetch-only` to upgrade an old layout without installing packages.
- To restore Fastfetch defaults, move `~/.config/fastfetch/config.jsonc` aside.
- **Ethernet** — on failure, stay on the running kernel. [Recovery](https://github.com/labonsky/network-fixes-cloud-lab#recovery) uses `/root/interfaces.before-lan10g` for the uplink switch.
- **GPU** — see [Secure Boot and driver recovery](https://github.com/labonsky/nvidia-cloud-lab#recovery).

### Undo USB settings

- Port `1-9` still fails. The 500 ms timeout and disabled fallback can affect slow devices on any port.

```fish
sudo rm /etc/default/grub.d/99-usb-timeout.cfg
and sudo update-grub
```

- Reboot after success. A full rerun reapplies both settings.
