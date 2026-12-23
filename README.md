# labonsky-bootstrap

## TL;DR

- Configures Debian 13 amd64 for remote work.
- Backs up Fish settings, applies CachyOS defaults and switches your login shell to Fish.
- Installs Git, Codex CLI, Zellij, `btop` and Micro (default editor).
- Shows each network interface separately in Fastfetch.
- Runs the [fan installer](https://github.com/labonsky/fancontrol-cloud-lab) for the X870E AORUS MASTER X3D ICE. Sensors work. Fan speed control is unresolved.

**Only on the hostname matched in [bootstrap.sh](bootstrap.sh)**

- Installs the headless NVIDIA driver and CUDA Toolkit 13.5.
- Binds `lan5g` and `lan10g` to permanent MACs. Installs a Backports kernel if needed for 10 GbE.
- Shortens USB boot timeouts. Reboots remain manual.

## Prepare

- [Install Debian 13](https://www.debian.org/releases/trixie/amd64/ch06s03.en.html) with standard utilities and no desktop. The SSH server is optional with Tailscale SSH.
- Use the hostname matched in [bootstrap.sh](bootstrap.sh) for hardware setup. Create a regular user. Leave the root password empty to give the first user sudo access.
- Enable both LAN ports in UEFI. Keep 5 GbE connected with the default `allow-hotplug` DHCP configuration.
- Confirm KVM console access. Set up [Tailscale SSH](https://tailscale.com/kb/1193/tailscale-ssh) manually.
- Connect with `ssh USER@HOST` using your login and Tailscale hostname. Keep this session open. Check that `sudo whoami` prints `root`.

<details>
<summary>Missing sudo access after setting a root password?</summary>

- Run `su -` and enter the root password. Replace `LOGIN` below with your regular username.

```bash
apt update
apt install -y sudo
usermod -aG sudo LOGIN
exit
```

- Log out, reconnect and retry `sudo whoami`.

</details>

## Install

- Review [bootstrap.sh](bootstrap.sh). Run in Bash as your regular user on the host.
- The checksum covers the script. It downloads packages and tools separately.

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
  echo '0fd4325190d9ac32bf8ccdb9a78b1899bd27e4c2f57877c8cf0fcb73981fee21  bootstrap.sh' | sha256sum -c -
  bash bootstrap.sh
)
```

## Verify

- Open a second SSH session before closing the original. Expect both editor variables to print `micro`.

```fish
fish --version
zellij --version
codex --version
git --version
micro --version
btop --version
printenv EDITOR VISUAL
```

- Reboot manually with the KVM console ready after a successful driver install or when prompted.
- If setup installed a kernel, boot it and rerun the [Ethernet installer](https://github.com/labonsky/network-fixes-could-lab) to name the newly visible 10 GbE port. Reboot again if prompted.
- Check `ip route show default` for `lan5g`. Leave `lan10g` unconfigured.
- Check `nvidia-smi -L` for both RTX 5090s and `nvcc --version` for CUDA 13.5. Secure Boot may require DKMS key enrollment.
- Check [CoolerControl and cctv](https://github.com/labonsky/fancontrol-cloud-lab) for sensor readings.

## Start work

- Clone missing checkouts side by side from Fish.

```fish
mkdir -p ~/projects
for repo in labonsky-bootstrap cloud-lab
    if not test -d ~/projects/$repo
        git clone https://github.com/labonsky/$repo.git ~/projects/$repo
    end
end
cd ~/projects/cloud-lab
zellij attach --create lab
```

- Run `codex` in Zellij and sign in. Use a Nerd Font on the workstation for icons.
- Start [Project 1 · OpenStack](https://github.com/labonsky/cloud-lab/blob/main/docs/01-openstack.md) in Bash.

## Updates and recovery

### Shell and tools

- Rerun to refresh stable Fish and CachyOS defaults. No background updater runs. Debian packages can lag upstream.
- Review `/etc/apt/preferences.d/labonsky-fish.pref` if you use other repositories on `download.opensuse.org`. The pin excludes other packages from that host.
- Codex and Zellij live in `~/.local/bin`. Fish adds admin paths and follows `/usr/local/cuda/bin` when available.
- Keep personal overrides in `config.fish`. Backups and the prior login shell are under `~/.local/state/labonsky-bootstrap/`.
- If a new login fails, restore the recorded shell from your original session. For Bash, run `chsh -s /bin/bash`.
- From this checkout, `bash bootstrap.sh --fastfetch-only` upgrades older layouts without installing packages. Move the generated `~/.config/fastfetch/config.jsonc` aside to restore defaults.

<details>
<summary>Optional admin paths for Bash</summary>

- Run once in Bash as your regular user.

```bash
cat >> ~/.bashrc <<'EOF'
for dir in /usr/local/sbin /usr/sbin; do
    case ":$PATH:" in
        *":$dir:"*) ;;
        *) PATH="$PATH:$dir" ;;
    esac
done
export PATH
unset dir
EOF
source ~/.bashrc
```

</details>

### Hardware

- **Ethernet** — if setup fails, stay on the running kernel. Review [recovery steps](https://github.com/labonsky/network-fixes-could-lab) before rebooting. The original backup is `/root/interfaces.before-lab-ethernet`.
- **GPU** — fresh installs use the current driver. Setup requests only missing packages (`nvidia-driver-cuda`, `nvidia-kernel-open-dkms`, `cuda-toolkit-13-5`) from [NVIDIA](https://docs.nvidia.com/datacenter/tesla/driver-installation-guide/latest/debian.html). It enables Debian contrib and verifies the keyring download when needed.
- **GPU rollback**
  - Check `/var/log/apt/history.log`. Preview `sudo apt-get -s remove` with only the packages added by this run.
  - Review before repeating without `-s`.
  - Remove `cuda-keyring` and `/etc/apt/sources.list.d/labonsky-contrib.list` only if added here and unused. Refresh APT after source changes.
- **USB** — port `1-9` still fails. The 500 ms timeout and disabled fallback affect all ports. Slow devices may fail to connect.
- **USB rollback** — run `sudo rm /etc/default/grub.d/99-usb-timeout.cfg`, then `sudo update-grub`. Reboot after success. A full rerun reapplies both settings.
