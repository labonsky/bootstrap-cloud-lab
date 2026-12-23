#!/usr/bin/env bash
# Debian 13 amd64, after Tailscale SSH is connected. Run as your normal sudo user.
# Stage Ethernet and USB boot changes on labonsky-lab. Leave SSH and Tailscale running.

# 01. Stop on errors, unset variables and failed pipeline stages. Inherit the error trap in functions.
set -Eeuo pipefail
# Send errors to stderr and print a heading for each installation phase.
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
step() { printf '\n== %s ==\n' "$*"; }

# 02. Check the machine and account before making changes.
# Run as the SSH user so the home directory, plugins and login shell belong to that user.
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

labels = {"lan5g": "NIC 1", "lan10g": "NIC 2", "tailscale0": "VPN"}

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
# The APT source targets Debian 13 and the Zellij download targets 64-bit x86.
[[ $ID == debian && ${VERSION_CODENAME:-} == trixie && $(dpkg --print-architecture) == amd64 ]] ||
    die 'This installer targets Debian 13 (trixie) amd64.'
[[ -d /run/systemd/system ]] || die 'A systemd host is required.'
command -v sudo >/dev/null || die 'Install sudo and give the login user sudo access first.'
# Compare HOME with the account database to catch a mismatched sudo or su environment.
user=$(id -un)
[[ $HOME == "$(getent passwd "$user" | cut -d: -f6)" ]] || die 'HOME does not match the login user.'
# Validate sudo access before downloading or installing anything.
sudo -v

