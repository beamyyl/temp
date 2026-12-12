#!/bin/bash
# Standalone experimental YAGIS installer with inline sources.
set -e
bundle_dir=$(mktemp -d)
cleanup() {
    for file in gentoo-install gentoo-install.sh installer-ui.py gentoo-signet.svg; do
        if [[ -e "$bundle_dir/$file" ]]; then
            unlink "$bundle_dir/$file"
        fi
    done
    rmdir "$bundle_dir"
}
trap cleanup EXIT

cat > "$bundle_dir/gentoo-install" <<'YAGIS_LAUNCHER'
#!/bin/bash
set -e

directory=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# startx splits client arguments. Use this executable as its client and
# pass the session settings through the environment.
if [[ ${YAGIS_X_SESSION:-} == 1 ]]; then
    openbox >>"$YAGIS_X_LOG" 2>&1 &
    status=0
    GDK_BACKEND=x11 python3 "$directory/installer-ui.py" "$YAGIS_X_TOOLKIT" >>"$YAGIS_X_LOG" 2>&1 || status=$?
    printf '\nYAGIS exit status: %s\n' "$status" >>"$YAGIS_X_LOG"
    exit "$status"
fi

toolkit=4
terminal_package=vte4
case "${1:-}" in
    --gtk3) toolkit=3; terminal_package=vte3; shift ;;
    --help|-h) echo "Usage: ./gentoo-install [--gtk3]"; exit 0 ;;
esac
if (( $# || EUID != 0 )); then
    echo "Run as root: ./gentoo-install [--gtk3]" >&2
    exit 1
fi

if command -v pacman >/dev/null && grep -qx 'ID=arch' /etc/os-release; then
    pacman -Sy xorg --needed --noconfirm
    pacman -S --needed --noconfirm python-gobject "$terminal_package" xorg-xinit noto-fonts
fi

if ! command -v python3 >/dev/null; then
    echo "The graphical installer requires Python 3 and PyGObject." >&2
    exit 1
fi

if [[ -n ${DISPLAY:-} || -n ${WAYLAND_DISPLAY:-} ]]; then
    exec python3 "$directory/installer-ui.py" "$toolkit"
fi
if ! command -v startx >/dev/null || ! command -v openbox >/dev/null; then
    echo "Start a graphical session or install Xorg, xinit and Openbox on the live system." >&2
    exit 1
fi
# Keep GTK startup errors visible after startx switches back to the original VT.
startup_log=$(mktemp /tmp/yagis-x.XXXXXXXX)
echo "Starting the installer on X11. Session log: $startup_log"
if ! YAGIS_X_SESSION=1 YAGIS_X_TOOLKIT="$toolkit" YAGIS_X_LOG="$startup_log" \
    startx "$directory/gentoo-install"; then
    echo "The X session failed. See $startup_log for details." >&2
fi
if ! grep -Fxq 'YAGIS exit status: 0' "$startup_log"; then
    echo "The graphical installer failed to launch or exited unexpectedly. Log: $startup_log" >&2
    cat "$startup_log" >&2
    exit 1
fi
unlink "$startup_log"
YAGIS_LAUNCHER

cat > "$bundle_dir/gentoo-install.sh" <<'YAGIS_BACKEND'
#!/bin/bash
# =============================================================================
# YAGIS (Yet Another Gentoo Install Script)
# Supports: UEFI / BIOS + OpenRC / systemd + binpkgs + glibc / musl
# =============================================================================

set -e

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; NC='\033[0m'
info()  { echo -e "${GREEN}[INFO]${NC}  $*"; }
warn()  { echo -e "${YELLOW}[WARN]${NC}  $*"; }
die()   { echo -e "${RED}[FAIL]${NC}  $*"; exit 1; }
ask()   { echo -e "${CYAN}[INPUT]${NC} $*"; }

for cmd in arch-chroot genfstab links; do
    command -v "$cmd" &>/dev/null || die "'$cmd' not found. Are you booted from the Gentoo/Arch live ISO?"
done

clear
echo ""
echo -e "${CYAN}============================================================${NC}"
echo -e "${CYAN}=                    GENTOO INSTALLER                      =${NC}"
echo -e "${CYAN}============================================================${NC}"
echo ""
info "This script will install Gentoo to /mnt/gentoo."
info "Your partitions must be formatted and mounted BEFORE continuing."
echo ""
echo "Here are some partition examples:"
echo "  Mount commands (UEFI):"
echo ""
echo "    mount /dev/sda2 /mnt/gentoo --mkdir"
echo "    mount /dev/sda1 /mnt/gentoo/efi --mkdir"
echo ""
echo "  For BIOS/GPT, you MUST have a 1MB BIOS BOOT partition."
echo "  Do NOT format or mount it."
echo ""
echo "  Mount commands (BIOS):"
echo ""
echo "    mount /dev/sda1 /mnt/gentoo --mkdir"
echo ""
warn "If your partitions are NOT yet mounted, press Ctrl+C now,"
warn "mount them, then re-run this script."
echo ""
read -rp "  Press ENTER once your partitions are mounted..."
echo ""

mountpoint -q /mnt/gentoo || die "/mnt/gentoo is not mounted."
info "Root mount point verified."
echo ""

info "============================================================"
info " BOOT MODE & INIT SYSTEM"
info "============================================================"
echo ""

ask "Are you using UEFI or BIOS?"
ask "  1) UEFI  (modern systems, GPT disk)"
ask "  2) BIOS  (legacy / older systems, MBR or GPT disk)"
read -rp "  Choice [1/2]: " BOOT_CHOICE
case "$BOOT_CHOICE" in
    1) BOOT_MODE="uefi" ;;
    2) BOOT_MODE="bios" ;;
    *) die "Invalid choice. Enter 1 or 2." ;;
