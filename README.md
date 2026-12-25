# bootstrap-cloud-lab

## TL;DR

[bootstrap.sh](bootstrap.sh) rebuilds the lab host on Debian 13.

- Installs Git, Codex CLI, Zellij, `btop`, Fastfetch and Micro (default editor).
- Backs up Fish settings, applies CachyOS defaults and switches the login shell to Fish.
- Sets up sensors with [`fancontrol-cloud-lab-setup.sh`](https://github.com/labonsky/fancontrol-cloud-lab/blob/7e53017f94777766aaf57f9d645cdae31d9f9f0f9a3667a04a96407e1216dae5/fancontrol-cloud-lab-setup.sh).
- Shares [CoolerControl with FW13](https://github.com/labonsky/fancontrol-cloud-lab#fw13-browser-access) over Tailscale Serve on TCP `11987`.
- Runs [`nvidia-cloud-lab-setup.sh`](https://github.com/labonsky/nvidia-cloud-lab/blob/e48934018fe166b4a29433e2ce08a4223874a238fa0953e25b8dbb83da7040b0/nvidia-cloud-lab-setup.sh) for the headless NVIDIA driver and CUDA Toolkit 13.5.
- On fresh installs, stages the [CoolerControl snapshot](https://github.com/labonsky/fancontrol-cloud-lab#first-boot-after-cuda-installation) after CUDA. Existing CoolerControl installations are skipped.
- Names `lan5g` and `lan10g` by MAC with [`network-fixes-cloud-lab-setup.sh`](https://github.com/labonsky/network-fixes-cloud-lab/blob/6d97116f40c78065feea6d2c33cf3fe5ed7ccc59d225ca1fd7efe1433cc45c0e/network-fixes-cloud-lab-setup.sh).
- Installs the Backports kernel, matching headers and Realtek firmware for 10 GbE.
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
  echo '9d8622ed713a544ae0bf87fb7272297bb009bf44d3e262373a9e12418241b7d5  bootstrap.sh' | sha256sum -c -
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

- **If prompted to name the port**, fetch the same installer again in Fish. Bootstrap removes its copy.

```fish
begin
    set -l work (mktemp -d)
    and set -l file "$work/network-fixes-cloud-lab-setup.sh"
    and curl -fsSL https://raw.githubusercontent.com/labonsky/network-fixes-cloud-lab/6d97116f40c78065feea6d2c33cf3fe5ed7ccc59d225ca1fd7efe1433cc45c0e/network-fixes-cloud-lab-setup.sh -o "$file"
    and echo "a8a1fbcfe7b00916d4e1ff783a9bc3559334b102b626b5e5733c77fe4fd53f2f  $file" | sha256sum -c -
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

- `lan5g` carries the default route. Leave `lan10g` unconfigured.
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
- **Ethernet** — on failure, stay on the running kernel. [Recovery](https://github.com/labonsky/network-fixes-cloud-lab#recovery) uses `/root/interfaces.before-lab-ethernet`.
- **GPU** — see [Secure Boot and driver recovery](https://github.com/labonsky/nvidia-cloud-lab#recovery).

### Undo USB settings

- Port `1-9` still fails. The 500 ms timeout and disabled fallback can affect slow devices on any port.

```fish
sudo rm /etc/default/grub.d/99-usb-timeout.cfg
and sudo update-grub
```

- Reboot after success. A full rerun reapplies both settings.