# 03. Use a private staging directory. Clean it up on exit and report the failing line.
# An error stops the script. It does not undo packages already installed.
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
trap 'printf "Stopped at line %s. Correct the error and rerun.\n" "$LINENO" >&2' ERR
# Respect a custom XDG config directory and make new user binaries visible during setup.
bin="$HOME/.local/bin"
cfg="${XDG_CONFIG_HOME:-$HOME/.config}/fish"
mkdir -p "$bin"
export PATH="$bin:$PATH"
# Download to a named file. Require HTTPS even after redirects and retry transient failures.
get() { curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' --retry 3 --connect-timeout 15 --output "$2" "$1"; }

# 04. Refresh APT metadata and install the tools used by the installer and the shell.
step 'Install Debian packages'
sudo apt-get update
# curl and Git fetch sources, Python reads metadata, and GPG prepares the Fish key.
# The remaining tools support archive extraction, terminal output, manuals and shell changes.
sudo apt-get install -y --no-install-recommends ca-certificates curl git python3 tar gzip xz-utils unzip \
    gpg micro bat eza iproute2 fastfetch btop fzf tealdeer hwinfo wget bsdextrautils man-db procps ncurses-term passwd
# Debian supplies bat as batcat. Give the Fish manual pager the command name it expects.
if ! command -v bat >/dev/null; then
    [[ -x /usr/bin/batcat ]] || die 'batcat was not installed.'
    ln -s /usr/bin/batcat "$bin/bat"
fi

configure_fastfetch

# 05. Discover the stable Fish channel on every run so upgrades need no version edit.
step 'Select the latest stable Fish release channel for Debian 13'
get https://api.github.com/repos/fish-shell/fish-shell/releases/latest "$work/fish-release.json"
# Strip an optional v prefix and validate the tag before using it in a repository URL.
fish_release=$(python3 - "$work/fish-release.json" <<'PYFISH'
import json, re, sys
with open(sys.argv[1]) as f:
    tag = json.load(f)['tag_name'].removeprefix('v')
if not re.fullmatch(r'[0-9]+[.][0-9]+[.][0-9]+', tag):
    raise SystemExit('Unexpected Fish release tag. No APT sources changed.')
print(tag)
PYFISH
)
# Keep the major number for the repository path and the full version for comparison.
fish_major=${fish_release%%.*}
fish_repo="https://download.opensuse.org/repositories/shells:/fish:/release:/${fish_major}/Debian_13"
echo "Latest upstream Fish release: $fish_release"
# Convert the repository signing key to a binary keyring readable by APT.
get "$fish_repo/Release.key" "$work/fish.asc"
gpg --batch --dearmor --output "$work/fish.gpg" "$work/fish.asc"
sudo install -d -m 0755 /etc/apt/keyrings
sudo install -m 0644 "$work/fish.gpg" /etc/apt/keyrings/fish-stable.gpg
# Limit this source to amd64 and tell APT which key to use for its signatures.
printf 'deb [arch=amd64 signed-by=/etc/apt/keyrings/fish-stable.gpg] %s/ /\n' "$fish_repo" > "$work/fish.list"
# Only Fish may be selected from this additional origin on a fresh Debian host.
# Priority 500 lets Fish compete with Debian's normal candidates by version.
# The negative priority affects other packages from this entire hostname, even in other repositories.
cat > "$work/fish.pref" <<'PINS'
Package: fish
Pin: origin "download.opensuse.org"
Pin-Priority: 500

Package: *
Pin: origin "download.opensuse.org"
Pin-Priority: -1
PINS
# Install the selection rules before enabling the new package source.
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
# Confirm that later checks and the login shell will use the APT-installed executable.
/usr/bin/fish --version
[[ $(command -v fish) == /usr/bin/fish ]] || die 'A different Fish binary shadows /usr/bin/fish. Check PATH.'

# 07. Run the official Codex installer as the login user. Sign in separately on first use.
step 'Install Codex CLI under the login account'
get https://chatgpt.com/codex/install.sh "$work/codex.sh"
CODEX_INSTALL_DIR="$bin" CODEX_NON_INTERACTIVE=true sh "$work/codex.sh"
# Check the newly installed executable directly, even if another Codex is on PATH.
"$bin/codex" --version

# 08. Look up Zellij's latest stable build for this architecture.
step 'Install the stable Zellij Linux release and verify its GitHub asset digest'
get https://api.github.com/repos/zellij-org/zellij/releases/latest "$work/release.json"
# Return the official download URL and SHA-256 digest only if both match the expected formats.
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
# Check the downloaded bytes against the release metadata before extracting any executable.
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

# 09. Fetch the newest CachyOS Fish defaults without copying the repository history.
step 'Prepare the official CachyOS Fish configuration for Debian'
git clone --quiet --depth 1 --no-tags https://github.com/CachyOS/cachyos-fish-config.git "$work/upstream"
# Record the commit for troubleshooting. A later run will fetch the current default branch again.
rev=$(git -C "$work/upstream" rev-parse HEAD)
# Read only a regular configuration file from the checkout.
[[ -f "$work/upstream/cachyos-config.fish" && ! -L "$work/upstream/cachyos-config.fish" ]] ||
    die 'Expected a regular upstream cachyos-config.fish file.'
printf 'CachyOS source revision %s\n' "$rev"

# 10. Build a Debian-compatible copy in the staging directory, leaving the checkout intact.
python3 - "$work/upstream/cachyos-config.fish" "$work/cachyos.fish" "$rev" <<'PY'
from pathlib import Path
import re, sys
src, dest, revision = sys.argv[1:]
# Accept an optional UTF-8 byte order mark at the start of the upstream file.
lines = Path(src).read_text(encoding="utf-8-sig").splitlines()
out = ['# Generated from CachyOS/cachyos-fish-config ' + revision]
# Headless host: skip GUI notifications, Arch package management and paste uploads.
omit = {'apt','apt-get','fixpacman','grubup','big','gitpkg','update','mirror','cleanup','rip','tb'}
# Preserve indentation in retained lines. Use stripped text only for matching.
for line in lines:
    s = line.strip()
    if s.startswith('#'):
        continue
    if 'done.fish' in s or '__done_' in s:
        continue
# Remove aliases that shadow Debian commands, including apt and apt-get.
    alias = re.match(r'^alias\s+([^=\s]+)', s)
    if alias and alias.group(1).strip("'\"") in omit:
        continue
# Stop if an unfamiliar Arch dependency survives the filter so it can be reviewed.
    if re.search(r'\b(pacman|expac|pkgfile|cachyos-rate-mirrors)\b|/usr/share/cachyos-fish-config', s):
        raise SystemExit('Upstream changed. Review unsupported Fish line: ' + s)
# Use Fish's built-in string command in place of the upstream trim-right helper.
    if 'trim-right /' in s:
        line = line.replace('trim-right /', "string replace -r '/+$' ''")
    out.append(line)
# Check for the expected greeting and directory listing before writing the generated file.
if not any('fastfetch' in x for x in out) or not any('eza' in x for x in out):
    raise SystemExit('Unexpected upstream configuration. No Fish files changed.')
# Recreate the update shortcut and the installed-package size report using Debian tools.
out.append("alias update='sudo apt update && sudo apt upgrade'")
out += ['function big', "    dpkg-query -W -f='${Installed-Size}\\t${Package}\\n' | sort -n", 'end']
Path(dest).write_text('\n'.join(out)+'\n')
PY

# 11. Parse the generated Fish file without running it or loading personal startup files.
fish --no-config -n "$work/cachyos.fish"
# Use a separate startup snippet. Add local binaries to PATH for all sessions,
# but load the prompt, greeting and aliases only in interactive shells.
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
# Check both the startup snippet and the downloaded Fisher plugin manager for syntax errors.
fish --no-config -n "$work/loader.fish"
get https://raw.githubusercontent.com/jorgebucaran/fisher/main/functions/fisher.fish "$work/fisher.fish"
fish --no-config -n "$work/fisher.fish"

# 12. Avoid changing a symlinked config directory. Save each run in a separate backup folder.
[[ ! -L "$cfg" ]] || die "Fish directory is symlinked. Review $cfg before running."
backup="$HOME/.local/state/labonsky-bootstrap"
mkdir -p "$backup"
save=$(mktemp -d "$backup/fish.XXXXXXXX")
# Preserve existing Fish files and record the login shell needed for manual recovery.
if [[ -d "$cfg" ]]; then cp -a "$cfg" "$save/before"; fi
getent passwd "$user" | cut -d: -f7 >"$save/previous-shell"
printf 'Fish backup directory: %s\n' "$save"
# Keep generated files separate from the user's own config.fish.
mkdir -p "$cfg/conf.d" "$cfg/labonsky"
# Abort on plugin conflicts. Leave the user's other plugins and config.fish in place.

# 13. Load Fisher and install missing plugins. Pure provides the prompt and Autopair
# inserts matching quotes and brackets. Skip entries already listed by Fisher.
fish -c '
    source $argv[1]; or exit 1
    for plugin in jorgebucaran/fisher pure-fish/pure jorgebucaran/autopair.fish
        if not contains -- $plugin (fisher list)
            fisher install $plugin; or exit 1
        end
    end
' "$work/fisher.fish"
# Install the adapted defaults first so the startup snippet can source them immediately.
install -m 0644 "$work/cachyos.fish" "$cfg/labonsky/cachyos.fish"
install -m 0644 "$work/loader.fish" "$cfg/conf.d/zz-labonsky.fish"

# 14. Start an interactive Fish process to exercise the real startup path before changing logins.
# Check command discovery, reject APT overrides and confirm the greeting and ls functions exist.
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

# 15. Install fan control for labonsky-lab.
step 'Install fan control'
fan_commit=0b0d2afe94863c85da6dd8f7a9a0fc00ee745896b29faf6f444b427ce14f3942
fan_sha256=0c9c5bdff3095345ea35f73527451daf0815705b6cd106cd5fd9b10705638525
get "https://raw.githubusercontent.com/labonsky/fancontrol-cloud-lab/$fan_commit/setup.sh" "$work/fan-setup.sh"
printf '%s  %s\n' "$fan_sha256" "$work/fan-setup.sh" | sha256sum --check -
bash "$work/fan-setup.sh"

# 16. Switch this account only if Fish is an approved shell and is not already the default.
fish_path=$(command -v fish)
grep -Fxq "$fish_path" /etc/shells || die "$fish_path is missing from /etc/shells."
if [[ $(getent passwd "$user" | cut -d: -f7) != "$fish_path" ]]; then
    sudo chsh -s "$fish_path" "$user"
fi

if [[ $(hostname -s) == labonsky-lab ]]; then
    # 17. Fan setup installed DKMS and headers. Install the open driver before the kernel upgrade.
    step 'Install the headless NVIDIA driver and CUDA Toolkit 13.5'
    package_installed() {
        [[ $(dpkg-query -W -f='${db:Status-Status}' "$1" 2>/dev/null) == installed ]]
    }
    missing=()
    for package in nvidia-driver-cuda nvidia-kernel-open-dkms cuda-toolkit-13-5; do
        package_installed "$package" || missing+=("$package")
    done
    if (( ${#missing[@]} )); then
        cuda_repo=https://developer.download.nvidia.com/compute/cuda/repos/debian13/x86_64
        sources=$(apt-cache policy)
        if [[ $sources != *'trixie/contrib '* ]]; then
            echo 'deb [signed-by=/usr/share/keyrings/debian-archive-keyring.gpg] https://deb.debian.org/debian trixie contrib' |
                sudo tee /etc/apt/sources.list.d/labonsky-contrib.list >/dev/null
        fi
        if [[ $sources != *"$cuda_repo"* ]] && ! package_installed cuda-keyring; then
            get "$cuda_repo/cuda-keyring_1.1-1_all.deb" "$work/cuda-keyring.deb"
            printf '%s  %s\n' d0d4ef986a44400f9db33c600ef33a985175e7cc63d805a10e1839c7a1e78f5f "$work/cuda-keyring.deb" |
                sha256sum --check -
            sudo dpkg -i "$work/cuda-keyring.deb"
        fi
        sudo apt-get -o APT::Update::Error-Mode=any update
        sudo apt-get install -y --no-remove "${missing[@]}"
        echo 'After bootstrap succeeds, reboot manually with KVM available. Check nvidia-smi -L and nvcc --version.'
    fi
    /usr/local/cuda-13.5/bin/nvcc --version

    # 18. Use the same reviewed Ethernet installer as the standalone lab checkout.
    step 'Bind Ethernet names and check RTL8127 support'
    network_commit=e8dd4a0864030be62b11202edef5977ff4af487cc1b12a3d8fc66a099bd3c6aa
    network_sha256=fa64b52de05ecc8e25e1afd57a0404295591e36ae77ee751d18f2c317323d466
    get "https://raw.githubusercontent.com/labonsky/network-fixes-could-lab/$network_commit/setup.sh" "$work/network-setup.sh"
    printf '%s  %s\n' "$network_sha256" "$work/network-setup.sh" | sha256sum --check -
    sudo bash "$work/network-setup.sh"

    # 19. Shorten the wait for USB 1-9 using the settings tested on this host.
    step 'Reduce USB enumeration delay on the next boot'
    sudo mkdir -p /etc/default/grub.d
    sudo tee /etc/default/grub.d/99-usb-timeout.cfg >/dev/null <<'GRUB'
GRUB_CMDLINE_LINUX_DEFAULT="$GRUB_CMDLINE_LINUX_DEFAULT usbcore.initial_descriptor_timeout=500 usbcore.use_both_schemes=0"
GRUB
    sudo update-grub
fi

# 20. Keep the current SSH session as a fallback and show the recovery command.
printf '\nReady. Keep this session open and verify Fish in a second SSH login.\n'
printf 'In the new login, run:\n  zellij attach --create lab\n  codex\n'
printf 'Restore previous shell if needed: chsh -s %s\n' "$(cat "$save/previous-shell")"