esac
echo ""

if [ "$BOOT_MODE" = "uefi" ]; then
    mountpoint -q /mnt/gentoo/efi || die "/mnt/gentoo/efi is not mounted. Mount your EFI partition and re-run."
    info "UEFI mode selected. EFI mount verified."
else
    info "BIOS mode selected."
    echo ""
    ask "Enter the disk to install GRUB to (e.g. /dev/sda, /dev/vda, /dev/nvme0n1)."
    ask "This should be the whole disk, NOT a partition."
    read -rp "  Install disk: " GRUB_DISK
    [ -z "$GRUB_DISK" ] && die "Disk cannot be empty."
    [ -b "$GRUB_DISK" ] || die "'$GRUB_DISK' is not a valid block device."
    info "GRUB will be installed to: $GRUB_DISK"
fi
echo ""

ask "OpenRC or systemd?"
ask "  1) OpenRC  (Gentoo's native init, lightweight)"
ask "  2) systemd (used by most other distros)"
read -rp "  Choice [1/2]: " INIT_CHOICE
case "$INIT_CHOICE" in
    1) INIT_SYSTEM="openrc" ;;
    2) INIT_SYSTEM="systemd" ;;
    *) die "Invalid choice. Enter 1 or 2." ;;
esac
echo ""

echo ""

ask "Which C library do you want?"
ask "  1) glibc"
ask "  2) musl"
read -rp "  Choice [1/2]: " LIBC_CHOICE

case "$LIBC_CHOICE" in
    1) LIBC="glibc" ;;
    2) LIBC="musl" ;;
    *) die "Invalid choice. Enter 1 or 2." ;;
esac
echo ""

ask "Do you want to enable binary support (binpackages)? [y/N]"
read -rp "  Choice [y/N]: " BIN_CHOICE
case "$BIN_CHOICE" in
    [yY][eE][sS]|[yY])
        USE_BINPKG="yes"
        if [ "$LIBC" = "musl" ]; then
            USE_BINPKG_V3="no"
            info "The x86-64-v3 binhost is unavailable for musl; using the standard musl binhost."
        else
            ask "Do you also want to use the x86-64-v3 binary repository?"
            ask "  This provides optimized packages for newer CPUs."
            ask "  Choose 'n' for the standard x86-64 repository (works on older/any CPUs)."
            read -rp "  Choice [y/N]: " BIN_V3_CHOICE
            case "$BIN_V3_CHOICE" in
                [yY][eE][sS]|[yY]) USE_BINPKG_V3="yes" ;;
                *)                 USE_BINPKG_V3="no"  ;;
            esac
        fi
        ;;
    *)
        USE_BINPKG="no"
        USE_BINPKG_V3="no"
        ;;
esac


info "Selected: boot=$BOOT_MODE  init=$INIT_SYSTEM  libc=$LIBC  binpkg=$USE_BINPKG  v3=$USE_BINPKG_V3"
echo ""

info "============================================================"
info " SYSTEM CONFIGURATION"
info "============================================================"
echo ""

ask "Enter a hostname for your new system."
ask "This is the name your machine will go by on the network (e.g. 'gentoo-desktop')."
read -rp "  Hostname: " NEW_HOSTNAME
[ -z "$NEW_HOSTNAME" ] && die "Hostname cannot be empty."
echo ""

ask "Enter your locale (press ENTER to accept the default: en_US.UTF-8)."
read -rp "  Locale: " LOCALE
LOCALE="${LOCALE:-en_US.UTF-8}"
echo ""

