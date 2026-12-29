#!/bin/sh
# Usage: ./setup.sh. Should work with bash, sh, zsh or fish
set -eu

IMAGE=kvwhonix
PROJECT_DIR=$(cd "$(dirname "$0")" && pwd)
WHONIX_DIR="$PROJECT_DIR/whonix"

# Stable release and key
WHONIX_VERSION_URL=https://www.whonix.org/wiki/api/version-stable
WHONIX_KEY_URL=https://www.whonix.org/keys/derivative.asc

# Whonix Project Signing Key https://www.whonix.org/wiki/Main/Project_Signing_Key
WHONIX_KEY_FINGERPRINT=916B8D99C38EAF5E8ADC7A2A8D66066A2EEACCDA

# Docker's default seccomp profile, pinned to seccomp/v0.3.0
# Ref: https://github.com/moby/profiles
SECCOMP_URL=https://raw.githubusercontent.com/moby/profiles/4b8214fc4971e06172938a1f1554ccff6647ee80/seccomp/default.json

info() { echo "[+] $*"; }
die() { echo "[-] $*" >&2; exit 1; }

# Check User Access
check_access() {
    info "Checking user access"
    [ "$(id -u)" -ne 0 ] || die "Run this script as your normal user, not as root."
    command -v sudo >/dev/null || die "sudo is required."
    sudo true || die "Your user needs sudo access."
    [ -n "${DISPLAY:-}" ] || die "DISPLAY is not set, a graphical session is required."
    XAUTHORITY="${XAUTHORITY:-$HOME/.Xauthority}"
    if [ ! -e "$XAUTHORITY" ]; then
        info "No X authority file, relying on user ID access"
        XAUTHORITY=""
    elif [ ! -r "$XAUTHORITY" ]; then
        die "Cannot read the X authority file: $XAUTHORITY"
    fi
}

# Check and load kernel modules
load_modules() {
    info "Checking kernel modules"
    if grep -qw vmx /proc/cpuinfo; then
        KVM_MODULE=kvm_intel
    elif grep -qw svm /proc/cpuinfo; then
        KVM_MODULE=kvm_amd
    else
        die "No Intel VT-x or AMD-V support found. Enable it in the BIOS/UEFI."
    fi

    [ -d "/sys/module/$KVM_MODULE" ] && return 0
    sudo modprobe "$KVM_MODULE" && return 0
    install_kernel_modules
    sudo modprobe "$KVM_MODULE" || die "Cannot load $KVM_MODULE. Reboot and run this script again."
}

install_kernel_modules() {
    detect_os
    case "$OS" in
        ubuntu) install_packages "linux-modules-$(uname -r)" ;;
        debian) install_packages "linux-image-$(uname -r)" ;;
        fedora) install_packages "kernel-modules-core-$(uname -r)" ;;
        arch) install_packages linux ;;
    esac
}

# Check nested virtualization
check_nested() {
    info "Checking nested virtualization"
    case "$(cat "/sys/module/$KVM_MODULE/parameters/nested")" in
        Y | 1) ;;
        *) die "Nested virtualization is disabled for $KVM_MODULE." ;;
    esac
}

# Check os and package manager
detect_os() {
    os_ids=$(. /etc/os-release && echo " $ID ${ID_LIKE:-} ")
    case "$os_ids" in
        *" ubuntu "*) OS=ubuntu PKG=apt ;;
        *" debian "*) OS=debian PKG=apt ;;
        *" fedora "*) OS=fedora PKG=yum ;;
        *" arch "*) OS=arch PKG=pacman ;;
        *) die "Unsupported OS:$os_ids" ;;
    esac
    info "Detected $OS, using $PKG"
}

install_packages() {
    info "Installing: $*"
    case "$PKG" in
        apt) sudo apt-get update && sudo apt-get install -y "$@" ;;
        yum) sudo yum install -y "$@" ;;
        pacman) sudo pacman -S --needed --noconfirm "$@" ;;
    esac
}

