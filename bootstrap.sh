#!/usr/bin/env bash
# Debian 13 amd64, after Tailscale SSH is connected. Run as your normal sudo user.
# Targets one machine, labonsky-lab. Reboot manually after a successful run.

# 01. Stop on errors, including failed pipeline stages.
set -Eeuo pipefail
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
step() { printf '\n== %s ==\n' "$*"; }

# 02. Check the release and account before making changes.
(( EUID != 0 )) || die 'Run bash bootstrap.sh as your normal sudo-enabled user.'
# Separate Fastfetch modules keep the logo and keys aligned on each line.
configure_fastfetch() {
    python3 - "${XDG_CONFIG_HOME:-$HOME/.config}/fastfetch/config.jsonc" <<'PYFETCH'
import json
import shlex
import subprocess
import sys
from tempfile import NamedTemporaryFile
from pathlib import Path

labels = {"lan5g": "NIC 1", "lan10g": "NIC 2", "bond0": "Bond", "tailscale0": "VPN"}

def interface_row(name):
    command = "ip -br address show dev " + shlex.quote(name) + """ 2>/dev/null | awk '{
        state = ($2 == "UNKNOWN" ? "" : $2)
        for (i = 3; i <= NF; i++) if ($i ~ /^[0-9]+[.]/) state = state (state ? " " : "") $i
        print $1, (state ? state : "UNKNOWN")
    }'"""
    return {"type": "command", "key": labels.get(name, "Interface"), "text": command}

path = Path(sys.argv[1])
if path.is_symlink():
    sys.exit(0)
if path.exists():
    # Upgrade previous bootstrap layout. Leave personal JSONC alone.
    try:
        config = json.loads(path.read_text())
    except ValueError:
        sys.exit(0)
    modules = config.get("modules", [])
    for index, item in enumerate(modules):
        if (isinstance(item, dict) and item.get("key") == "Network"
                and item.get("text", "").startswith("ip -br address | awk '$1 != \"lo\" {")
                and 'sep = " | "' in item["text"]):
            break
    else:
        # Move the name into the value only for rows created by earlier installers.
        changed = False
        for item in modules:
            if not isinstance(item, dict) or item.get("type") != "command":
                continue
            key = item.get("key", "")
            if key.startswith(("Network (", "NIC (")) and key.endswith(")"):
                name = key.split("(", 1)[1][:-1]
                prefix = "ip -br address show dev " + shlex.quote(name) + " 2>/dev/null | awk "
                if item.get("text", "").startswith(prefix):
                    item.update(interface_row(name))
                    changed = True
        if interface_row("lan10g") in modules and interface_row("bond0") not in modules:
            modules.insert(modules.index(interface_row("lan10g")) + 1, interface_row("bond0"))
            changed = True
        if not changed:
            sys.exit(0)
        index = None
else:
    config = json.loads(subprocess.check_output(["fastfetch", "--gen-config", "-"]))
    modules = config["modules"]
    index = next((i for i, m in enumerate(modules)
                  if (m if isinstance(m, str) else m["type"]).lower() == "localip"), len(modules))

if index is not None:
    # Reserve both lab NIC numbers even before the first reboot.
    names = list(labels)
    names += sorted(p.name for p in Path("/sys/class/net").iterdir()
                    if p.name != "lo" and p.name not in labels)
    modules[index:index + 1] = [interface_row(name) for name in names]
path.parent.mkdir(parents=True, exist_ok=True)
with NamedTemporaryFile("w", dir=path.parent, delete=False) as output:
    json.dump(config, output, indent=2)
    output.write("\n")
Path(output.name).replace(path)
PYFETCH
}

if [[ ${1:-} == --fastfetch-only ]]; then
    configure_fastfetch
    exit 0
fi

source /etc/os-release
[[ ${VERSION_CODENAME:-} == trixie ]] || die 'Expected Debian 13 (trixie).'
user=$(id -un)
[[ $HOME == "$(getent passwd "$user" | cut -d: -f6)" ]] || die 'HOME does not match the login user.'
sudo -v