info "Configuration summary:"
echo "    Boot mode : $BOOT_MODE"
echo "    Init      : $INIT_SYSTEM"
echo "    Binpkg    : $USE_BINPKG"
echo "    Binpkg v3 : $USE_BINPKG_V3"
echo "    Hostname  : $NEW_HOSTNAME"
echo "    Locale    : $LOCALE"
echo ""
read -rp "  Press ENTER to continue..."
echo ""

info "============================================================"
info " STAGE3 DOWNLOAD"
info "============================================================"
echo ""
info "Opening the Gentoo downloads page in the Links browser."

if [ "$LIBC" = "musl" ]; then
    if [ "$INIT_SYSTEM" = "openrc" ]; then
        STAGE3_PATTERN="stage3-amd64-musl-openrc-*.tar.xz"
    else
        STAGE3_PATTERN="stage3-amd64-musl-systemd-*.tar.xz"
    fi
else
    if [ "$INIT_SYSTEM" = "openrc" ]; then
        STAGE3_PATTERN="stage3-amd64-desktop-openrc-*.tar.xz"
    else
        STAGE3_PATTERN="stage3-amd64-desktop-systemd-*.tar.xz"
    fi
fi

info "Download the matching stage3:"
info "  $STAGE3_PATTERN"

warn "When the download finishes, press 'q' to quit Links."
echo ""
read -rp "  Press ENTER to open Links..."
echo ""

cd /mnt/gentoo

if [ "$LIBC" = "musl" ]; then
    links "https://www.gentoo.org/downloads/amd64/#stages-advanced"
else
    links "https://www.gentoo.org/downloads/amd64/#stages"
fi

echo ""
TARBALL=$(find /mnt/gentoo -maxdepth 1 -type f -name "$STAGE3_PATTERN" -print -quit)
[ -z "$TARBALL" ] && die "No matching stage3 found: $STAGE3_PATTERN"

info "Found: $(basename "$TARBALL")"
info "Extracting..."
tar xpf "$TARBALL" --xattrs-include='*.*' --numeric-owner -C /mnt/gentoo 2>/dev/null || tar xpf "$TARBALL" --xattrs-include='*.*' --numeric-owner -C /mnt/gentoo
rm -f "$TARBALL"
info "Stage3 extracted."
echo ""

mkdir -p /mnt/gentoo/etc/portage/package.use
mkdir -p /mnt/gentoo/etc/portage/binrepos.conf
MAKE_CONF=/mnt/gentoo/etc/portage/make.conf

if [ "$BOOT_MODE" = "uefi" ]; then
    cat >> "$MAKE_CONF" <<'EOF'

GRUB_PLATFORMS="efi-64"
EOF
else
    cat >> "$MAKE_CONF" <<'EOF'

GRUB_PLATFORMS="pc"
EOF
fi

if [ "$USE_BINPKG" = "yes" ]; then
    cat >> "$MAKE_CONF" <<'EOF'
#MAKEOPTS="-j14 -l14"
#USE="X wayland pipewire sound-server pulseaudio networkmanager"

FEATURES="${FEATURES} getbinpkg binpkg-request-signature parallel-install parallel-fetch -merge-wait"
EMERGE_DEFAULT_OPTS="--keep-going"
#EMERGE_DEFAULT_OPTS="--jobs=14 --load-average=14 --keep-going"
EOF
fi

if [ "$LIBC" = "musl" ]; then
    cat >> "$MAKE_CONF" <<'EOF'
USE="X wayland pipewire sound-server pulseaudio networkmanager seatd -elogind"
EOF
fi

if [ "$USE_BINPKG" = "yes" ]; then
    if [ "$LIBC" = "musl" ]; then
        cat > /mnt/gentoo/etc/portage/binrepos.conf/gentoo.conf <<'EOF'
[gentoo]
sync-uri = https://distfiles.gentoo.org/releases/amd64/binpackages/23.0/x86-64_musl
location = /var/cache/binhost/gentoo
EOF
    elif [ "$USE_BINPKG_V3" = "yes" ]; then
        cat > /mnt/gentoo/etc/portage/binrepos.conf/gentoo.conf <<'EOF'
[gentoo]
priority = 9998
sync-uri = https://distfiles.gentoo.org/releases/amd64/binpackages/23.0/x86-64
location = /var/cache/binhost/gentoo

[gentoo-v3]
priority = 9999
sync-uri = https://distfiles.gentoo.org/releases/amd64/binpackages/23.0/x86-64-v3
location = /var/cache/binhost/gentoo
EOF
    else
        cat > /mnt/gentoo/etc/portage/binrepos.conf/gentoo.conf <<'EOF'
[gentoo]
sync-uri = https://distfiles.gentoo.org/releases/amd64/binpackages/23.0/x86-64
location = /var/cache/binhost/gentoo
EOF
    fi
fi