# Check and install dependencies
install_dependencies() {
    info "Checking dependencies"
    if command -v docker >/dev/null; then
        sudo systemctl start docker
        if sudo docker image inspect "$IMAGE" >/dev/null 2>&1; then
            die "An image called KVWhonix already exists. Remove it or run this command to start it 'docker start kvwhonix'"
        fi
    fi

    case "$PKG" in
        apt) docker_pkg=docker.io xz_pkg=xz-utils gpg_pkg=gnupg ;;
        yum) docker_pkg=moby-engine xz_pkg=xz gpg_pkg=gnupg2 ;;
        pacman) docker_pkg=docker xz_pkg=xz gpg_pkg=gnupg ;;
    esac

    missing=""
    command -v docker >/dev/null || missing="$missing $docker_pkg"
    docker buildx version >/dev/null 2>&1 || missing="$missing docker-buildx"
    command -v curl >/dev/null || missing="$missing curl"
    command -v tar >/dev/null || missing="$missing tar"
    command -v xz >/dev/null || missing="$missing $xz_pkg"
    command -v gpg >/dev/null || missing="$missing $gpg_pkg"

    [ -z "$missing" ] || install_packages $missing
    sudo systemctl start docker
}

# Check latest Whonix version
get_whonix_version() {
    WHONIX_VERSION=$(curl -fsSL "$WHONIX_VERSION_URL") || die "Cannot get the Whonix version from $WHONIX_VERSION_URL"
    case "$WHONIX_VERSION" in
        "" | *[!0-9.]*) die "Unexpected Whonix version: $WHONIX_VERSION" ;;
    esac
    WHONIX_FILE="Whonix-LXQt-$WHONIX_VERSION.Intel_AMD64.qcow2.libvirt.xz"
    WHONIX_URL="https://www.whonix.org/download/libvirt/$WHONIX_VERSION/$WHONIX_FILE"
}

download_whonix() {
    if [ -d "$WHONIX_DIR/images" ]; then
        info "Whonix images already present"
        return 0
    fi
    get_whonix_version
    info "Downloading Whonix $WHONIX_VERSION"
    mkdir -p "$WHONIX_DIR"
    cd "$WHONIX_DIR"
    [ -f "$WHONIX_FILE" ] || {
        curl -fL -C - -o "$WHONIX_FILE.part" "$WHONIX_URL"
        mv "$WHONIX_FILE.part" "$WHONIX_FILE"
    }
    curl -fsSL -o "$WHONIX_FILE.asc" "$WHONIX_URL.asc"
    curl -fsSL -o derivative.asc "$WHONIX_KEY_URL"
    verify_whonix

    info "Extracting Whonix (this takes a while)"
    rm -rf images.tmp
    mkdir images.tmp
    tar -xSf "$WHONIX_FILE" -C images.tmp
    mv images.tmp/Whonix-Gateway*.qcow2 images.tmp/Whonix-Gateway.qcow2
    mv images.tmp/Whonix-Workstation*.qcow2 images.tmp/Whonix-Workstation.qcow2
    mv images.tmp images
    cd "$PROJECT_DIR"
}

verify_whonix() {
    info "Verifying the OpenPGP signature"
    gpg_home=$(mktemp -d)
    # Check the key before importing it
    key_fingerprint=$(gpg --homedir "$gpg_home" --show-keys --with-colons derivative.asc |
        sed -n 's/^fpr:*\([0-9A-F]*\):.*/\1/p' | head -n 1)
    if [ "$key_fingerprint" != "$WHONIX_KEY_FINGERPRINT" ]; then
        rm -rf "$gpg_home"
        die "Wrong signing key: ${key_fingerprint:-none}. Expected $WHONIX_KEY_FINGERPRINT."
    fi
    gpg --homedir "$gpg_home" --quiet --import derivative.asc
    status=$(gpg --homedir "$gpg_home" --status-fd 1 --verify "$WHONIX_FILE.asc" "$WHONIX_FILE" 2>/dev/null) ||
        status=""
    rm -rf "$gpg_home"
    # VALIDSIG ends with the primary key fingerprint, NOTATION_DATA holds the signed file name
    # Ref: https://github.com/gpg/gnupg/blob/master/doc/DETAILS
    signature_error="Invalid signature. Delete $WHONIX_DIR/$WHONIX_FILE and try again."
    printf '%s\n' "$status" | grep -aq "^\[GNUPG:\] VALIDSIG .* $WHONIX_KEY_FINGERPRINT\$" ||
        die "$signature_error"
    printf '%s\n' "$status" | grep -aqF "NOTATION_DATA $WHONIX_FILE" ||
        die "$signature_error"
}

