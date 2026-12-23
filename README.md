# labonsky-bootstrap

## TL;DR

Bootstrap prepares a Debian 13 amd64 host for remote work.

- Backs up your Fish settings, applies CachyOS defaults and makes Fish your login shell.
- Installs Git, Codex CLI, Zellij and `btop`, and sets Micro as your default editor.
- Configures Fastfetch to show each network interface on its own row.
- Installs CoolerControl, `cctv` and the IT87 sensor driver. Fan speed control still needs troubleshooting.

On `labonsky-lab`, it also does the following.

- Installs the headless NVIDIA driver and CUDA Toolkit 13.5, and adds CUDA to the Fish path.
- Names the Ethernet ports `lan5g` and `lan10g` by MAC address and installs a Backports kernel if needed for 10 GbE.
- Shortens USB timeouts to reduce boot delays.

Set up Tailscale SSH and confirm KVM console access before running bootstrap. Your SSH session stays open. Reboot manually when prompted.

## 1. Install Debian

For a fresh headless install, use these settings in the [Debian installer](https://www.debian.org/releases/trixie/amd64/ch06s03.en.html).

| Setting | Choice |
| --- | --- |
| Hostname | `labonsky-lab` |
| Root password | Leave empty so Debian disables root password login and gives the first user sudo access |
| First user | `labonsky` with a password of your own |
| Desktop environment | Deselect for a headless host |
| Standard system utilities | Select |
| SSH server | Optional when using Tailscale SSH |

Use your own hostname and username throughout if they differ.

## 2. Check sudo and connect

Log in as `labonsky` and run `sudo whoami`. If it prints `root`, skip the recovery steps.

### Only if sudo is missing or access is denied

If you set a root password during installation, run `su -` and enter that password. At the root prompt, run

```bash
apt update
apt install -y sudo
usermod -aG sudo labonsky
exit
```

Log out of the regular account and log back in so the new group applies. Check `sudo whoami` again. Adding `sbin` to `PATH` alone cannot grant sudo access.

### Connect over Tailscale

Install and enable [Tailscale SSH](https://tailscale.com/kb/1193/tailscale-ssh) manually on the host. From your workstation, open a session and keep it open until you verify a second login.

```bash
ssh labonsky@labonsky-lab
```

## 3. Run the installer without Git

In Bash on the host, run the following as **your regular user**. The installer calls `sudo` when needed and refuses to run as root. No project folder or Git installation is required yet.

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
  echo 'eedad31cd4a9136da23a402e6cb16022b5c8edf5f5777028c4a4f9c191b2686c  bootstrap.sh' | sha256sum -c -
  bash bootstrap.sh
)
```

The checksum covers [bootstrap.sh](bootstrap.sh). Review it before running. The installer downloads current packages and tools separately. It changes your login shell to Fish without restarting the current shell or rebooting the host.

### Fan control

This bootstrap targets labonsky-lab. It verifies and runs the [fan setup script](https://github.com/labonsky/fancontrol-cloud-lab/blob/0b0d2afe94863c85da6dd8f7a9a0fc00ee745896b29faf6f444b427ce14f3942/setup.sh) for the X870E AORUS MASTER X3D ICE. See [fancontrol-cloud-lab](https://github.com/labonsky/fancontrol-cloud-lab) for first login.

### NVIDIA and CUDA on labonsky-lab

After fan setup supplies DKMS and kernel headers, bootstrap installs missing packages from [NVIDIA’s Debian 13 repository](https://docs.nvidia.com/datacenter/tesla/driver-installation-guide/latest/debian.html). It checks for `nvidia-driver-cuda`, `nvidia-kernel-open-dkms` and `cuda-toolkit-13-5`. It enables Debian contrib and verifies the NVIDIA keyring download when needed. Fresh installs use the repository’s current driver. If all three packages are installed, this step only checks the compiler. New Fish sessions use `/usr/local/cuda/bin` when available.

After a fresh driver install, finish bootstrap and reboot manually with KVM available. In a new Fish login, run `nvidia-smi -L` to check for both RTX 5090s and `nvcc --version` to check the compiler. If Secure Boot is enabled, you may need to enroll the DKMS signing key at the console.

To undo this step, check `/var/log/apt/history.log` and preview removal with `sudo apt-get -s remove` followed by only the packages added on this run. Review the plan before repeating without `-s`. Remove `cuda-keyring` and `/etc/apt/sources.list.d/labonsky-contrib.list` only if added here and no longer needed. Refresh APT after changing sources.

### Fastfetch network display

The Fish greeting and standalone `fastfetch` command show one row per interface. `NIC 1` shows lan5g, `NIC 2` shows lan10g and `VPN` shows tailscale0. Setup also includes other non-loopback interfaces it finds. Link state and IPv4 addresses refresh each time Fastfetch runs. Disconnected ports stay visible.

Run `bash bootstrap.sh --fastfetch-only` as your regular user to upgrade earlier network layouts without installing packages or touching networking. This uses the existing Fastfetch, iproute2 and Python installation. It preserves unrelated personal configs. To restore Fastfetch defaults, move the generated `~/.config/fastfetch/config.jsonc` aside (under `$XDG_CONFIG_HOME` if set).

### Onboard Ethernet

On `labonsky-lab`, bootstrap verifies the [network installer](https://github.com/labonsky/network-fixes-could-lab/blob/e8dd4a0864030be62b11202edef5977ff4af487cc1b12a3d8fc66a099bd3c6aa/setup.sh) and runs it with sudo. Enable both onboard LAN controllers in UEFI and keep 5 GbE connected. Use the existing Debian allow-hotplug DHCP configuration on the RTL8126.

After reboot, `lan5g` keeps DHCP. The installer names the RTL8127 `lan10g` and leaves it unconfigured. If the running driver lacks RTL8127 support, it installs a Debian Backports kernel, headers and Realtek firmware. After booting the new kernel, rerun the linked network installer with `sudo bash setup.sh` from its checkout to bind the newly visible MAC. Reboot again when prompted. The original interface configuration is saved in `/root/interfaces.before-lab-ethernet`. A kernel installation failure leaves the staged interface names in place. Resolve the error before restarting. Check a second SSH login first. Reboot manually with KVM available only after successful staging. Follow the [verification and recovery instructions](https://github.com/labonsky/network-fixes-could-lab/blob/e8dd4a0864030be62b11202edef5977ff4af487cc1b12a3d8fc66a099bd3c6aa/README.md).

### USB boot delay

Only on `labonsky-lab`, bootstrap writes `/etc/default/grub.d/99-usb-timeout.cfg` and runs `update-grub`. The next normal boot uses `usbcore.initial_descriptor_timeout=500` and `usbcore.use_both_schemes=0`. These shorten the wait for USB port `1-9` on this machine. The port still fails to enumerate. Both settings apply to all USB devices, so slow peripherals or devices that need the fallback may fail to connect.

To restore the defaults, run `sudo rm /etc/default/grub.d/99-usb-timeout.cfg` followed by `sudo update-grub`, then reboot when ready. A full bootstrap run reapplies the settings.

## 4. Open a new SSH session and start work

Reconnect from your workstation with `ssh labonsky@labonsky-lab`. In the new Fish session, verify the tools.

```fish
fish --version
zellij --version
codex --version
git --version
micro --version
btop --version
printenv EDITOR VISUAL
```

Create the workspace manually. These commands use explicit destinations so the two repositories sit side by side, even if you start inside another checkout. Existing directories are skipped.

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

Inside Zellij, run `codex` and complete the sign-in prompt. Start with [Project 1](https://github.com/labonsky/cloud-lab/blob/main/docs/01-openstack.md). You already have the checkout, so skip its clone command. Select a Nerd Font on your workstation for directory icons.

## Optional Bash PATH

The installer configures Fish. If you also use Bash and need admin tools on its path, run this once as `labonsky` in Bash.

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

## Updating

Run the installer again to refresh Fish and the CachyOS configuration. Each run selects the stable Fish release channel using upstream metadata, refreshes APT and installs its newest eligible Fish package. APT can lag upstream. The script reports this and checks the minimum version required by Autopair. If a new channel lacks a Debian 13 repository, setup stops.

The installer fetches the latest default branch of CachyOS Fish on each run. It records the resolved commit for troubleshooting, checks Debian compatibility and validates Fish syntax. Changes upstream can affect your login shell. There is no background updater or fetch on login.

## Changes and recovery

- Installs Debian command-line utilities and adds the signed stable Fish APT source for the latest upstream major release. The APT preference deprioritizes other packages from download.opensuse.org, so review it if you already use that host for other software.
- Installs Codex and Zellij in ~/.local/bin. Checks Zellij against the GitHub release digest.
- Installs `btop` from Debian. Run `btop` to monitor system resources and processes.
- Installs Micro from Debian and sets `EDITOR` and `VISUAL` to `micro` in new Fish sessions. Both lines from `printenv` should read `micro`. To use another editor, override these variables in your personal `config.fish`.
- Adds `/usr/local/sbin` and `/usr/sbin` to your Fish `PATH` for both interactive and noninteractive sessions. Commands that need root still require `sudo`.
- Uses [CachyOS Fish](https://github.com/CachyOS/cachyos-fish-config) with Debian package aliases, Pure, Fisher, Autopair, eza and Fastfetch. Omits desktop notifications and Arch-specific maintenance helpers.
- Backs up Fish settings under ~/.local/state/labonsky-bootstrap/ and records your previous login shell. Personal config.fish is retained. The login shell switches only after the Fish checks pass.
- If a new login misbehaves, use the original session to restore the previous shell shown in the installer output. For a standard Bash account run `chsh -s /bin/bash`. Inspect the saved backup before restoring any custom Fish settings.