cat > /mnt/gentoo/etc/portage/package.use/installkernel <<'EOF'
sys-kernel/installkernel grub dracut
EOF

cat > /mnt/gentoo/etc/portage/package.use/networkmanager <<'EOF'
net-misc/networkmanager wifi
net-wireless/wpa_supplicant dbus
EOF

echo "$NEW_HOSTNAME" > /mnt/gentoo/etc/hostname
echo "hostname=\"$NEW_HOSTNAME\"" > /mnt/gentoo/etc/conf.d/hostname
cat > /mnt/gentoo/etc/hosts <<EOF
127.0.0.1   localhost
::1         localhost
127.0.1.1   ${NEW_HOSTNAME}.localdomain ${NEW_HOSTNAME}
EOF

info "Hostname written to /mnt/gentoo/etc/hostname: $NEW_HOSTNAME"
echo ""

cp --dereference /etc/resolv.conf /mnt/gentoo/etc/resolv.conf
genfstab -U /mnt/gentoo > /mnt/gentoo/etc/fstab

echo
info "/etc/fstab:"
cat /mnt/gentoo/etc/fstab

cp --dereference /etc/resolv.conf /mnt/gentoo/etc/resolv.conf
mount --types proc /proc /mnt/gentoo/proc
mount --rbind /sys /mnt/gentoo/sys
mount --make-rslave /mnt/gentoo/sys
mount --rbind /dev /mnt/gentoo/dev
mount --make-rslave /mnt/gentoo/dev
mount --bind /run /mnt/gentoo/run
mount --make-slave /mnt/gentoo/run

cat > /mnt/gentoo/root/chroot-install.sh <<CHROOT
#!/bin/bash
set -e
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; NC='\033[0m'

BOOT_MODE="$BOOT_MODE"
INIT_SYSTEM="$INIT_SYSTEM"
USE_BINPKG="$USE_BINPKG"
USE_BINPKG_V3="$USE_BINPKG_V3"
NEW_HOSTNAME="$NEW_HOSTNAME"
LIBC="$LIBC"
LOCALE="$LOCALE"
GRUB_DISK="$GRUB_DISK"

info() { echo -e "\033[0;32m[CHROOT]\033[0m \$*"; }; warn() { echo -e "\033[1;33m[WARN]\033[0m \$*"; }; die() { echo -e "\033[0;31m[FAIL]\033[0m \$*"; exit 1; }

info "Updating Portage..."
emerge-webrsync -q
emerge --sync -q

info "Selecting desktop/\${INIT_SYSTEM} profile..."

if [ "\${LIBC}" = "musl" ]; then
    if [ "\${INIT_SYSTEM}" = "openrc" ]; then
        PROFILE_NUM=\$(eselect profile list | grep -E 'default/linux/amd64/23\.0/musl[[:space:]]' | head -n1 | awk -F'[][]' '{print \$2}')
    else
        PROFILE_NUM=\$(eselect profile list | grep -E 'default/linux/amd64/23\.0/musl/systemd[[:space:]]' | head -n1 | awk -F'[][]' '{print \$2}')
    fi
else
    if [ "\${INIT_SYSTEM}" = "openrc" ]; then
        PROFILE_NUM=\$(eselect profile list | grep -E 'desktop[[:space:]]' | grep -v systemd | grep -v gnome | grep -v kde | head -n1 | awk -F'[][]' '{print \$2}')
    else
        PROFILE_NUM=\$(eselect profile list | grep -E 'desktop.*systemd' | grep -v gnome | grep -v kde | head -n1 | awk -F'[][]' '{print \$2}')
    fi
fi

[ -z "\$PROFILE_NUM" ] && {
    warn "Could not auto-detect profile. Available profiles:"
    eselect profile list
    die "Set the profile manually with: eselect profile set <number>"
}

info "Setting profile \${PROFILE_NUM}..."
eselect profile set "\${PROFILE_NUM}"
eselect profile show

if [ "\${USE_BINPKG}" = "yes" ]; then
    info "Initialising binary package keyring..."
    getuto -q 2>/dev/null || getuto
fi

if [ "\${LIBC}" = "musl" ]; then
    info "Configuring musl locale..."
    echo 'LANG=C.UTF-8' > /etc/locale.conf
    echo 'export LANG=C.UTF-8' > /etc/env.d/02locale
    env-update
    source /etc/profile
else
    info "Configuring locale: \${LOCALE}"
    echo "\${LOCALE} UTF-8" >> /etc/locale.gen
    locale-gen 2>/dev/null
    LOCALE_NUM=\$(eselect locale list | grep "\${LOCALE}" | head -n1 | awk -F'[][]' '{print \$2}')
    [ -n "\$LOCALE_NUM" ] && eselect locale set "\$LOCALE_NUM"
    env-update && source /etc/profile