# Build Docker image
build_image() {
    info "Building the Docker image"
    sudo docker build -t "$IMAGE" - < "$PROJECT_DIR/DockerFile"
}

# Docker's default profile + system calls passt needs
create_seccomp_profile() {
    info "Creating the seccomp profile"
    curl -fsSL -o "$WHONIX_DIR/seccomp-default.json" "$SECCOMP_URL"
    passt_rule='{"names": ["unshare", "mount", "umount2", "pivot_root"], "action": "SCMP_ACT_ALLOW"},'
    sed "s/\"syscalls\": \[/&\n$passt_rule/" "$WHONIX_DIR/seccomp-default.json" > "$WHONIX_DIR/seccomp.json"
}

# Docker's default profile + mount and pivot_root for passt
load_apparmor_profile() {
    info "Loading the AppArmor profile"
    sudo apparmor_parser -r <<'EOF'
abi <abi/3.0>,
#include <tunables/global>

profile kvwhonix flags=(attach_disconnected,mediate_deleted) {
  #include <abstractions/base>

  network,
  deny network alg,
  deny network vsock,
  capability,
  file,
  umount,
  mount,
  pivot_root,

  deny @{PROC}/* w,
  deny @{PROC}/{[^1-9/],[^1-9/][^0-9/],[^1-9s/][^0-9y/][^0-9s/],[^1-9/][^0-9/][^0-9/][^0-9/]*}/** w,
  deny @{PROC}/sys/[^k]** w,
  deny @{PROC}/sys/kernel/{?,??,[^s][^h][^m]**} w,
  deny @{PROC}/sysrq-trigger rwklx,
  deny @{PROC}/kcore rwklx,

  deny /sys/[^f]*/** wklx,
  deny /sys/f[^s]*/** wklx,
  deny /sys/fs/[^c]*/** wklx,
  deny /sys/fs/c[^g]*/** wklx,
  deny /sys/fs/cg[^r]*/** wklx,
  deny /sys/firmware/** rwklx,
  deny /sys/devices/virtual/powercap/** rwklx,
  deny /sys/kernel/security/** rwklx,

  signal (receive) peer=unconfined,
  signal (receive) peer=runc,
  signal (receive) peer=crun,
  signal (send,receive) peer=kvwhonix,
  ptrace (trace,tracedby,read,readby) peer=kvwhonix,
}
EOF
}

start_container() {
    create_seccomp_profile
    set -- --security-opt seccomp="$WHONIX_DIR/seccomp.json"
    # AppArmor is used by Ubuntu and Debian
    if [ "$(cat /sys/module/apparmor/parameters/enabled 2>/dev/null)" = Y ]; then
        load_apparmor_profile
        set -- "$@" --security-opt apparmor=kvwhonix
    fi

    if [ -n "$XAUTHORITY" ]; then
        set -- "$@" --mount type=bind,src="$XAUTHORITY",dst=/host.Xauthority,ro
    fi

    info "Starting Whonix"

    sudo docker run --name "$IMAGE" \
        --sysctl kernel.shmmni=0 \
        --security-opt label=disable \
        "$@" \
        --device /dev/kvm \
        --mount type=bind,src=/tmp/.X11-unix,dst=/tmp/.X11-unix,ro \
        --mount type=bind,src="$WHONIX_DIR/images",dst=/images \
        --env KVM_GID="$(stat -c '%g' /dev/kvm)" \
        --env HOST_UID="$(id -u)" \
        --env HOST_GID="$(id -g)" \
        --env DISPLAY="$DISPLAY" \
        "$IMAGE"
}

check_access
load_modules
check_nested
detect_os
install_dependencies
download_whonix
build_image
start_container