# 03. Stage downloads in a temporary directory.
# An error stops the script. It does not undo packages already installed.
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
trap 'printf "Stopped at line %s. Correct the error and rerun.\n" "$LINENO" >&2' ERR
bin="$HOME/.local/bin"
cfg="${XDG_CONFIG_HOME:-$HOME/.config}/fish"
mkdir -p "$bin"
export PATH="$bin:$PATH"
get() { curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' --retry 3 --connect-timeout 15 --max-time 300 --output "$2" "$1"; }

# 04. Install Debian tools and configure Fastfetch.
step 'Install Debian packages'
sudo apt-get update
sudo apt-get install -y --no-install-recommends ca-certificates curl git python3 tar gzip xz-utils unzip \
    gpg micro bat eza iproute2 fastfetch build-essential fzf tealdeer hwinfo wget bsdextrautils man-db procps ncurses-term passwd
# Debian supplies bat as batcat. Give the Fish manual pager the command name it expects.
if ! command -v bat >/dev/null; then
    [[ -x /usr/bin/batcat ]] || die 'batcat was not installed.'
    ln -s /usr/bin/batcat "$bin/bat"
fi

configure_fastfetch

step 'Build btop 1.4.8 with NVIDIA monitoring'
git clone --quiet --depth 1 --branch v1.4.8 https://github.com/aristocratos/btop.git "$work/btop"
make -C "$work/btop" -j8 GPU_SUPPORT=true
"$work/btop/bin/btop" --version | grep -qw 'GPU_SUPPORT=true' || die 'btop lacks GPU support.'
sudo install -m 0755 "$work/btop/bin/btop" /usr/local/bin/btop
if dpkg-query -W -f='${db:Status-Status}' btop 2>/dev/null | grep -qx installed; then
    sudo apt-get remove -y btop
fi

# Keep unrelated preferences. Debian's 1.3.2 only displayed one GPU summary.
btop_conf="${XDG_CONFIG_HOME:-$HOME/.config}/btop/btop.conf"
mkdir -p "$(dirname "$btop_conf")"
if [[ -f "$btop_conf" ]]; then
    sed -Ei '/^[[:space:]]*(cpu_sensor|check_temp|show_coretemp|show_gpu_info|cpu_graph_lower|shown_boxes)[[:space:]]*=/d' "$btop_conf"
    if [[ -n $(tail -c 1 "$btop_conf") ]]; then printf '\n' >> "$btop_conf"; fi
fi
cat >> "$btop_conf" <<'BTOP'
cpu_sensor = "k10temp/Tctl"
check_temp = True
show_coretemp = False
show_gpu_info = "On"
cpu_graph_lower = "Auto"
shown_boxes = "cpu mem net proc"
BTOP

# 05. Discover the stable Fish channel on every run so upgrades need no version edit.
step 'Select the latest stable Fish release channel for Debian 13'
get https://api.github.com/repos/fish-shell/fish-shell/releases/latest "$work/fish-release.json"
fish_release=$(python3 - "$work/fish-release.json" <<'PYFISH'
import json, re, sys
with open(sys.argv[1]) as f:
    tag = json.load(f)['tag_name'].removeprefix('v')
if not re.fullmatch(r'[0-9]+[.][0-9]+[.][0-9]+', tag):
    raise SystemExit('Unexpected Fish release tag. No APT sources changed.')
print(tag)
PYFISH
)
fish_major=${fish_release%%.*}
fish_repo="https://download.opensuse.org/repositories/shells:/fish:/release:/${fish_major}/Debian_13"
echo "Latest upstream Fish release: $fish_release"
get "$fish_repo/Release.key" "$work/fish.asc"
gpg --batch --dearmor --output "$work/fish.gpg" "$work/fish.asc"
sudo install -d -m 0755 /etc/apt/keyrings
sudo install -m 0644 "$work/fish.gpg" /etc/apt/keyrings/fish-stable.gpg
printf 'deb [arch=amd64 signed-by=/etc/apt/keyrings/fish-stable.gpg] %s/ /\n' "$fish_repo" > "$work/fish.list"
# Let Fish compete by version. Exclude other packages from this host.
# This pin also affects other repositories on download.opensuse.org.
cat > "$work/fish.pref" <<'PINS'
Package: fish
Pin: origin "download.opensuse.org"
Pin-Priority: 500

Package: *
Pin: origin "download.opensuse.org"
Pin-Priority: -1
PINS
sudo install -m 0644 "$work/fish.pref" /etc/apt/preferences.d/labonsky-fish.pref
sudo install -m 0644 "$work/fish.list" /etc/apt/sources.list.d/labonsky-fish.list

# 06. Require a successful metadata refresh before installing or upgrading Fish.
sudo apt-get -o APT::Update::Error-Mode=any update
sudo apt-get install -y fish
# Autopair needs Fish 4.1 or newer. An upstream release can precede its Debian build.
installed=$(dpkg-query -W -f='${Version}' fish)
dpkg --compare-versions "$installed" ge 4.1 || die 'Fish 4.1+ is required. Check apt-cache policy fish.'
if dpkg --compare-versions "$installed" lt "$fish_release"; then
    echo "The latest available APT candidate ($installed) trails upstream ($fish_release). Rerun after packaging." >&2
fi
/usr/bin/fish --version
[[ $(command -v fish) == /usr/bin/fish ]] || die 'A different Fish binary shadows /usr/bin/fish. Check PATH.'

# 07. Install Codex for the login user. Sign in separately.
step 'Install Codex CLI under the login account'
# Pin the reviewed setup helper. It still resolves the Codex release itself.
codex_sha256=a1b306ce2341477eb7d1394055936020e2e1e2889ef02381b2265b57b37b991d
get https://chatgpt.com/codex/install.sh "$work/codex.sh"
printf '%s  %s\n' "$codex_sha256" "$work/codex.sh" | sha256sum --check -
CODEX_INSTALL_DIR="$bin" CODEX_NON_INTERACTIVE=true sh "$work/codex.sh"
"$bin/codex" --version

# 08. Verify the Zellij release before replacing the binary.
step 'Install the stable Zellij Linux release and verify its GitHub asset digest'
get https://api.github.com/repos/zellij-org/zellij/releases/latest "$work/release.json"
python3 - "$work/release.json" >"$work/asset" <<'PY'
import json, re, sys
name = 'zellij-x86_64-unknown-linux-musl.tar.gz'
with open(sys.argv[1]) as f:
    release = json.load(f)
asset = next((a for a in release['assets'] if a['name'] == name), None)
if not asset or not re.fullmatch('sha256:[0-9a-f]{64}',asset.get('digest') or ''):
    raise SystemExit('Missing Zellij asset or GitHub SHA-256 digest. Installation stopped.')
url = asset['browser_download_url']
if not url.startswith('https://github.com/zellij-org/zellij/releases/download/'):
    raise SystemExit('Unexpected Zellij release URL.')
print(url, asset['digest'][7:])
PY
read -r url digest <"$work/asset"
get "$url" "$work/zellij.tar.gz"
(cd "$work"; printf '%s  zellij.tar.gz\n' "$digest" | sha256sum --check -)
# Extract only the binary. Releases may store it as zellij or ./zellij.
tar -xOzf "$work/zellij.tar.gz" --wildcards --no-wildcards-match-slash 'zellij' >"$work/zellij" ||
    tar -xOzf "$work/zellij.tar.gz" ./zellij >"$work/zellij"
[[ -s $work/zellij ]] || die 'Empty Zellij binary.'
# Test a temporary executable in the destination directory before replacing the old one.
install -m 0755 "$work/zellij" "$bin/.zellij-lab-new"
"$bin/.zellij-lab-new" --version
mv -fT "$bin/.zellij-lab-new" "$bin/zellij"

# 09. Fetch the latest CachyOS Fish defaults.
step 'Prepare the official CachyOS Fish configuration for Debian'
git clone --quiet --depth 1 --no-tags https://github.com/CachyOS/cachyos-fish-config.git "$work/upstream"
rev=$(git -C "$work/upstream" rev-parse HEAD)
[[ -f "$work/upstream/cachyos-config.fish" && ! -L "$work/upstream/cachyos-config.fish" ]] ||
    die 'Expected a regular upstream cachyos-config.fish file.'
printf 'CachyOS source revision %s\n' "$rev"

# 10. Adapt a copy for Debian and reject unexpected Arch dependencies.
python3 - "$work/upstream/cachyos-config.fish" "$work/cachyos.fish" "$rev" <<'PY'
from pathlib import Path
import re, sys
src, dest, revision = sys.argv[1:]
lines = Path(src).read_text(encoding="utf-8-sig").splitlines()
out = ['# Generated from CachyOS/cachyos-fish-config ' + revision]
# Headless host: skip GUI notifications, Arch package management and paste uploads.
omit = {'apt','apt-get','fixpacman','grubup','big','gitpkg','update','mirror','cleanup','rip','tb'}
for line in lines:
    s = line.strip()
    if s.startswith('#'):
        continue
    if 'done.fish' in s or '__done_' in s:
        continue
    alias = re.match(r'^alias\s+([^=\s]+)', s)
    if alias and alias.group(1).strip("'\"") in omit:
        continue
    # Fail before touching live Fish files if upstream adds an Arch dependency.
    if re.search(r'\b(pacman|expac|pkgfile|cachyos-rate-mirrors)\b|/usr/share/cachyos-fish-config', s):
        raise SystemExit('Upstream changed. Review unsupported Fish line: ' + s)
    if 'trim-right /' in s:
        line = line.replace('trim-right /', "string replace -r '/+$' ''")
    out.append(line)
if not any('fastfetch' in x for x in out) or not any('eza' in x for x in out):
    raise SystemExit('Unexpected upstream configuration. No Fish files changed.')
out.append("alias update='sudo apt update && sudo apt upgrade'")
out += ['function big', "    dpkg-query -W -f='${Installed-Size}\\t${Package}\\n' | sort -n", 'end']
Path(dest).write_text('\n'.join(out)+'\n')
PY

# 11. Check Fish syntax without loading personal settings.
fish --no-config -n "$work/cachyos.fish"
cat > "$work/loader.fish" <<'FISH'
# Managed by bootstrap.sh. Keep noninteractive SSH commands quiet.
if not contains -- "$HOME/.local/bin" $PATH
    set -gx PATH "$HOME/.local/bin" $PATH
end
# Append Debian admin tools once. On Debian 13, /sbin points to /usr/sbin.
fish_add_path --path --append /usr/local/sbin /usr/sbin
# Follow the active CUDA toolkit in new Fish sessions.
if test -x /usr/local/cuda/bin/nvcc
    fish_add_path --path /usr/local/cuda/bin
end
if status is-interactive
    source "$__fish_config_dir/labonsky/cachyos.fish"
end
# Use Micro for terminal programs in both interactive and noninteractive Fish.
set -gx EDITOR micro
set -gx VISUAL micro
FISH
fish --no-config -n "$work/loader.fish"
get https://raw.githubusercontent.com/jorgebucaran/fisher/main/functions/fisher.fish "$work/fisher.fish"
fish --no-config -n "$work/fisher.fish"

# 12. Back up Fish and the current login shell for recovery.
[[ ! -L "$cfg" ]] || die "Fish directory is symlinked. Review $cfg before running."
backup="$HOME/.local/state/bootstrap-cloud-lab"
mkdir -p "$backup"
save=$(mktemp -d "$backup/fish.XXXXXXXX")
if [[ -d "$cfg" ]]; then cp -a "$cfg" "$save/before"; fi
getent passwd "$user" | cut -d: -f7 >"$save/previous-shell"
printf 'Fish backup directory: %s\n' "$save"
# Keep generated files separate from the user's own config.fish.
mkdir -p "$cfg/conf.d" "$cfg/labonsky"

# 13. Install missing Fish plugins and load the adapted defaults.
fish -c '
    source $argv[1]; or exit 1
    for plugin in jorgebucaran/fisher pure-fish/pure jorgebucaran/autopair.fish
        if not contains -- $plugin (fisher list)
            fisher install $plugin; or exit 1
        end
    end
' "$work/fisher.fish"
install -m 0644 "$work/cachyos.fish" "$cfg/labonsky/cachyos.fish"
install -m 0644 "$work/loader.fish" "$cfg/conf.d/zz-labonsky.fish"

# 14. Test interactive startup before switching login shells.
fish -ic '
    for tool in apt apt-get fastfetch btop eza bat codex zellij micro
        command -q $tool; or exit 1
    end
    if functions -q apt; or functions -q apt-get
        echo "An existing Fish function overrides APT. Inspect your personal configuration."
        exit 1
    end
    functions -q fish_greeting; and functions -q ls; or exit 1
'

# 15. Fan setup also installs DKMS and kernel headers for NVIDIA.
cooling=/var/lib/cloud-lab-cooling
cooling_hashes() {
    if sudo test ! -d /etc/coolercontrol; then return 0; fi
    sudo find /etc/coolercontrol -maxdepth 1 -type f \( -name '*.toml' -o -name '*.json' \) \
        -exec sha256sum {} + | LC_ALL=C sort
}
manual_cooling() {
    sudo mv -T "$cooling/installing" "$cooling/manual"
    restore_cooling=no
    echo 'Cooling baseline missing or changed. Automatic restore skipped. See manual recovery in the bootstrap README.' >&2
}
check_baseline() {
    cooling_hashes > "$work/current.sha256"
    if [[ ! -s $work/current.sha256 ]] || ! sudo cmp -s "$work/current.sha256" "$cooling/baseline.sha256"; then
        manual_cooling
    fi
}

# Only this bootstrap's interrupted first installation can resume.
restore_cooling=no
if sudo test ! -e /etc/coolercontrol; then
    if sudo test ! -e "$cooling"; then
        sudo install -d -m 0700 "$cooling"
    fi
    # A previous run may have stopped between creating the directory and marking it.
    if [[ -n $(sudo find "$cooling" -maxdepth 0 -type d -user root -perm 0700 -empty -print) ]]; then
        sudo touch "$cooling/installing"
    fi
fi
if sudo test -f "$cooling/installing"; then
    for marker in pending attempted restored manual verified; do
        sudo test ! -e "$cooling/$marker" || die 'Conflicting cooling markers. Inspect the staging directory.'
    done
    if sudo test -s "$cooling/baseline.sha256"; then
        restore_cooling=resume
        check_baseline
    else
        cooling_hashes > "$work/current.sha256"
        if [[ -s $work/current.sha256 ]]; then
            manual_cooling
        else
            restore_cooling=first
        fi
    fi
fi
step 'fancontrol-cloud-lab-setup.sh'
fan_commit=211967edcab95d9b8083876e38ae89424a64f933fe946418416443b31dbda35b
fan_sha256=c16742e7e0064c0a7bc6df35834157fd238c6b0622db2033f5c16697e1906ec4
get "https://raw.githubusercontent.com/labonsky/fancontrol-cloud-lab/$fan_commit/fancontrol-cloud-lab-setup.sh" "$work/fancontrol-cloud-lab-setup.sh"
printf '%s  %s\n' "$fan_sha256" "$work/fancontrol-cloud-lab-setup.sh" | sha256sum --check -
bash "$work/fancontrol-cloud-lab-setup.sh"
if [[ $restore_cooling == first ]]; then
    # Wait for the daemon to finish creating its configuration files.
    stable=0
    for attempt in {1..30}; do
        if sudo test -s /etc/coolercontrol/config.toml; then
            cooling_hashes > "$work/current.sha256"
            if [[ -s $work/current.sha256 ]] && cmp -s "$work/current.sha256" "$work/previous.sha256"; then
                stable=$((stable + 1))
                if (( stable == 2 )); then break; fi
            else
                stable=0
            fi
            mv "$work/current.sha256" "$work/previous.sha256"
        else
            stable=0
        fi
        sleep 1
    done
    (( stable == 2 )) || die 'CoolerControl configuration did not stabilize.'
    sudo install -m 0600 "$work/current.sha256" "$cooling/baseline.tmp"
    sudo mv -T "$cooling/baseline.tmp" "$cooling/baseline.sha256"
fi
step 'Share CoolerControl on the tailnet (TCP 11987)'
sudo tailscale serve --bg --tcp=11987 tcp://127.0.0.1:11987

step 'Install the read-only model library on Tailscale Serve (HTTPS 28443)'
models_commit=88750176752065e8bc60e12479a599461d7c8808
models_sha256=01b7b321277724936b42d9aa18d8c4c95f02ff4601f9e4c674a2759020d2ad54
git clone --quiet --no-checkout https://github.com/labonsky/models-cloud-lab.git "$work/models"
git -C "$work/models" checkout --quiet --detach "$models_commit"
printf '%s  %s\n' "$models_sha256" "$work/models/install.sh" | sha256sum --check -
(cd "$work/models" && bash install.sh)

# 16. Switch the login shell only after validation.
fish_path=$(command -v fish)
grep -Fxq "$fish_path" /etc/shells || die "$fish_path is missing from /etc/shells."
if [[ $(getent passwd "$user" | cut -d: -f7) != "$fish_path" ]]; then
    sudo chsh -s "$fish_path" "$user"
fi

# 17. Fan setup installed DKMS and headers. Install the open driver before the kernel upgrade.
step 'nvidia-cloud-lab-setup.sh'
nvidia_commit=425bba1a873fd4f13352dc5a1cfbd4ae0c6266870d764e0b314ab821015040d3
nvidia_sha256=552f4e8d1d000b89919a26ceea6172ccce976720bb09c51867597c3ce676aed3
get "https://raw.githubusercontent.com/labonsky/nvidia-cloud-lab/$nvidia_commit/nvidia-cloud-lab-setup.sh" "$work/nvidia-cloud-lab-setup.sh"
printf '%s  %s\n' "$nvidia_sha256" "$work/nvidia-cloud-lab-setup.sh" | sha256sum --check -
bash "$work/nvidia-cloud-lab-setup.sh"

# Stage locally after CUDA. The next boot needs no network access.
if [[ $restore_cooling != no ]]; then
    check_baseline
fi
if [[ $restore_cooling != no ]]; then
    step 'Prepare one-time CoolerControl restore'
    mkdir -p "$work/cooling/coolercontrol"
    cat > "$work/cooling.sha256" <<'SUMS'
f43c62200c7815091a6fe618461fbcb6ffd38e0f8ff7aaa9ee863ab0f5d47092  coolercontrol/alerts.json
d74662185ba5a2595478217ab6f1a058fcdbfe71ba35b3376d6e65aa6421fe41  coolercontrol/calibrations.json
946ab0e371f958f2da5a435a6e0ac0bda50809bcebf04095fd4b4c2cb4ecee67  coolercontrol/config-ui.json
3ad16897418f7cf359015901486d702e099526bf43971c02a4b395b37b97ef0d  coolercontrol/config.toml
c682f696ac0c59b0f0d03f04e1eb60b29e871fad0876fa1c832fac4a520ce270  coolercontrol/modes.json
acaf5f824b5af0e547e4eaa43cddf98324dba63d057eb4e01105a72129e33cc4  coolercontrol/overrides.toml
f99e8bc90aadaefc2279c26a2a807cfa5e3c2d89666689cd1a933135c9c3a727  restore.sh
SUMS
    while read -r digest file; do
        get "https://raw.githubusercontent.com/labonsky/fancontrol-cloud-lab/$fan_commit/$file" "$work/cooling/$file"
    done < "$work/cooling.sha256"
    (cd "$work/cooling" && sha256sum --check ../cooling.sha256)

    sudo install -d -m 0700 "$cooling" "$cooling/coolercontrol"
    sudo install -m 0600 "$work/cooling/restore.sh" "$cooling/"
    sudo install -m 0600 "$work"/cooling/coolercontrol/* "$cooling/coolercontrol/"
    sudo tee /etc/systemd/system/lab-cooling.service >/dev/null <<'UNIT'
[Unit]
Description=Restore lab cooling settings on first boot after CUDA installation
After=systemd-modules-load.service
Before=coolercontrold.service
ConditionPathExists=/var/lib/cloud-lab-cooling/pending

[Service]
Type=oneshot
WorkingDirectory=/var/lib/cloud-lab-cooling
ExecStart=/bin/bash ./restore.sh
TimeoutStartSec=120

[Install]
WantedBy=multi-user.target
UNIT
    sudo systemctl daemon-reload
    sudo systemctl enable lab-cooling.service
    check_baseline
    if [[ $restore_cooling != no ]]; then
        sudo mv -T "$cooling/installing" "$cooling/pending"
    fi
fi

# 18. Prepare KVM and libvirt before the network installer can request a reboot.
step 'virtualization-cloud-lab-setup.sh'
virtualization_commit=a684bca30f5c9e6cd84f5fee0f20aaa53c4163d5bb40a13ae090f3121103eab2
virtualization_sha256=2c5265f559a838de91c007eb05b09c6bb5bd05971ee2c3301b8948dae4a20c0a
get "https://raw.githubusercontent.com/labonsky/virtualization-cloud-lab/$virtualization_commit/virtualization-cloud-lab-setup.sh" "$work/virtualization-cloud-lab-setup.sh"
printf '%s  %s\n' "$virtualization_sha256" "$work/virtualization-cloud-lab-setup.sh" | sha256sum --check -
bash "$work/virtualization-cloud-lab-setup.sh"

# 19. Bind Ethernet names and install RTL8127 support.
step 'network-fixes-cloud-lab-setup.sh'
network_commit=359f7a72abc74c82f62bef0d3e16429a4ec96f6d9e78def531a5861f021a5d23
network_sha256=22867943f3494644ec34baff35816e01917e7ca564e03980bb36c2464fdef3fb
get "https://raw.githubusercontent.com/labonsky/network-fixes-cloud-lab/$network_commit/network-fixes-cloud-lab-setup.sh" "$work/network-fixes-cloud-lab-setup.sh"
printf '%s  %s\n' "$network_sha256" "$work/network-fixes-cloud-lab-setup.sh" | sha256sum --check -
sudo bash "$work/network-fixes-cloud-lab-setup.sh"

# 20. Shorten the wait for USB 1-9 using the settings tested on this host.
step 'Reduce USB enumeration delay on the next boot'
sudo mkdir -p /etc/default/grub.d
sudo tee /etc/default/grub.d/99-usb-timeout.cfg >/dev/null <<'GRUB'
GRUB_CMDLINE_LINUX_DEFAULT="$GRUB_CMDLINE_LINUX_DEFAULT usbcore.initial_descriptor_timeout=500 usbcore.use_both_schemes=0"
GRUB
sudo update-grub

# 21. Keep SSH open while verifying a second login.
if sudo test -f "$cooling/manual"; then
    echo 'Automatic cooling restore skipped. Verify cooling manually after reboot. See the bootstrap README.' >&2
fi
printf '\nReady. Keep this session open and verify Fish in a second SSH login.\n'
printf 'Then reboot manually to load driver, kernel and USB changes.\n'
printf 'If outside Zellij, run zellij attach --create lab. Then run codex.\n'
printf 'Restore previous shell if needed: chsh -s %s\n' "$(cat "$save/previous-shell")"