fi

emerge --ask=n app-portage/cpuid2cpuflags
mkdir -p /etc/portage/package.use
echo "*/* \$(cpuid2cpuflags)" > /etc/portage/package.use/00cpu-flags
info "CPU flags written to /etc/portage/package.use/00cpu-flags:"
cat /etc/portage/package.use/00cpu-flags

echo 'ACCEPT_LICENSE="*"' >> /etc/portage/make.conf

if [ "\${USE_BINPKG}" = "yes" ]; then
    emerge -q --ask=n sys-kernel/linux-firmware
    emerge -q --ask=n sys-firmware/sof-firmware || warn "sof-firmware not available, skipping."
else
    emerge --ask=n sys-kernel/linux-firmware
    emerge --ask=n sys-firmware/sof-firmware || warn "sof-firmware not available, skipping."
fi

if [ "\${USE_BINPKG}" = "yes" ]; then
    emerge -q --ask=n sys-kernel/installkernel
else
    emerge --ask=n sys-kernel/installkernel
fi

info "Configuring dracut..."
mkdir -p /etc/dracut.conf.d
ROOT_UUID=\$(findmnt -n -o UUID /)
cat > /etc/dracut.conf.d/00-installkernel.conf <<EOF
kernel_cmdline=" root=UUID=\${ROOT_UUID} "
EOF

if [ "\${LIBC}" = "musl" ]; then
    if [ "\${INIT_SYSTEM}" = "openrc" ]; then
        echo 'sys-auth/pam_xdg ~amd64' > /etc/portage/package.accept_keywords/pam
        emerge -q --ask=n sys-apps/dbus pam_xdg
        echo 'session    optional    pam_xdg.so' >> /etc/pam.d/system-login
        rc-update add dbus default
    fi    
fi

if [ "\${USE_BINPKG}" = "yes" ]; then
    info "Installing gentoo-kernel-bin..."
    emerge -q --ask=n sys-kernel/gentoo-kernel-bin
else
    info "Installing gentoo-kernel-bin..."
    emerge --ask=n sys-kernel/gentoo-kernel-bin
fi

info "Installing NetworkManager..."

if [ "\${USE_BINPKG}" = "yes" ]; then
    emerge -q --ask=n net-misc/networkmanager
else
    emerge --ask=n net-misc/networkmanager
fi

if [ "\${INIT_SYSTEM}" = "openrc" ]; then
    rc-update add NetworkManager default
else
    systemctl enable NetworkManager
fi

if [ "\${INIT_SYSTEM}" = "openrc" ]; then
    info "Installing syslog-ng and cronie..."

    if [ "\${USE_BINPKG}" = "yes" ]; then
        emerge -q --ask=n app-admin/syslog-ng sys-process/cronie
    else
        emerge --ask=n app-admin/syslog-ng sys-process/cronie
    fi

    rc-update add syslog-ng default
    rc-update add cronie default
fi

if [ "\${USE_BINPKG}" = "yes" ]; then
    emerge -q --ask=n app-admin/sudo app-editors/vim
else
    emerge --ask=n app-admin/sudo app-editors/vim
fi

info "Installing GRUB..."

if [ "\${USE_BINPKG}" = "yes" ]; then
    emerge -q --ask=n sys-boot/grub --noreplace
else
    emerge --ask=n sys-boot/grub --noreplace
fi

if [ "\${BOOT_MODE}" = "uefi" ]; then
    info "Running grub-install (UEFI)..."
    grub-install --target=x86_64-efi --efi-directory=/efi --bootloader-id=Gentoo
else
    info "Running grub-install (BIOS) to \${GRUB_DISK}..."
    grub-install "\${GRUB_DISK}"
fi

info "Generating grub.cfg..."
grub-mkconfig -o /boot/grub/grub.cfg

if [ "\${INIT_SYSTEM}" = "systemd" ]; then
    info "Running systemd patches..."
    systemd-firstboot --hostname="\${NEW_HOSTNAME}" --locale="\${LOCALE}"
    systemd-machine-id-setup
fi

echo ""
info "============================================================"
info " Set the ROOT password:"
info "============================================================"
passwd

echo ""
echo -e "\${CYAN}[INPUT]\${NC} Would you like to create a new user? (y/n)"
read -rp "  Choice: " CREATE_USER

if [ "\${CREATE_USER}" = "y" ]; then
    echo -e "\${CYAN}[INPUT]\${NC} Enter the new username:"
    read -rp "  Username: " NEW_USER

    if [ -z "\${NEW_USER}" ]; then
        warn "No username entered,skipping user creation."
    else
        useradd -m -G wheel,audio,video -s /bin/bash "\${NEW_USER}"
        info "User '\${NEW_USER}' created and added to: wheel, audio, video."
        info "Set a password for '\${NEW_USER}':"
        passwd "\${NEW_USER}"

        mkdir -p /etc/sudoers.d
        echo '%wheel ALL=(ALL:ALL) ALL' > /etc/sudoers.d/10-wheel
        chmod 0440 /etc/sudoers.d/10-wheel

        info "User setup complete."
    fi
else
    info "Skipping user creation."
fi

echo ""
info "============================================================"
info " Installation complete!"
info "============================================================"
info " Exit the chroot and reboot:"
info ""
info "    exit"
info "    umount -R /mnt/gentoo"
info "    reboot"
info "============================================================"
CHROOT

chmod +x /mnt/gentoo/root/chroot-install.sh

info "============================================================"
info " ENTERING CHROOT"
info "============================================================"
echo ""

arch-chroot /mnt/gentoo /bin/bash /root/chroot-install.sh

info "============================================================"
info " CLEANUP"
info "============================================================"

rm -f /mnt/gentoo/root/chroot-install.sh

info "Unmounting filesystems..."
umount -R /mnt/gentoo 2>/dev/null

echo ""
info "============================================================"
info " All done! Remove your installation media and reboot."
info "============================================================"
YAGIS_BACKEND

cat > "$bundle_dir/installer-ui.py" <<'YAGIS_GUI'
"""Fullscreen GTK frontend for the original YAGIS shell installer."""

import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import sys
import traceback

GTK4 = sys.argv[1] == "4"
DIRECTORY = Path(__file__).resolve().parent

try:
    import gi

    gi.require_version("Gtk", "4.0" if GTK4 else "3.0")
    gi.require_version("Gdk", "4.0" if GTK4 else "3.0")
    gi.require_version("Vte", "3.91" if GTK4 else "2.91")
    from gi.repository import Gdk, Gio, GLib, Gtk, Vte
except (ImportError, ValueError) as error:
    sys.exit(f"Install PyGObject and matching GTK/VTE introspection libraries: {error}")

CSS = """
.shell { background: #f1edf8; color: #281e3a; }
.shell.dark { background: #191523; color: #f4edff; }
.sidebar { background: #34244f; color: #faf4ff; padding: 28px 24px; }
.brand { font-size: 24px; font-weight: bold; }
.sidebar-note { color: #ddd0ef; }
.content { padding: 24px 32px; }
.title { font-size: 34px; font-weight: bold; }
.section { font-size: 17px; font-weight: bold; }
.card { background: #fffcff; border: 1px solid #ded1ed;
        border-radius: 14px; padding: 16px 20px; }
.dark .card { background: #251e32; border-color: #49395e; }
.primary { background: #6a429f; color: white; border-radius: 8px; padding: 7px 16px; }
.error { color: #a32150; }
.dark .error { color: #ff9fbc; }
"""


def add(box, child, expand=False):
    if GTK4:
        if box.get_orientation() == Gtk.Orientation.VERTICAL:
            child.set_vexpand(expand)
        else:
            child.set_hexpand(expand)
        box.append(child)
    else:
        box.pack_start(child, expand, expand, 0)


def set_child(parent, child):
    if GTK4:
        parent.set_child(child)
    else:
        parent.add(child)


def style(widget, name):
    widget.get_style_context().add_class(name)


def label(text, css=None):
    widget = Gtk.Label(label=text, xalign=0)
    widget.set_line_wrap(True) if not GTK4 else widget.set_wrap(True)
    if css:
        style(widget, css)
    return widget


def column(spacing=10):
    return Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=spacing)


def choice(*items):
    widget = Gtk.ComboBoxText()
    for item in items:
        widget.append_text(item)
    widget.set_active(0)
    return widget


class Installer:
    def __init__(self, app):
        self.running = False
        self.window = Gtk.ApplicationWindow(application=app, title="YAGIS · Gentoo installer")
        self.window.connect("close-request" if GTK4 else "delete-event", lambda *_: self.running)
        self.shell = Gtk.Box(spacing=0)
        style(self.shell, "shell")
        set_child(self.window, self.shell)

        sidebar = column(14)
        style(sidebar, "sidebar")
        sidebar.set_size_request(215, -1)
        add(self.shell, sidebar)
        logo = Gtk.Image.new_from_file(str(DIRECTORY / "gentoo-signet.svg"))
        logo.set_tooltip_text("Gentoo Linux · gentoo.org")
        add(sidebar, logo)
        add(sidebar, label("YAGIS", "brand"))
        add(sidebar, label("Gentoo Linux installer", "sidebar-note"))
        self.stage = label("Configure installation", "section")
        add(sidebar, self.stage)
        add(sidebar, Gtk.Box(), True)
        theme = Gtk.ToggleButton(label="Dark mode")
        theme.connect("toggled", self.set_theme)
        add(sidebar, theme)
        self.close = Gtk.Button(label="Exit installer")
        self.close.connect("clicked", lambda *_: self.window.close())
        add(sidebar, self.close)

        self.pages = Gtk.Stack()
        add(self.shell, self.pages, True)
        self.build_setup()
        self.build_console()
        theme.set_active(True)

        self.window.fullscreen()
        if not GTK4:
            self.window.show_all()
        self.update_options()
        self.window.present()

    def build_setup(self):
        scroll = Gtk.ScrolledWindow()
        scroll.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC)
        self.pages.add_named(scroll, "setup")
        body = column(14)
        style(body, "content")
        if GTK4:
            scroll.set_child(body)
        else:
            scroll.add_with_viewport(body)
        add(body, label("Install Gentoo", "title"))
        add(body, label("Choose your system settings and verify the target mounts."))

        mounts = self.card(body, "Target & boot")
        add(mounts, label("Format and mount your partitions before continuing."))
        add(mounts, label("Root  /mnt/gentoo     ·     UEFI  /mnt/gentoo/efi"))
        self.ready = Gtk.CheckButton(label="My target partitions are mounted")
        add(mounts, self.ready)
        self.boot = choice("UEFI", "BIOS")
        self.row(mounts, "Boot mode", self.boot)
        self.disk = Gtk.Entry(placeholder_text="/dev/sda")
        self.disk_row = self.row(mounts, "GRUB disk", self.disk)
        self.bios_note = label("Use the whole disk. BIOS/GPT requires an unformatted, unmounted 1 MB BIOS boot partition.")
        add(mounts, self.bios_note)

        packages = self.card(body, "Base system & packages")
        self.init = choice("OpenRC", "systemd")
        self.libc = choice("glibc", "musl")
        self.row(packages, "Init system", self.init)
        self.row(packages, "C library", self.libc)
        self.binary = Gtk.CheckButton(label="Enable binary packages")
        self.optimized = Gtk.CheckButton(label="Use x86-64-v3 binary packages on compatible CPUs")
        add(packages, self.binary)
        add(packages, self.optimized)
        self.boot.connect("changed", self.update_options)
        self.libc.connect("changed", self.update_options)
        self.binary.connect("toggled", self.update_options)

        identity = self.card(body, "System identity")
        self.hostname = Gtk.Entry(placeholder_text="gentoo-desktop")
        self.locale = Gtk.Entry(placeholder_text="en_US.UTF-8")
        self.row(identity, "Hostname", self.hostname)
        self.row(identity, "Locale", self.locale)

        add(body, label("The next screen opens Links for the Stage 3 download and handles passwords and optional user creation."))
        self.error = label("", "error")
        add(body, self.error)
        install = Gtk.Button(label="Continue to Stage 3")
        style(install, "primary")
        install.set_halign(Gtk.Align.END)
        install.connect("clicked", self.start)
        add(body, install)

    def build_console(self):
        body = column(12)
        style(body, "content")
        self.pages.add_named(body, "console")
        add(body, label("Installation console", "title"))
        self.status = label("Follow the prompts below. Download the matching Stage 3 into /mnt/gentoo, then press q to leave Links.")
        add(body, self.status)
        self.terminal = Vte.Terminal()
        self.terminal.set_scrollback_lines(10000)
        self.terminal.connect("child-exited", self.finished)
        scroll = Gtk.ScrolledWindow()
        scroll.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC)
        set_child(scroll, self.terminal)
        add(body, scroll, True)

    def card(self, body, title):
        card = column(8)
        style(card, "card")
        add(body, card)
        add(card, label(title, "section"))
        return card

    def row(self, card, title, widget):
        row = Gtk.Box(spacing=10)
        caption = label(title)
        caption.set_size_request(125, -1)
        caption.set_mnemonic_widget(widget)
        add(row, caption)
        add(row, widget, True)
        add(card, row)
        return row

    def set_theme(self, button):
        dark = button.get_active()
        context = self.shell.get_style_context()
        if dark:
            context.add_class("dark")
        else:
            context.remove_class("dark")
        Gtk.Settings.get_default().set_property("gtk-application-prefer-dark-theme", dark)
        foreground, background = Gdk.RGBA(), Gdk.RGBA()
        foreground.parse("#f4edff" if dark else "#20172d")
        background.parse("#100d17" if dark else "#fffbff")
        self.terminal.set_colors(foreground, background, [])

    def update_options(self, *_):
        bios = self.boot.get_active() == 1
        self.disk_row.set_visible(bios)
        self.bios_note.set_visible(bios)
        self.optimized.set_visible(self.binary.get_active() and self.libc.get_active() == 0)

    def answers(self):
        for command in ("arch-chroot", "genfstab", "links", "mountpoint"):
            if not shutil.which(command):
                raise ValueError(f"Required live-system command is missing: {command}")
        if not self.ready.get_active():
            raise ValueError("Confirm that your target partitions are mounted.")
        bios = self.boot.get_active() == 1
        mounts = ["/mnt/gentoo"] if bios else ["/mnt/gentoo", "/mnt/gentoo/efi"]
        for mount in mounts:
            if subprocess.run(["mountpoint", "-q", mount]).returncode:
                raise ValueError(f"Mount {mount} before continuing.")
        answers = ["", "2" if bios else "1"]
        if bios:
            disk = self.disk.get_text().strip()
            try:
                is_block = stat.S_ISBLK(os.stat(disk).st_mode)
            except OSError:
                is_block = False
            if not is_block or not re.fullmatch(r"/dev/[a-zA-Z0-9._/+:-]+", disk):
                raise ValueError("Enter a valid block device under /dev for GRUB.")
            answers.append(disk)
        glibc = self.libc.get_active() == 0
        binary = self.binary.get_active()
        answers += [str(self.init.get_active() + 1), "1" if glibc else "2", "y" if binary else "n"]
        if binary and glibc:
            answers.append("y" if self.optimized.get_active() else "n")

        hostname = self.hostname.get_text().strip()
        locale = self.locale.get_text().strip()
        # The shell installer interpolates these values into a generated script.
        if not re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9.-]{0,252}", hostname):
            raise ValueError("Enter a hostname using letters, numbers, dots or hyphens.")
        if locale and not re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9_.@-]{0,127}", locale):
            raise ValueError("Enter a locale such as en_US.UTF-8 or leave it blank.")
        return ("\n".join(answers + [hostname, locale, ""]) + "\n").encode()

    def start(self, *_):
        try:
            answers = self.answers()
        except ValueError as error:
            self.error.set_text(str(error))
            return
        self.running = True
        self.close.set_sensitive(False)
        self.stage.set_text("Installation console")
        self.pages.set_visible_child_name("console")
        self.terminal.grab_focus()
        self.terminal.spawn_async(
            Vte.PtyFlags.DEFAULT, str(DIRECTORY), [str(DIRECTORY / "gentoo-install.sh")],
            None, GLib.SpawnFlags.DEFAULT, None, None, -1, None,
            self.spawned, answers,
        )

    def spawned(self, terminal, pid, error, answers):
        if error:
            self.running = False
            self.close.set_sensitive(True)
            self.status.set_text(f"Could not launch the installer: {error.message}")
            return
        terminal.feed_child(answers)

    def finished(self, terminal, status):
        self.running = False
        self.close.set_sensitive(True)
        code = os.waitstatus_to_exitcode(status)
        self.status.set_text("Installation finished. Remove the installation media and reboot."
                             if code == 0 else f"Installer exited with status {code}. See the console for details.")


def activate(app):
    provider = Gtk.CssProvider()
    provider.load_from_data(CSS.encode())
    if GTK4:
        Gtk.StyleContext.add_provider_for_display(Gdk.Display.get_default(), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION)
    else:
        Gtk.StyleContext.add_provider_for_screen(Gdk.Screen.get_default(), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION)
    app.installer = Installer(app)


if __name__ == "__main__":
    app = Gtk.Application(application_id="org.yagis.Installer", flags=Gio.ApplicationFlags.NON_UNIQUE)
    startup_failed = False

    def start_window(app):
        global startup_failed
        try:
            activate(app)
        except Exception:
            startup_failed = True
            traceback.print_exc()
            app.quit()

    app.connect("activate", start_window)
    status = app.run([sys.argv[0]])
    sys.exit(1 if startup_failed else status)
YAGIS_GUI

cat > "$bundle_dir/gentoo-signet.svg" <<'YAGIS_LOGO'
<svg xmlns="http://www.w3.org/2000/svg" width="72" height="72" viewBox="0 0 72 72">
  <title>Gentoo-inspired signet</title>
  <path fill="#d9c9f3" fill-rule="evenodd" d="M10 15C18 4 35 6 50 16c12 8 19 18 14 26-3 5-10 6-16 8-7 3-10 10-19 13-9 4-20 1-23-6-3-7 5-12 15-15C8 36 4 24 10 15Zm15 6c-4 3-1 8 4 11 5 3 12 4 15 0 3-4-1-8-6-11-5-3-10-3-13 0Z"/>
</svg>
YAGIS_LOGO

chmod +x "$bundle_dir/gentoo-install" "$bundle_dir/gentoo-install.sh"
"$bundle_dir/gentoo-install" "$@"
