#!/bin/bash
set -Euo pipefail

# =============================================================================
# OKM - OMARCHY KERNEL MANAGER
# Manage and switch between different Linux kernels on Omarchy (Arch-based)
# =============================================================================

STATE_DIR="$HOME/.local/share/okm"
STATE_FILE="$STATE_DIR/kernel-state"
BINDINGS_CONFIG=""

# Kernel descriptions (for known kernels)
declare -A KERNEL_DESCRIPTIONS=(
  ["linux"]="Stock Arch kernel - stable and well-tested"
  ["linux-lts"]="Long Term Support - stable for production"
  ["linux-hardened"]="Security-focused with hardening patches"
  ["linux-zen"]="Low latency for desktop/gaming"
  ["linux-cachyos"]="CachyOS default - 1000Hz, Clang+ThinLTO"
  ["linux-cachyos-lto"]="CachyOS default - LTO variant"
  ["linux-cachyos-bore"]="BORE scheduler for gaming"
  ["linux-cachyos-bore-lto"]="BORE scheduler - LTO variant"
  ["linux-cachyos-bmq"]="BMQ scheduler (Project C)"
  ["linux-cachyos-bmq-lto"]="BMQ scheduler - LTO variant"
  ["linux-cachyos-deckify"]="For handhelds (Steam Deck, etc.)"
  ["linux-cachyos-deckify-lto"]="For handhelds - LTO variant"
  ["linux-cachyos-eevdf"]="Tweaked EEVDF for responsiveness"
  ["linux-cachyos-eevdf-lto"]="Tweaked EEVDF - LTO variant"
  ["linux-cachyos-lts"]="LTS with BORE scheduler"
  ["linux-cachyos-lts-lto"]="LTS with BORE - LTO variant"
  ["linux-cachyos-hardened"]="Hardened with BORE scheduler"
  ["linux-cachyos-hardened-lto"]="Hardened - LTO variant"
  ["linux-cachyos-rc"]="Mainline RC with latest features"
  ["linux-cachyos-rc-lto"]="Mainline RC - LTO variant"
  ["linux-cachyos-server"]="Tuned for server workloads (300Hz)"
  ["linux-cachyos-server-lto"]="Server tuned - LTO variant"
  ["linux-cachyos-rt-bore"]="Real-time preemption with BORE"
  ["linux-cachyos-rt-bore-lto"]="Real-time BORE - LTO variant"
)

# Kernel availability: pacman (official repos), cachyos, or aur
declare -A KERNEL_SOURCE=(
  ["linux"]="pacman"
  ["linux-lts"]="pacman"
  ["linux-hardened"]="pacman"
  ["linux-zen"]="pacman"
  ["linux-cachyos"]="cachyos"
  ["linux-cachyos-lto"]="cachyos"
  ["linux-cachyos-bore"]="cachyos"
  ["linux-cachyos-bore-lto"]="cachyos"
  ["linux-cachyos-bmq"]="cachyos"
  ["linux-cachyos-bmq-lto"]="cachyos"
  ["linux-cachyos-deckify"]="cachyos"
  ["linux-cachyos-deckify-lto"]="cachyos"
  ["linux-cachyos-eevdf"]="cachyos"
  ["linux-cachyos-eevdf-lto"]="cachyos"
  ["linux-cachyos-lts"]="cachyos"
  ["linux-cachyos-lts-lto"]="cachyos"
  ["linux-cachyos-hardened"]="cachyos"
  ["linux-cachyos-hardened-lto"]="cachyos"
  ["linux-cachyos-rc"]="cachyos"
  ["linux-cachyos-rc-lto"]="cachyos"
  ["linux-cachyos-server"]="cachyos"
  ["linux-cachyos-server-lto"]="cachyos"
  ["linux-cachyos-rt-bore"]="cachyos"
  ["linux-cachyos-rt-bore-lto"]="cachyos"
)

# Preferred display order for known kernels
KNOWN_KERNEL_ORDER=(
  "linux"
  "linux-lts"
  "linux-hardened"
  "linux-zen"
  "linux-cachyos"
  "linux-cachyos-bore"
  "linux-cachyos-eevdf"
  "linux-cachyos-bmq"
  "linux-cachyos-lts"
  "linux-cachyos-hardened"
  "linux-cachyos-server"
  "linux-cachyos-rt-bore"
  "linux-cachyos-deckify"
  "linux-cachyos-rc"
  "linux-cachyos-lto"
  "linux-cachyos-bore-lto"
  "linux-cachyos-eevdf-lto"
  "linux-cachyos-bmq-lto"
  "linux-cachyos-lts-lto"
  "linux-cachyos-hardened-lto"
  "linux-cachyos-server-lto"
  "linux-cachyos-rt-bore-lto"
  "linux-cachyos-deckify-lto"
  "linux-cachyos-rc-lto"
)

# =============================================================================
# HELPER FUNCTIONS
# =============================================================================

info() { echo "[*] $*"; }
err() { echo "[!] $*" >&2; }

die() {
  local msg="$1"; local code="${2:-1}"
  echo "FATAL: $msg" >&2
  exit "$code"
}

# Center output in terminal (matching WOPR_muilti_mon.sh style)
center_output() {
  local width=${1:-70}
  local term_width=$(tput cols)
  local padding=$(( (term_width - width) / 2 ))
  [[ $padding -lt 0 ]] && padding=0
  while IFS= read -r line; do
    printf "%${padding}s%s\n" "" "$line"
  done
}

check_package() {
  pacman -Qi "$1" &>/dev/null
}

check_dependencies() {
  command -v gum >/dev/null || die "gum is required. Install it with: sudo pacman -S gum"
  command -v pacman >/dev/null || die "pacman is required (are you on Arch?)"
  command -v curl >/dev/null || die "curl is required. Install it with: sudo pacman -S curl"
}

check_aur_helper() {
  if command -v yay >/dev/null 2>&1; then
    echo "yay"
    return 0
  elif command -v paru >/dev/null 2>&1; then
    echo "paru"
    return 0
  else
    return 1
  fi
}

# =============================================================================
# THEME DETECTION (matching WOPR_muilti_mon.sh)
# =============================================================================

detect_system_theme() {
  local omarchy_theme_dir="$HOME/.config/omarchy/current/theme"
  local ghostty_conf="$omarchy_theme_dir/ghostty.conf"

  # Default colors (fallback)
  local accent_color="6"      # Cyan (ANSI color 6)
  local border_color="7"      # White/light gray
  local cursor_color="6"      # Cyan

  # Read colors from Omarchy ghostty theme if available
  if [[ -f "$ghostty_conf" ]]; then
    # Extract accent color (use palette 6 or 2 as accent - typically cyan/green)
    local palette_6=$(grep "^palette = 6=" "$ghostty_conf" 2>/dev/null | cut -d'=' -f3 | tr -d ' #')
    local palette_2=$(grep "^palette = 2=" "$ghostty_conf" 2>/dev/null | cut -d'=' -f3 | tr -d ' #')

    if [[ -n "$palette_6" ]]; then
      # Convert hex to gum color (use the hex directly)
      accent_color="#$palette_6"
      cursor_color="#$palette_6"
    elif [[ -n "$palette_2" ]]; then
      accent_color="#$palette_2"
      cursor_color="#$palette_2"
    fi

    # Get foreground color for borders
    local fg_color=$(grep "^foreground = " "$ghostty_conf" 2>/dev/null | cut -d'=' -f2 | tr -d ' ')
    if [[ -n "$fg_color" ]]; then
      border_color="$fg_color"
    fi
  fi

  # Set gum environment variables to match theme
  export GUM_CHOOSE_CURSOR_FOREGROUND="$cursor_color"
  export GUM_CHOOSE_SELECTED_FOREGROUND="$accent_color"
  export GUM_STYLE_BORDER_FOREGROUND="$border_color"
  export GUM_SPIN_SPINNER_FOREGROUND="$accent_color"
}

# Detect terminal emulator, its class, and title flag
detect_terminal() {
  TERMINAL_CMD="ghostty"
  TERMINAL_CLASS="com.mitchellh.ghostty"

  if ! command -v ghostty >/dev/null 2>&1; then
    if command -v kitty >/dev/null 2>&1; then
      TERMINAL_CMD="kitty"
      TERMINAL_CLASS="kitty"
    elif command -v alacritty >/dev/null 2>&1; then
      TERMINAL_CMD="alacritty"
      TERMINAL_CLASS="Alacritty"
    elif command -v foot >/dev/null 2>&1; then
      TERMINAL_CMD="foot"
      TERMINAL_CLASS="foot"
    else
      TERMINAL_CMD="xterm"
      TERMINAL_CLASS="XTerm"
    fi
  fi
}

detect_bindings_config() {
  # Primary path used on all target systems
  local primary="$HOME/.config/hypr/bindings.conf"
  if [[ -f "$primary" ]]; then
    BINDINGS_CONFIG="$primary"
    return 0
  fi

  # Fallbacks in case a system differs from the expected layout
  for location in "$HOME/.config/hypr/keybinds.conf" "$HOME/.config/hypr/hyprland.conf"; do
    if [[ -f "$location" ]]; then
      BINDINGS_CONFIG="$location"
      return 0
    fi
  done

  err "Expected Hyprland config at $primary but it was not found."
  die "Could not find Hyprland config (looked in ~/.config/hypr/)"
}

# =============================================================================
# BOOT PARTITION SPACE MANAGEMENT
# =============================================================================

BOOT_MOUNT="/boot"
SNAPPER_SYNC_CONF="/etc/limine-snapper-sync.conf"

# Get boot partition usage percentage (integer)
get_boot_usage_percent() {
  df --output=pcent "$BOOT_MOUNT" 2>/dev/null | tail -1 | tr -dc '0-9'
}

# Get boot partition available space in MiB
get_boot_available_mib() {
  local avail_kb
  avail_kb=$(df --output=avail "$BOOT_MOUNT" 2>/dev/null | tail -1 | tr -dc '0-9')
  echo $(( avail_kb / 1024 ))
}

# Get boot partition total size in MiB
get_boot_total_mib() {
  local total_kb
  total_kb=$(df --output=size "$BOOT_MOUNT" 2>/dev/null | tail -1 | tr -dc '0-9')
  echo $(( total_kb / 1024 ))
}

# Get boot partition used space in MiB
get_boot_used_mib() {
  local used_kb
  used_kb=$(df --output=used "$BOOT_MOUNT" 2>/dev/null | tail -1 | tr -dc '0-9')
  echo $(( used_kb / 1024 ))
}

# Get the limine-snapper-sync boot usage limit (default 85%)
get_snapper_limit_percent() {
  if [[ -f "$SNAPPER_SYNC_CONF" ]]; then
    local limit
    limit=$(grep -E '^LIMIT_USAGE_PERCENT=' "$SNAPPER_SYNC_CONF" 2>/dev/null | cut -d'=' -f2 | tr -dc '0-9')
    if [[ -n "$limit" ]]; then
      echo "$limit"
      return
    fi
  fi
  echo "85"
}

# Estimate space needed for a kernel install in MiB
# Based on average initramfs (~255M) + vmlinuz (~17M) + snapper copy (~272M)
estimate_kernel_install_mib() {
  # Base kernel files
  local kernel_files_mib=275
  # If limine-snapper-sync is installed, it will copy kernel files for snapshots
  if pacman -Qq limine-snapper-sync &>/dev/null; then
    echo $(( kernel_files_mib * 2 ))
  else
    echo "$kernel_files_mib"
  fi
}

# Get size of limine-snapper-sync history cache in MiB
get_snapper_history_mib() {
  local history_dir
  for dir in "$BOOT_MOUNT"/*/limine_history; do
    if [[ -d "$dir" ]]; then
      local size_kb
      size_kb=$(du -sk "$dir" 2>/dev/null | cut -f1)
      echo $(( size_kb / 1024 ))
      return
    fi
  done
  echo "0"
}

# Get size of old limine.conf backup files in MiB
get_limine_backups_mib() {
  local total=0
  for f in "$BOOT_MOUNT"/limine.conf.bak.* "$BOOT_MOUNT"/limine.conf.old; do
    if [[ -f "$f" ]]; then
      local size_kb
      size_kb=$(du -sk "$f" 2>/dev/null | cut -f1)
      total=$(( total + size_kb ))
    fi
  done
  echo $(( total / 1024 ))
}

# Clean up boot partition: remove limine history cache and old config backups
cleanup_boot_space() {
  local freed=0

  # Clean limine-snapper-sync history cache
  for dir in "$BOOT_MOUNT"/*/limine_history; do
    if [[ -d "$dir" ]]; then
      local size_before
      size_before=$(du -sk "$dir" 2>/dev/null | cut -f1)
      info "Cleaning limine-snapper-sync history ($(( size_before / 1024 ))M)..."
      sudo rm -rf "$dir" && freed=$(( freed + size_before / 1024 ))
    fi
  done

  # Clean old limine.conf backups (keep only the most recent one)
  local -a backups=()
  for f in "$BOOT_MOUNT"/limine.conf.bak.*; do
    [[ -f "$f" ]] && backups+=("$f")
  done
  if [[ ${#backups[@]} -gt 1 ]]; then
    # Sort and remove all but newest
    local newest
    newest=$(printf '%s\n' "${backups[@]}" | sort -r | head -1)
    for f in "${backups[@]}"; do
      if [[ "$f" != "$newest" ]]; then
        local size_kb
        size_kb=$(du -sk "$f" 2>/dev/null | cut -f1)
        sudo rm -f "$f" && freed=$(( freed + size_kb / 1024 ))
      fi
    done
  fi

  # Remove limine.conf.old if it exists
  if [[ -f "$BOOT_MOUNT/limine.conf.old" ]]; then
    local size_kb
    size_kb=$(du -sk "$BOOT_MOUNT/limine.conf.old" 2>/dev/null | cut -f1)
    sudo rm -f "$BOOT_MOUNT/limine.conf.old" && freed=$(( freed + size_kb / 1024 ))
  fi

  echo "$freed"
}

# Pre-install boot space check. Returns 0 if OK, 1 if not enough space.
# Sets BOOT_SPACE_MSG with a human-readable message.
check_boot_space_for_install() {
  local kernel="$1"
  local available_mib
  local total_mib
  local used_percent
  local needed_mib
  local snapper_limit

  available_mib=$(get_boot_available_mib)
  total_mib=$(get_boot_total_mib)
  used_percent=$(get_boot_usage_percent)
  needed_mib=$(estimate_kernel_install_mib)
  snapper_limit=$(get_snapper_limit_percent)

  # Calculate what percentage the partition would be at after install
  local used_mib
  used_mib=$(get_boot_used_mib)
  local projected_used=$(( used_mib + needed_mib ))
  local projected_percent=$(( projected_used * 100 / total_mib ))

  if [[ $available_mib -lt $needed_mib ]]; then
    BOOT_SPACE_MSG="Not enough space on $BOOT_MOUNT: ${available_mib}M available, ~${needed_mib}M needed"
    return 1
  elif [[ $projected_percent -ge $snapper_limit ]] && pacman -Qq limine-snapper-sync &>/dev/null; then
    BOOT_SPACE_MSG="Install would push $BOOT_MOUNT to ~${projected_percent}% (snapper limit: ${snapper_limit}%)"
    return 1
  fi

  BOOT_SPACE_MSG="OK: ${available_mib}M available, ~${needed_mib}M needed"
  return 0
}

# =============================================================================
# KERNEL DETECTION (IMPROVED - NO HARDCODED FALLBACK)
# =============================================================================

# Get all installed kernel packages from pacman
get_all_installed_kernel_packages() {
  # Query pacman for all packages matching linux kernel patterns
  # This catches: linux, linux-lts, linux-hardened, linux-zen, linux-cachyos-*, etc.
  # Filter out non-kernel packages (-headers, -nvidia*, -zfs, -virtualbox, -docs)
  pacman -Qq 2>/dev/null | grep -E '^linux(-lts|-hardened|-zen|-cachyos.*|-liquorix|-xanmod.*)?$' | grep -vE -- '-(headers|nvidia|zfs|virtualbox|docs)' || true
}

# Find a kernel package via boot file ownership (fallback detection)
find_running_kernel_package() {
  # Strategy 1: Check common kernel image paths in /boot
  local boot_paths=(
    "/boot/vmlinuz-linux"
    "/boot/vmlinuz-linux-lts"
    "/boot/vmlinuz-linux-hardened"
    "/boot/vmlinuz-linux-zen"
    "/boot/vmlinuz-linux-cachyos"
    "/boot/vmlinuz-linux-cachyos-lto"
    "/boot/vmlinuz-linux-cachyos-bore"
    "/boot/vmlinuz-linux-cachyos-bore-lto"
    "/boot/vmlinuz-linux-cachyos-bmq"
    "/boot/vmlinuz-linux-cachyos-bmq-lto"
    "/boot/vmlinuz-linux-cachyos-deckify"
    "/boot/vmlinuz-linux-cachyos-deckify-lto"
    "/boot/vmlinuz-linux-cachyos-eevdf"
    "/boot/vmlinuz-linux-cachyos-eevdf-lto"
    "/boot/vmlinuz-linux-cachyos-lts"
    "/boot/vmlinuz-linux-cachyos-lts-lto"
    "/boot/vmlinuz-linux-cachyos-hardened"
    "/boot/vmlinuz-linux-cachyos-hardened-lto"
    "/boot/vmlinuz-linux-cachyos-rc"
    "/boot/vmlinuz-linux-cachyos-rc-lto"
    "/boot/vmlinuz-linux-cachyos-server"
    "/boot/vmlinuz-linux-cachyos-server-lto"
    "/boot/vmlinuz-linux-cachyos-rt-bore"
    "/boot/vmlinuz-linux-cachyos-rt-bore-lto"
  )

  for kpath in "${boot_paths[@]}"; do
    if [[ -f "$kpath" ]]; then
      local owner
      owner=$(pacman -Qo "$kpath" 2>/dev/null | awk '{print $5}' || echo "")
      if [[ -n "$owner" ]]; then
        echo "$owner"
        return 0
      fi
    fi
  done

  # Strategy 2: Check for UKI (Unified Kernel Images) under /efi or /boot/EFI
  local uki_paths=(
    "/efi/EFI/Linux/"*.efi
    "/boot/EFI/Linux/"*.efi
    "/efi/EFI/BOOT/"*.efi
  )

  for uki_pattern in "${uki_paths[@]}"; do
    for uki_file in $uki_pattern; do
      # Skip if glob didn't match (literal pattern string remains)
      [[ -e "$uki_file" ]] || continue
      if [[ -f "$uki_file" ]]; then
        local owner
        owner=$(pacman -Qo "$uki_file" 2>/dev/null | awk '{print $5}' || echo "")
        if [[ -n "$owner" ]]; then
          echo "$owner"
          return 0
        fi
      fi
    done
  done

  # Strategy 3: Use glob pattern to find any vmlinuz-* in /boot
  for vmlinuz in /boot/vmlinuz-*; do
    # Skip if glob didn't match (literal pattern string remains)
    [[ -e "$vmlinuz" ]] || continue
    if [[ -f "$vmlinuz" ]]; then
      local owner
      owner=$(pacman -Qo "$vmlinuz" 2>/dev/null | awk '{print $5}' || echo "")
      if [[ -n "$owner" ]]; then
        echo "$owner"
        return 0
      fi
    fi
  done

  # If all else fails, return empty string (caller will handle)
  echo ""
}

detect_current_kernel() {
  local current_kernel_release
  current_kernel_release=$(uname -r)

  # Try to detect from uname -r pattern first (fast path)
  # Check CachyOS variants (most specific first, check LTO variants too)
  if [[ "$current_kernel_release" == *"cachyos"*"rt-bore"*"lto"* ]]; then
    echo "linux-cachyos-rt-bore-lto"
    return 0
  elif [[ "$current_kernel_release" == *"cachyos"*"rt-bore"* ]]; then
    echo "linux-cachyos-rt-bore"
    return 0
  elif [[ "$current_kernel_release" == *"cachyos"*"deckify"*"lto"* ]]; then
    echo "linux-cachyos-deckify-lto"
    return 0
  elif [[ "$current_kernel_release" == *"cachyos"*"deckify"* ]]; then
    echo "linux-cachyos-deckify"
    return 0
  elif [[ "$current_kernel_release" == *"cachyos"*"hardened"*"lto"* ]]; then
    echo "linux-cachyos-hardened-lto"
    return 0
  elif [[ "$current_kernel_release" == *"cachyos"*"hardened"* ]]; then
    echo "linux-cachyos-hardened"
    return 0
  elif [[ "$current_kernel_release" == *"cachyos"*"server"*"lto"* ]]; then
    echo "linux-cachyos-server-lto"
    return 0
  elif [[ "$current_kernel_release" == *"cachyos"*"server"* ]]; then
    echo "linux-cachyos-server"
    return 0
  elif [[ "$current_kernel_release" == *"cachyos"*"bore"*"lto"* ]]; then
    echo "linux-cachyos-bore-lto"
    return 0
  elif [[ "$current_kernel_release" == *"cachyos"*"bore"* ]]; then
    echo "linux-cachyos-bore"
    return 0
  elif [[ "$current_kernel_release" == *"cachyos"*"bmq"*"lto"* ]]; then
    echo "linux-cachyos-bmq-lto"
    return 0
  elif [[ "$current_kernel_release" == *"cachyos"*"bmq"* ]]; then
    echo "linux-cachyos-bmq"
    return 0
  elif [[ "$current_kernel_release" == *"cachyos"*"eevdf"*"lto"* ]]; then
    echo "linux-cachyos-eevdf-lto"
    return 0
  elif [[ "$current_kernel_release" == *"cachyos"*"eevdf"* ]]; then
    echo "linux-cachyos-eevdf"
    return 0
  elif [[ "$current_kernel_release" == *"cachyos"*"lts"*"lto"* ]]; then
    echo "linux-cachyos-lts-lto"
    return 0
  elif [[ "$current_kernel_release" == *"cachyos"*"lts"* ]]; then
    echo "linux-cachyos-lts"
    return 0
  elif [[ "$current_kernel_release" == *"cachyos"*"rc"*"lto"* ]]; then
    echo "linux-cachyos-rc-lto"
    return 0
  elif [[ "$current_kernel_release" == *"cachyos"*"rc"* ]]; then
    echo "linux-cachyos-rc"
    return 0
  elif [[ "$current_kernel_release" == *"cachyos"*"lto"* ]]; then
    echo "linux-cachyos-lto"
    return 0
  elif [[ "$current_kernel_release" == *"cachyos"* ]]; then
    echo "linux-cachyos"
    return 0
  # Check other kernel types
  elif [[ "$current_kernel_release" == *"zen"* ]]; then
    echo "linux-zen"
    return 0
  elif [[ "$current_kernel_release" == *"lts"* ]]; then
    echo "linux-lts"
    return 0
  elif [[ "$current_kernel_release" == *"hardened"* ]]; then
    echo "linux-hardened"
    return 0
  fi

  # Query pacman for the running kernel's package
  local running_pkg
  running_pkg=$(find_running_kernel_package)

  if [[ -n "$running_pkg" ]]; then
    echo "$running_pkg"
    return 0
  fi

  # Last resort: return first installed kernel package
  local first_kernel
  first_kernel=$(get_all_installed_kernel_packages | head -n1)
  if [[ -n "$first_kernel" ]]; then
    echo "$first_kernel"
    return 0
  fi

  # Absolute last resort if no kernels detected (shouldn't happen)
  echo "unknown"
}

get_installed_kernels() {
  get_all_installed_kernel_packages
}

is_kernel_installed() {
  check_package "$1"
}

get_kernel_description() {
  local kernel="$1"
  if [[ -n "${KERNEL_DESCRIPTIONS[$kernel]:-}" ]]; then
    echo "${KERNEL_DESCRIPTIONS[$kernel]}"
  else
    echo "Custom or third-party kernel"
  fi
}

get_kernel_source() {
  local kernel="$1"
  echo "${KERNEL_SOURCE[$kernel]:-unknown}"
}

# =============================================================================
# STATE MANAGEMENT
# =============================================================================

init_state() {
  if [[ ! -f "$STATE_FILE" ]]; then
    local current_kernel
    current_kernel=$(detect_current_kernel)

    # Verify the detected kernel is actually installed
    if [[ "$current_kernel" == "unknown" ]] || ! check_package "$current_kernel"; then
      err "Warning: Could not reliably detect current kernel package"
      # Try to find ANY installed kernel
      local any_kernel
      any_kernel=$(get_all_installed_kernel_packages | head -n1)
      if [[ -n "$any_kernel" ]]; then
        current_kernel="$any_kernel"
        info "Using '$current_kernel' as original kernel"
      else
        die "No kernel packages found on system - cannot initialize state"
      fi
    fi

    mkdir -p "$STATE_DIR"
    cat > "$STATE_FILE" <<STATE
ORIGINAL_KERNEL=$current_kernel
INITIALIZED_DATE=$(date +%Y-%m-%d)
STATE

    info "Initialized kernel state - original kernel: $current_kernel"
  fi
}

get_original_kernel() {
  if [[ -f "$STATE_FILE" ]]; then
    # shellcheck source=/dev/null
    source "$STATE_FILE"
    echo "${ORIGINAL_KERNEL:-}"
  else
    echo ""
  fi
}

# =============================================================================
# CACHYOS REPOSITORY SETUP
# =============================================================================

# Fetch the latest package filename from CachyOS repository
fetch_latest_cachyos_package() {
  local package_prefix="$1"
  local repo_url="https://mirror.cachyos.org/repo/x86_64/cachyos/"

  # Fetch the repo index and find the latest package
  local latest_pkg
  latest_pkg=$(curl -s "$repo_url" | grep -oP "${package_prefix}-[0-9]+-[0-9]+-any\.pkg\.tar\.zst" | sort -V | tail -n1)

  if [[ -z "$latest_pkg" ]]; then
    # Fallback: try harder with a more flexible pattern
    latest_pkg=$(curl -s "$repo_url" | grep -oP "${package_prefix}[^\"]*\.pkg\.tar\.zst" | head -n1)
  fi

  echo "$latest_pkg"
}

setup_cachyos_repo() {
  # Check if CachyOS repo already exists
  if grep -q "\[cachyos\]" /etc/pacman.conf 2>/dev/null; then
    info "CachyOS repository already configured"
    return 0
  fi

  echo ""
  echo "════════════════════════════════════════════════════════════════"
  echo "  ⚠  SYSTEM UPDATE REQUIRED"
  echo "════════════════════════════════════════════════════════════════"
  echo ""
  echo "  Adding a new repository requires a full system update to avoid"
  echo "  partial upgrade conflicts (Arch best practice)."
  echo ""
  echo "  This will run: sudo pacman -Syu"
  echo ""
  echo "════════════════════════════════════════════════════════════════"
  echo ""

  read -p "Proceed with system upgrade before adding CachyOS repo? [Y/n]: " -n 1 -r
  echo

  if [[ ! $REPLY =~ ^[Nn]$ ]]; then
    info "Upgrading system..."
    sudo pacman -Syu || die "System upgrade failed"
  else
    err "WARNING: Skipping system upgrade - this may cause package conflicts"
    read -p "Continue anyway? [y/N]: " -n 1 -r
    echo
    if [[ ! $REPLY =~ ^[Yy]$ ]]; then
      die "CachyOS repository setup cancelled"
    fi
  fi

  info "Setting up CachyOS repository..."

  # Install cachyos-keyring and add repository
  sudo pacman-key --recv-keys F3B607488DB35A47 --keyserver keyserver.ubuntu.com || die "Failed to receive CachyOS key"
  sudo pacman-key --lsign-key F3B607488DB35A47 || die "Failed to sign CachyOS key"

  # Fetch latest package versions dynamically
  info "Fetching latest CachyOS package versions..."

  local keyring_pkg
  local mirrorlist_pkg
  keyring_pkg=$(fetch_latest_cachyos_package "cachyos-keyring")
  mirrorlist_pkg=$(fetch_latest_cachyos_package "cachyos-mirrorlist")

  if [[ -z "$keyring_pkg" ]] || [[ -z "$mirrorlist_pkg" ]]; then
    err "Failed to fetch latest package versions, falling back to known versions..."
    keyring_pkg="cachyos-keyring-20240331-1-any.pkg.tar.zst"
    mirrorlist_pkg="cachyos-mirrorlist-22-1-any.pkg.tar.zst"
  else
    info "Found latest versions: $keyring_pkg, $mirrorlist_pkg"
  fi

  # Download and install cachyos keyring and mirrorlist (use /tmp without changing cwd)
  curl -Lo "/tmp/$keyring_pkg" "https://mirror.cachyos.org/repo/x86_64/cachyos/$keyring_pkg" || die "Failed to download cachyos-keyring"
  curl -Lo "/tmp/$mirrorlist_pkg" "https://mirror.cachyos.org/repo/x86_64/cachyos/$mirrorlist_pkg" || die "Failed to download cachyos-mirrorlist"

  sudo pacman -U --noconfirm "/tmp/$keyring_pkg" "/tmp/$mirrorlist_pkg" || die "Failed to install CachyOS packages"
  rm -f "/tmp/$keyring_pkg" "/tmp/$mirrorlist_pkg"

  # Add CachyOS repository to pacman.conf
  if ! grep -q "\[cachyos\]" /etc/pacman.conf; then
    info "Adding CachyOS repository to pacman.conf..."
    sudo tee -a /etc/pacman.conf > /dev/null <<'REPO'

# CachyOS repository - added by OKM
[cachyos]
Include = /etc/pacman.d/cachyos-mirrorlist
REPO
  fi

  # Update package database (safe now since we did -Syu above)
  sudo pacman -Sy || die "Failed to update package database"

  info "CachyOS repository configured successfully"
}

# =============================================================================
# BOOTLOADER MANAGEMENT
# =============================================================================

update_bootloader() {
  info "Updating bootloader configuration..."

  # Update GRUB if it exists
  if command -v grub-mkconfig >/dev/null 2>&1 && [[ -f /boot/grub/grub.cfg ]]; then
    info "Detected GRUB - regenerating config..."
    sudo grub-mkconfig -o /boot/grub/grub.cfg || err "GRUB update may have failed"
  fi

  # Update systemd-boot if it exists
  if [[ -d /boot/loader ]]; then
    info "Detected systemd-boot - entries should auto-update"
  fi

  # Detect Limine
  local limine_detected=false
  for lpath in /boot/limine.conf /boot/limine/limine.conf /efi/limine.conf; do
    if [[ -f "$lpath" ]]; then
      limine_detected=true
      info "Detected Limine - boot entries managed by OKM"
      break
    fi
  done

  # If no bootloader detected, warn the user
  if ! command -v grub-mkconfig >/dev/null 2>&1 && [[ ! -d /boot/loader ]] && [[ "$limine_detected" == false ]]; then
    err "Could not detect bootloader - you may need to update it manually"
  fi
}

# =============================================================================
# KERNEL BOOT FILE SETUP (mkinitcpio preset + vmlinuz + initramfs)
# =============================================================================

ensure_kernel_boot_files() {
  local kernel="$1"

  # Find the installed kernel's module directory and version
  local kver=""
  local vmlinuz_src=""
  for moddir in /usr/lib/modules/*; do
    [[ -d "$moddir" ]] || continue
    local dirname
    dirname=$(basename "$moddir")
    # Match module dir to kernel package name via pkgbase
    if [[ -f "$moddir/pkgbase" ]]; then
      local pkgbase
      pkgbase=$(< "$moddir/pkgbase")
      if [[ "$pkgbase" == "$kernel" ]]; then
        kver="$dirname"
        vmlinuz_src="$moddir/vmlinuz"
        break
      fi
    fi
  done

  if [[ -z "$kver" || ! -f "$vmlinuz_src" ]]; then
    err "Could not find kernel image for $kernel in /usr/lib/modules/"
    return 1
  fi

  info "Found $kernel version: $kver"

  # 1. Copy vmlinuz to /boot if missing
  local vmlinuz_dest="/boot/vmlinuz-${kernel}"
  if [[ ! -f "$vmlinuz_dest" ]]; then
    info "Copying kernel image to $vmlinuz_dest..."
    sudo cp "$vmlinuz_src" "$vmlinuz_dest" || die "Failed to copy vmlinuz to /boot"
  fi

  # 2. Create mkinitcpio preset if missing
  local preset_file="/etc/mkinitcpio.d/${kernel}.preset"
  if [[ ! -f "$preset_file" ]]; then
    info "Creating mkinitcpio preset for $kernel..."
    sudo tee "$preset_file" > /dev/null <<PRESET
# mkinitcpio preset file for the '$kernel' package - created by OKM

#ALL_config="/etc/mkinitcpio.conf"
ALL_kver="/boot/vmlinuz-${kernel}"

PRESETS=('default')

default_image="/boot/initramfs-${kernel}.img"
PRESET
  fi

  # 3. Generate initramfs if missing
  local initramfs="/boot/initramfs-${kernel}.img"
  if [[ ! -f "$initramfs" ]]; then
    info "Generating initramfs for $kernel..."
    sudo mkinitcpio -p "$kernel" || die "Failed to generate initramfs for $kernel"
  fi

  # Verify everything is in place
  if [[ -f "$vmlinuz_dest" && -f "$initramfs" ]]; then
    info "Boot files ready: $vmlinuz_dest, $initramfs"
  else
    err "Warning: Some boot files may be missing for $kernel"
    [[ ! -f "$vmlinuz_dest" ]] && err "  Missing: $vmlinuz_dest"
    [[ ! -f "$initramfs" ]] && err "  Missing: $initramfs"
    return 1
  fi
}

# =============================================================================
# LIMINE BOOTLOADER MANAGEMENT
# =============================================================================

get_limine_config() {
  for lpath in /boot/limine.conf /boot/limine/limine.conf /efi/limine.conf; do
    if [[ -f "$lpath" ]]; then
      echo "$lpath"
      return 0
    fi
  done
  return 1
}

add_limine_entry() {
  local kernel="$1"
  local config
  config=$(get_limine_config) || return 0

  # Skip if entry already exists (anchor to end-of-line to avoid substring matches)
  if grep -q "kernel-id=${kernel}$" "$config" 2>/dev/null; then
    info "Limine entry for $kernel already exists"
    return 0
  fi

  # Extract cmdline from existing entry (shallow indent = top-level kernel)
  local cmdline
  cmdline=$(grep -m1 '^[[:space:]]\{1,4\}cmdline:' "$config" | sed 's/^[[:space:]]*cmdline:[[:space:]]*//')
  if [[ -z "$cmdline" ]]; then
    err "Could not extract cmdline from Limine config - add boot entry manually"
    return 1
  fi

  local description
  description=$(get_kernel_description "$kernel")

  # Build entry in a temp file
  local tmpfile
  tmpfile=$(mktemp) || die "Failed to create temp file"
  printf '\n  //%s\n  comment: %s\n  comment: kernel-id=%s\n  protocol: linux\n  kernel_path: boot():/vmlinuz-%s\n  cmdline: %s\n  module_path: boot():/initramfs-%s.img\n' \
    "$kernel" "$description" "$kernel" "$kernel" "$cmdline" "$kernel" > "$tmpfile"

  # Backup config
  sudo cp "$config" "${config}.bak.$(date +%s)"

  # Find insertion point: before Snapshots section or after last shallow module_path
  local insert_line=""
  if grep -qn '//Snapshots' "$config" 2>/dev/null; then
    local snap_line
    snap_line=$(grep -n '//Snapshots' "$config" | head -1 | cut -d: -f1)
    insert_line=$((snap_line - 1))
    # Walk back past blank lines
    while [[ $insert_line -gt 0 ]]; do
      local lc
      lc=$(sed -n "${insert_line}p" "$config")
      if [[ -n "$lc" && ! "$lc" =~ ^[[:space:]]*$ ]]; then
        break
      fi
      insert_line=$((insert_line - 1))
    done
  else
    insert_line=$(grep -n '^[[:space:]]\{1,4\}module_path:' "$config" | tail -1 | cut -d: -f1)
  fi

  if [[ -n "$insert_line" && "$insert_line" -gt 0 ]]; then
    sudo sed -i "${insert_line}r ${tmpfile}" "$config"
  else
    cat "$tmpfile" | sudo tee -a "$config" > /dev/null
  fi

  rm -f "$tmpfile"
  info "Added Limine boot entry for $kernel"
}

remove_limine_entry() {
  local kernel="$1"
  local config
  config=$(get_limine_config) || return 0

  if ! grep -q "kernel-id=${kernel}$" "$config" 2>/dev/null; then
    return 0
  fi

  sudo cp "$config" "${config}.bak.$(date +%s)"

  local tmpfile
  tmpfile=$(mktemp) || die "Failed to create temp file"

  awk -v kernel="${kernel}" '
    BEGIN { skip = 0; entry = "//" kernel }
    {
      if (skip) {
        if (/^[[:space:]]*\/\//) { skip = 0; print }
        else if (/^[[:space:]]*$/) { skip = 0 }
        next
      }
      stripped = $0
      gsub(/^[[:space:]]+/, "", stripped)
      gsub(/[[:space:]]+$/, "", stripped)
      if (stripped == entry) { skip = 1; next }
      print
    }
  ' "$config" > "$tmpfile"

  if [[ -s "$tmpfile" ]]; then
    sudo cp "$tmpfile" "$config"
  else
    err "Failed to process Limine config - keeping original"
    rm -f "$tmpfile"
    return 1
  fi

  rm -f "$tmpfile"
  info "Removed Limine boot entry for $kernel"
}

# =============================================================================
# COMPANION PACKAGE DETECTION (NVIDIA drivers, etc.)
# =============================================================================

# Detect NVIDIA driver packages for a given kernel and return equivalent
# package names for a target kernel.
# CachyOS pattern: {kernel}-nvidia-open, {kernel}-nvidia
# Stock Arch pattern: nvidia-open, nvidia-open-lts, nvidia-dkms, etc.
get_companion_packages() {
  local source_kernel="$1"
  local target_kernel="$2"
  local -a companions=()

  # Check CachyOS-style per-kernel nvidia packages on the source kernel
  for suffix in "-nvidia-open" "-nvidia"; do
    if pacman -Qq "${source_kernel}${suffix}" &>/dev/null; then
      local target_pkg="${target_kernel}${suffix}"
      # Verify the target package actually exists in repos before suggesting it
      if pacman -Si "$target_pkg" &>/dev/null; then
        companions+=("$target_pkg")
      fi
    fi
  done

  # If no per-kernel nvidia found, check for DKMS nvidia (works with any kernel, no action needed)
  # Also check stock Arch naming (nvidia-open, nvidia-open-lts, etc.) - these are kernel-specific
  # but follow a different naming convention; DKMS variants handle themselves automatically.

  if [[ ${#companions[@]} -gt 0 ]]; then
    echo "${companions[*]}"
  fi
}

# =============================================================================
# KERNEL INSTALLATION
# =============================================================================

install_kernel() {
  local kernel="$1"
  local original_kernel
  original_kernel=$(get_original_kernel)

  # Check if already installed
  if is_kernel_installed "$kernel"; then
    # Ensure boot files and Limine entry exist even if kernel package is already installed
    local boot_ok=true
    ensure_kernel_boot_files "$kernel" || boot_ok=false
    add_limine_entry "$kernel" || err "Could not add Limine boot entry for $kernel"
    clear
    echo ""
    if [[ "$boot_ok" == true ]]; then
      gum style --align center --width 70 --border normal --padding "1 2" "Kernel Already Installed" | center_output 74
      echo ""
      gum style --align center --width 70 "$kernel is already installed and available in your bootloader." | center_output 70
      echo ""
      gum style --align center --width 70 --faint "To use it, reboot and select it from the boot menu." | center_output 70
    else
      gum style --align center --width 70 --border normal --padding "1 2" "⚠  Boot Files Missing" | center_output 74
      echo ""
      gum style --align center --width 70 "$kernel is installed but boot files could not be set up." | center_output 70
      echo ""
      gum style --align center --width 70 --faint "Check that sudo is available and /boot is writable." | center_output 70
    fi
    echo ""
    read -p "Press Enter to continue..."
    return 0
  fi

  # Show installation confirmation
  clear
  echo ""
  gum style --align center --width 70 --border double --padding "1 2" $'Kernel Installation\n\n'"$kernel" | center_output 74
  echo ""

  local description
  description=$(get_kernel_description "$kernel")
  gum style --align center --width 70 --bold "$description" | center_output 70
  echo ""
  gum style --align center --width 70 "Your stock kernel ($original_kernel) will be kept as a safe fallback." | center_output 70
  echo ""
  gum style --align center --width 70 --faint "After installation, reboot and select the new kernel from boot menu." | center_output 70
  echo ""

  # Calculate padding for confirm
  local term_width=$(tput cols)
  local confirm_width=40
  local confirm_pad=$(( (term_width - confirm_width) / 2 ))
  [[ $confirm_pad -lt 0 ]] && confirm_pad=0
  local confirm_pad_str=$(printf "%${confirm_pad}s" "")

  local choice
  choice=$(gum choose --height 6 \
    "${confirm_pad_str}Yes - Install $kernel" \
    "${confirm_pad_str}No - Cancel") || return 0

  if [[ "$choice" != *"Yes"* ]]; then
    return 0
  fi

  # Pre-install boot space check
  if ! check_boot_space_for_install "$kernel"; then
    clear
    echo ""
    gum style --align center --width 70 --border double --padding "1 2" $'Boot Partition Space Warning\n\n'"$BOOT_SPACE_MSG" | center_output 74
    echo ""

    local history_mib
    history_mib=$(get_snapper_history_mib)
    local backups_mib
    backups_mib=$(get_limine_backups_mib)
    local cleanable=$(( history_mib + backups_mib ))

    if [[ $cleanable -gt 0 ]]; then
      gum style --align center --width 70 "Reclaimable space on /boot:" | center_output 70
      [[ $history_mib -gt 0 ]] && gum style --align center --width 70 "  Snapshot history cache: ${history_mib}M" | center_output 70
      [[ $backups_mib -gt 0 ]] && gum style --align center --width 70 "  Old config backups:     ${backups_mib}M" | center_output 70
      echo ""

      local cleanup_choice
      cleanup_choice=$(gum choose --height 6 \
        "${confirm_pad_str}Yes - Clean up and retry" \
        "${confirm_pad_str}No - Cancel installation") || return 0

      if [[ "$cleanup_choice" == *"Yes"* ]]; then
        local freed
        freed=$(cleanup_boot_space)
        info "Freed ${freed}M on /boot"
        echo ""

        # Re-check after cleanup
        if ! check_boot_space_for_install "$kernel"; then
          gum style --align center --width 70 --border normal --padding "1 2" $'Still Not Enough Space\n\n'"$BOOT_SPACE_MSG" | center_output 74
          echo ""
          gum style --align center --width 70 --faint "Consider removing an unused kernel first, or resizing /boot manually." | center_output 70
          echo ""
          read -p "Press Enter to continue..."
          return 0
        fi
        info "Space check passed after cleanup!"
        echo ""
      else
        return 0
      fi
    else
      gum style --align center --width 70 --faint "No reclaimable space found. Consider removing an unused kernel" | center_output 70
      gum style --align center --width 70 --faint "or resizing /boot manually." | center_output 70
      echo ""
      read -p "Press Enter to continue..."
      return 0
    fi
  fi

  # Determine how to install the kernel
  local source
  source=$(get_kernel_source "$kernel")

  case "$source" in
    "cachyos")
      setup_cachyos_repo
      ;;
    "aur")
      # Check for AUR helper
      local aur_helper
      if ! aur_helper=$(check_aur_helper); then
        clear
        echo ""
        gum style --align center --width 70 --border double --padding "1 2" "⚠  AUR Helper Required" | center_output 74
        echo ""
        gum style --align center --width 70 "$kernel is an AUR package and requires an AUR helper." | center_output 70
        echo ""
        gum style --align center --width 70 "Please install 'yay' or 'paru' first:" | center_output 70
        gum style --align center --width 70 --faint "  sudo pacman -S yay" | center_output 70
        echo ""
        read -p "Press Enter to continue..."
        return 1
      fi
      ;;
    "unknown")
      # Unknown source - try pacman first, may fail
      err "Warning: Unknown package source for $kernel, attempting pacman install..."
      ;;
  esac

  # Install kernel and headers
  clear
  echo ""
  info "Installing $kernel and ${kernel}-headers..."
  echo ""

  case "$source" in
    "aur")
      local aur_helper
      aur_helper=$(check_aur_helper) || die "AUR helper (yay/paru) not found"
      "$aur_helper" -S --needed --noconfirm "$kernel" "${kernel}-headers" || die "Failed to install $kernel"
      ;;
    *)
      sudo pacman -S --needed --noconfirm "$kernel" "${kernel}-headers" || die "Failed to install $kernel"
      ;;
  esac

  # Install companion packages (NVIDIA drivers, etc.) to match the running kernel's setup
  local companion_pkgs
  companion_pkgs=$(get_companion_packages "$original_kernel" "$kernel")
  if [[ -n "$companion_pkgs" ]]; then
    info "Installing companion packages: $companion_pkgs"
    case "$source" in
      "aur")
        local aur_helper
        aur_helper=$(check_aur_helper) || true
        if [[ -n "$aur_helper" ]]; then
          $aur_helper -S --needed --noconfirm $companion_pkgs || err "Warning: Some companion packages failed to install"
        fi
        ;;
      *)
        sudo pacman -S --needed --noconfirm $companion_pkgs || err "Warning: Some companion packages failed to install"
        ;;
    esac
  fi

  # Ensure kernel boot files exist (vmlinuz in /boot, mkinitcpio preset, initramfs)
  ensure_kernel_boot_files "$kernel" || die "Failed to set up boot files for $kernel"

  # Update bootloader
  update_bootloader

  # Add Limine boot entry if using Limine
  add_limine_entry "$kernel" || err "Could not add Limine boot entry (add manually if needed)"

  # Show success message
  clear
  echo ""
  gum style --align center --width 70 --border double --padding "1 2" "✓ Installation Complete" | center_output 74
  echo ""
  gum style --align center --width 70 "$kernel has been installed successfully!" | center_output 70
  echo ""
  gum style --align center --width 70 --bold "IMPORTANT: Reboot to use the new kernel" | center_output 70
  echo ""
  gum style --align center --width 70 --faint "Select it from your bootloader menu on next boot." | center_output 70
  echo ""
  read -p "Press Enter to continue..."
}

# =============================================================================
# KERNEL REMOVAL
# =============================================================================

remove_kernels_interactive() {
  local original_kernel
  original_kernel=$(get_original_kernel)

  # Get list of ALL installed kernels
  local installed_kernels=()
  while IFS= read -r kernel; do
    # Skip the original kernel - it cannot be removed
    if [[ "$kernel" != "$original_kernel" ]]; then
      installed_kernels+=("$kernel")
    fi
  done < <(get_installed_kernels)

  if [[ ${#installed_kernels[@]} -eq 0 ]]; then
    clear
    echo ""
    gum style --align center --width 70 --border normal --padding "1 2" "No Extra Kernels Found" | center_output 74
    echo ""
    gum style --align center --width 70 "Only your stock kernel ($original_kernel) is installed." | center_output 70
    echo ""
    gum style --align center --width 70 --faint "There are no additional kernels to remove." | center_output 70
    echo ""
    read -p "Press Enter to continue..."
    return 0
  fi

  # Show removal menu
  clear
  echo ""
  gum style --align center --width 70 --border double --padding "1 2" "Remove Extra Kernels" | center_output 74
  echo ""
  gum style --align center --width 70 "Select a kernel to remove:" | center_output 70
  echo ""
  gum style --align center --width 70 --faint "Stock kernel ($original_kernel) is protected and cannot be removed." | center_output 70
  echo ""

  # Build options for gum choose
  local -a options=()
  local term_width=$(tput cols)
  local menu_width=70
  local menu_pad=$(( (term_width - menu_width) / 2 ))
  [[ $menu_pad -lt 0 ]] && menu_pad=0
  local pad_str=$(printf "%${menu_pad}s" "")

  for kernel in "${installed_kernels[@]}"; do
    local description
    description=$(get_kernel_description "$kernel")
    local formatted_option=$(printf "%-26s │  %s" "$kernel" "$description")
    options+=("${pad_str}${formatted_option}")
  done

  # Add cancel option
  options+=("${pad_str}$(printf "%-26s │  %s" "← Cancel" "Return to menu")")

  # Single-select: arrow to kernel, press Enter to pick it
  local selected
  selected=$(gum choose --height $((${#options[@]} + 4)) "${options[@]}") || return 0

  if [[ -z "$selected" ]]; then
    return 0
  fi

  # Extract kernel name (before │)
  local kernel_name
  kernel_name=$(echo "$selected" | sed 's/^[[:space:]]*//' | sed 's/[[:space:]]*│.*//' | xargs)

  if [[ -z "$kernel_name" || "$kernel_name" == "← Cancel" ]]; then
    return 0
  fi

  local -a kernels_to_remove=("$kernel_name")

  # Confirm removal
  clear
  echo ""
  gum style --align center --width 70 --border double --padding "1 2" "⚠  Confirm Kernel Removal" | center_output 74
  echo ""
  gum style --align center --width 70 --bold "The following kernels will be removed:" | center_output 70
  echo ""
  for kernel in "${kernels_to_remove[@]}"; do
    gum style --align center --width 70 "  • $kernel" | center_output 70
  done
  echo ""
  gum style --align center --width 70 --faint "Your stock kernel ($original_kernel) will remain installed." | center_output 70
  echo ""

  local confirm_pad=$(( (term_width - 40) / 2 ))
  [[ $confirm_pad -lt 0 ]] && confirm_pad=0
  local confirm_pad_str=$(printf "%${confirm_pad}s" "")

  local choice
  choice=$(gum choose --height 6 \
    "${confirm_pad_str}Yes - Remove $kernel_name" \
    "${confirm_pad_str}No - Cancel") || return 0

  if [[ "$choice" != *"Yes"* ]]; then
    return 0
  fi

  # Remove selected kernels
  clear
  echo ""
  info "Removing selected kernels..."
  echo ""

  for kernel in "${kernels_to_remove[@]}"; do
    # Build removal package list — include the kernel plus all packages that depend on it
    # (e.g., headers, nvidia drivers, zfs modules, etc.)
    local -a pkgs=("$kernel")
    local req_by
    req_by=$(pacman -Qi "$kernel" 2>/dev/null | grep '^Required By' | sed 's/Required By[[:space:]]*://')
    if [[ -n "$req_by" && "$req_by" != *"None"* ]]; then
      for dep in $req_by; do
        [[ -n "$dep" ]] && pkgs+=("$dep")
      done
    fi

    info "Removing: ${pkgs[*]}"

    # Use -Rns to also remove unneeded dependencies
    sudo pacman -Rns --noconfirm "${pkgs[@]}" || \
      sudo pacman -R --noconfirm "${pkgs[@]}" || \
      err "Failed to remove $kernel"

    # Clean up boot files that OKM or mkinitcpio created (not owned by pacman)
    sudo rm -f "/boot/vmlinuz-${kernel}" 2>/dev/null
    sudo rm -f "/boot/initramfs-${kernel}.img" 2>/dev/null
    sudo rm -f "/boot/initramfs-${kernel}-fallback.img" 2>/dev/null
    sudo rm -f "/etc/mkinitcpio.d/${kernel}.preset" 2>/dev/null

    # Remove Limine boot entry if using Limine
    remove_limine_entry "$kernel" || err "Could not remove Limine entry for $kernel"
  done

  # Update bootloader
  update_bootloader

  # Clean up boot partition space after removal
  local freed
  freed=$(cleanup_boot_space)
  if [[ $freed -gt 0 ]]; then
    info "Cleaned up ${freed}M of old boot files"
  fi

  # Show success message
  local boot_avail boot_used_pct
  boot_avail=$(get_boot_available_mib)
  boot_used_pct=$(get_boot_usage_percent)

  clear
  echo ""
  gum style --align center --width 70 --border double --padding "1 2" "✓ Removal Complete" | center_output 74
  echo ""
  gum style --align center --width 70 "Selected kernels have been removed successfully." | center_output 70
  echo ""
  gum style --align center --width 70 "Stock kernel ($original_kernel) remains as your fallback." | center_output 70
  echo ""
  gum style --align center --width 70 --faint "Boot partition: ${boot_used_pct}% used, ${boot_avail}M free" | center_output 70
  echo ""
  read -p "Press Enter to continue..."
}

# =============================================================================
# STATUS DISPLAY
# =============================================================================

show_kernel_status() {
  local current_kernel
  local original_kernel
  local kernel_version

  current_kernel=$(detect_current_kernel)
  original_kernel=$(get_original_kernel)
  kernel_version=$(uname -r)

  clear
  echo ""
  gum style --align center --width 70 --border double --padding "1 2" "Current Kernel Status" | center_output 74
  echo ""

  # Current running kernel
  gum style --align center --width 70 --bold "Currently Running:" | center_output 70
  gum style --align center --width 70 "  Package: $current_kernel" | center_output 70
  gum style --align center --width 70 "  Version: $kernel_version" | center_output 70
  echo ""

  # Original/stock kernel
  gum style --align center --width 70 --bold "Stock Kernel (Protected):" | center_output 70
  gum style --align center --width 70 "  $original_kernel" | center_output 70
  echo ""

  # Installed kernels (DYNAMIC - shows ALL installed kernels, not just known ones)
  gum style --align center --width 70 --bold "Installed Kernels:" | center_output 70
  local installed_kernels
  installed_kernels=$(get_installed_kernels)

  if [[ -z "$installed_kernels" ]]; then
    gum style --align center --width 70 --faint "  (none detected)" | center_output 70
  else
    while IFS= read -r kernel; do
      local marker=""
      [[ "$kernel" == "$current_kernel" ]] && marker="← currently running"
      [[ "$kernel" == "$original_kernel" ]] && marker="$marker [protected]"
      gum style --align center --width 70 "  • $kernel $marker" | center_output 70
    done <<< "$installed_kernels"
  fi
  echo ""

  # Boot partition usage
  local boot_used_pct boot_avail boot_total boot_used snapper_limit
  boot_used_pct=$(get_boot_usage_percent)
  boot_avail=$(get_boot_available_mib)
  boot_total=$(get_boot_total_mib)
  boot_used=$(get_boot_used_mib)
  snapper_limit=$(get_snapper_limit_percent)

  gum style --align center --width 70 --bold "Boot Partition ($BOOT_MOUNT):" | center_output 70
  gum style --align center --width 70 "  Used: ${boot_used}M / ${boot_total}M (${boot_used_pct}%)  Free: ${boot_avail}M" | center_output 70

  # Show warning if close to snapper limit
  if pacman -Qq limine-snapper-sync &>/dev/null; then
    if [[ $boot_used_pct -ge $snapper_limit ]]; then
      gum style --align center --width 70 --foreground 1 "  WARNING: Over snapper limit (${snapper_limit}%) - snapshots disabled" | center_output 70
    elif [[ $boot_used_pct -ge $(( snapper_limit - 10 )) ]]; then
      gum style --align center --width 70 --foreground 3 "  Approaching snapper limit (${snapper_limit}%)" | center_output 70
    fi

    local history_mib
    history_mib=$(get_snapper_history_mib)
    if [[ $history_mib -gt 0 ]]; then
      gum style --align center --width 70 --faint "  Snapshot cache: ${history_mib}M (reclaimable)" | center_output 70
    fi
  fi
  echo ""

  read -p "Press Enter to continue..."
}

# =============================================================================
# KERNEL INSTALLATION MENU
# =============================================================================

show_install_menu() {
  clear
  echo ""
  gum style --align center --width 70 --border double --padding "1 2" "Install / Manage Kernels" | center_output 74
  echo ""
  gum style --align center --width 70 "Select a kernel to install:" | center_output 70
  echo ""

  # Build menu options combining known kernels and installed unknowns
  local -a display_kernels=()
  local -a seen_kernels=()

  # First add known kernels in preferred order (only if they're available)
  for kernel in "${KNOWN_KERNEL_ORDER[@]}"; do
    local source
    source=$(get_kernel_source "$kernel")

    # Skip if kernel source is unknown (not configured)
    if [[ "$source" == "unknown" ]]; then
      continue
    fi

    # Check if AUR packages should be shown
    if [[ "$source" == "aur" ]]; then
      # Only show AUR packages if AUR helper is available
      if ! check_aur_helper >/dev/null 2>&1; then
        continue
      fi
    fi

    display_kernels+=("$kernel")
    seen_kernels+=("$kernel")
  done

  # Then add any installed kernels not in the known list (e.g., custom Omarchy kernels)
  while IFS= read -r kernel; do
    local already_seen=false
    for seen in "${seen_kernels[@]}"; do
      if [[ "$kernel" == "$seen" ]]; then
        already_seen=true
        break
      fi
    done
    if [[ "$already_seen" == false ]]; then
      display_kernels+=("$kernel")
    fi
  done < <(get_installed_kernels)

  local -a options=()
  local term_width=$(tput cols)
  local menu_width=70
  local menu_pad=$(( (term_width - menu_width) / 2 ))
  [[ $menu_pad -lt 0 ]] && menu_pad=0
  local pad_str=$(printf "%${menu_pad}s" "")

  for kernel in "${display_kernels[@]}"; do
    local status=""
    if is_kernel_installed "$kernel"; then
      status="[INSTALLED]"
    fi
    local description
    description=$(get_kernel_description "$kernel")
    local formatted_option=$(printf "%-26s │  %s %s" "$kernel" "$description" "$status")
    options+=("${pad_str}${formatted_option}")
  done

  # Add back option
  options+=("${pad_str}$(printf "%-26s │  %s" "← Back to Main Menu" "Return to menu")")

  local choice
  choice=$(gum choose --height $((${#options[@]} + 4)) "${options[@]}") || return 0

  if [[ -z "$choice" ]]; then
    return 0
  fi

  # Extract kernel name (before │)
  local kernel_name=$(echo "$choice" | sed 's/^[[:space:]]*//' | sed 's/[[:space:]]*│.*//' | xargs)

  if [[ "$kernel_name" == "← Back to Main Menu" ]]; then
    return 0
  fi

  install_kernel "$kernel_name"
}

# =============================================================================
# MAIN MENU
# =============================================================================

show_main_menu() {
  clear
  echo ""

  # W.O.P.R style title (matching WOPR_muilti_mon.sh)
  gum style --align center --width 70 --border double --padding "1 2" $'OKM - OMARCHY KERNEL MANAGER\n\nShall we tweak the kernel?' | center_output 74
  echo ""

  # Initialize padding for menu (matching WOPR_muilti_mon.sh)
  local term_width=$(tput cols)
  local menu_width=70
  local menu_pad=$(( (term_width - menu_width) / 2 ))
  [[ $menu_pad -lt 0 ]] && menu_pad=0
  local pad_str=$(printf "%${menu_pad}s" "")

  # Main menu options (matching WOPR_muilti_mon.sh format with padded entries and │ separator)
  local choice
  choice=$(gum choose --height 12 \
    "${pad_str}$(printf "%-32s │  %s" "View current kernel status" "Show current kernel info")" \
    "${pad_str}$(printf "%-32s │  %s" "Install or manage kernels" "Add linux-zen, linux-cachyos, etc")" \
    "${pad_str}$(printf "%-32s │  %s" "Revert to stock / clean up" "Remove extra kernels")" \
    "${pad_str}$(printf "%-32s │  %s" "Exit" "Quit the Kernel Manager")") || return 1

  # Extract the menu choice (before │)
  local menu_choice=$(echo "$choice" | sed 's/^[[:space:]]*//' | sed 's/[[:space:]]*│.*//' | xargs)

  case "$menu_choice" in
    "View current kernel status")
      show_kernel_status
      return 0
      ;;
    "Install or manage kernels")
      show_install_menu
      return 0
      ;;
    "Revert to stock / clean up")
      remove_kernels_interactive
      return 0
      ;;
    "Exit")
      return 1
      ;;
    *)
      return 0
      ;;
  esac
}

# =============================================================================
# CLEANUP OLD INSTALLATIONS
# =============================================================================

cleanup_old_installation() {
  local old_installed_path="/usr/local/bin/omarchy-kernel-manager.sh"
  local new_installed_path="/usr/local/bin/okm"
  local old_desktop_file="$HOME/.local/share/applications/omarchy-kernel-manager.desktop"
  local new_desktop_file="$HOME/.local/share/applications/okm.desktop"
  local hypr_config="${BINDINGS_CONFIG:-$HOME/.config/hypr/hyprland.conf}"
  local fallback_hypr="$HOME/.config/hypr/hyprland.conf"

  info "Cleaning up any previous installation..."

  # Remove old window rules from Hyprland config (if any exist from old versions)
  cleanup_hypr_rules "$hypr_config"
  if [[ "$fallback_hypr" != "$hypr_config" ]]; then
    cleanup_hypr_rules "$fallback_hypr"
  fi

  # Remove old desktop entries (both old and new names)
  if [[ -f "$old_desktop_file" ]]; then
    info "Removing old omarchy-kernel-manager desktop entry..."
    rm -f "$old_desktop_file"
  fi
  if [[ -f "$new_desktop_file" ]]; then
    info "Removing old OKM desktop entry..."
    rm -f "$new_desktop_file"
  fi

  # Remove old scripts (requires sudo)
  if [[ -f "$old_installed_path" ]]; then
    info "Removing old omarchy-kernel-manager.sh script..."
    sudo rm -f "$old_installed_path" || err "Failed to remove old script (continuing anyway)"
  fi
  if [[ -f "$new_installed_path" ]]; then
    info "Removing old okm script..."
    sudo rm -f "$new_installed_path" || err "Failed to remove old script (continuing anyway)"
  fi

  info "✓ Cleanup complete"
  info "Note: OKM installs a Hyprland keybinding (Super+Shift+K) with window rules."
}

# Add Hyprland keybinding for OKM (Super+Shift+K) and matching window rules
configure_okm_binding() {
  local hypr_config="${BINDINGS_CONFIG:-$HOME/.config/hypr/bindings.conf}"
  [[ -f "$hypr_config" ]] || { err "Hyprland bindings config not found at $hypr_config"; return 1; }

  # Avoid duplicate injection
  if grep -q "# OKM bindings - added by OKM installer" "$hypr_config" 2>/dev/null; then
    info "OKM keybinding already present in $hypr_config"
    return 0
  fi

  # Detect bind style
  local bind_style="bindd"
  if ! grep -q "^bindd[[:space:]]*=" "$hypr_config" 2>/dev/null; then
    if grep -q "^bind[[:space:]]*=" "$hypr_config" 2>/dev/null; then
      bind_style="bind"
    fi
  fi

  # Detect preferred terminal and build launch command with --title for window rule targeting
  local launch_cmd=""

  if command -v ghostty >/dev/null 2>&1; then
    launch_cmd="ghostty --title=OKM -e /usr/local/bin/okm"
  elif command -v kitty >/dev/null 2>&1; then
    launch_cmd="kitty -T OKM -e /usr/local/bin/okm"
  elif command -v alacritty >/dev/null 2>&1; then
    launch_cmd="alacritty --title OKM -e /usr/local/bin/okm"
  elif command -v foot >/dev/null 2>&1; then
    launch_cmd="foot --title=OKM /usr/local/bin/okm"
  else
    launch_cmd="xterm -T OKM -e /usr/local/bin/okm"
  fi

  info "Adding OKM keybinding to $hypr_config (Super+Shift+K)"
  {
    echo ""
    echo "# OKM bindings - added by OKM installer"
    echo 'windowrule = match:title ^OKM$, float on'
    echo 'windowrule = match:title ^OKM$, size 800 600'
    echo 'windowrule = match:title ^OKM$, center on'
    echo 'windowrule = match:title ^OKM$, pin on'
    if [[ "$bind_style" == "bindd" ]]; then
      echo "bindd = SUPER SHIFT, K, OKM, exec, $launch_cmd"
    else
      echo "bind = SUPER SHIFT, K, exec, $launch_cmd"
    fi
    echo "# End OKM bindings"
  } >> "$hypr_config" || { err "Failed to append OKM bindings to $hypr_config"; return 1; }

  hyprctl reload >/dev/null 2>&1 || info "Hyprland reload may have failed; relog if binds inactive."
}

# Remove any previously added OKM/Omarchy Kernel Manager Hyprland window rules
cleanup_hypr_rules() {
  local hypr_config="$1"
  [[ -f "$hypr_config" ]] || return 0

  # Create backup before modifying (with timestamp to avoid conflicts)
  local backup_file="${hypr_config}.bak.$(date +%s)"
  cp "$hypr_config" "$backup_file" || {
    err "Warning: Failed to create backup of $hypr_config"
    return 1
  }

  # Remove the block between our markers (handles both old and new names)
  sed -i '/# Omarchy Kernel Manager window rules/,/# End Omarchy Kernel Manager window rules/d' "$hypr_config" || {
    err "Error modifying $hypr_config - restoring backup"
    mv "$backup_file" "$hypr_config"
    return 1
  }
  sed -i '/# OKM window rules/,/# End OKM window rules/d' "$hypr_config" || {
    err "Error modifying $hypr_config - restoring backup"
    mv "$backup_file" "$hypr_config"
    return 1
  }

  # Remove stray rules from legacy versions that used class-based matching
  sed -i '/windowrulev2.*Omarchy Kernel Manager/d' "$hypr_config" || {
    err "Error modifying $hypr_config - restoring backup"
    mv "$backup_file" "$hypr_config"
    return 1
  }
  sed -i '/windowrule.*Omarchy Kernel Manager/d' "$hypr_config" || {
    err "Error modifying $hypr_config - restoring backup"
    mv "$backup_file" "$hypr_config"
    return 1
  }

  # Remove OKM binding block if present (Super+Shift+K)
  sed -i '/# OKM bindings - added by OKM installer/,/# End OKM bindings/d' "$hypr_config" || {
    err "Error modifying $hypr_config - restoring backup"
    mv "$backup_file" "$hypr_config"
    return 1
  }

  # Verify the file is still valid (non-empty)
  if [[ ! -s "$hypr_config" ]]; then
    err "Error: $hypr_config became empty - restoring backup"
    mv "$backup_file" "$hypr_config"
    return 1
  fi

  # Keep only the most recent backup (delete older ones to avoid clutter)
  find "$(dirname "$hypr_config")" -name "$(basename "$hypr_config").bak.*" -type f | sort -r | tail -n +6 | xargs rm -f 2>/dev/null || true

  return 0
}

# =============================================================================
# MAIN EXECUTION
# =============================================================================

main() {
  # Check dependencies
  check_dependencies

  # Detect terminal emulator/class/title flag
  detect_terminal

  # Locate Hyprland config to modify (matches WOPR detection)
  detect_bindings_config

  # Auto-install on first run if not already installed
  local installed_path="/usr/local/bin/okm"
  local old_installed_path="/usr/local/bin/omarchy-kernel-manager.sh"
  local current_script="$(realpath "$0")"

  # Check if we're running from the installed location
  if [[ "$current_script" != "$installed_path" ]]; then
    # Running from a different location (Downloads, etc.) - offer to install/update
    echo ""
    echo "════════════════════════════════════════════════════════════════"

    if [[ -f "$installed_path" ]] || [[ -f "$old_installed_path" ]]; then
      echo "  UPDATE OKM - OMARCHY KERNEL MANAGER"
      echo "════════════════════════════════════════════════════════════════"
      echo ""
      echo "  You're running a different version from your installed copy."
      echo "  This will update your installation."
    else
      echo "  WELCOME TO OKM - OMARCHY KERNEL MANAGER"
      echo "════════════════════════════════════════════════════════════════"
      echo ""
      echo "  This appears to be your first time running OKM."
      echo "  It needs to be installed to your system."
    fi

    echo ""
    echo "  This will:"
    echo "  • Clean up any old installation"
    echo "  • Copy the script to /usr/local/bin/ (requires sudo)"
    echo "  • Add Hyprland keybind (Super+Shift+K) and window rules"
    echo ""
    echo "════════════════════════════════════════════════════════════════"
    echo ""

    if [[ -f "$installed_path" ]] || [[ -f "$old_installed_path" ]]; then
      read -p "Update OKM? [Y/n]: " -n 1 -r
    else
      read -p "Install OKM to system? [Y/n]: " -n 1 -r
    fi
    echo
    echo

    if [[ ! $REPLY =~ ^[Nn]$ ]]; then
      # Install/Update to system
      local is_update=false
      if [[ -f "$installed_path" ]]; then
        is_update=true
        info "Updating installation..."
      else
        info "Installing to system..."
      fi
      echo ""

      # Clean up any old installation first
      cleanup_old_installation
      echo ""

      # Copy script with proper permissions in one step
      sudo install -m 755 "$0" "$installed_path" || die "Failed to install script to $installed_path"

      # Verify the installation
      if [[ ! -x "$installed_path" ]]; then
        die "Installation failed: $installed_path is not executable"
      fi

      info "✓ Script installed to $installed_path"

      info "Detected terminal: $TERMINAL_CMD (class: $TERMINAL_CLASS)"

      # Add Hyprland keybinding (Super+Shift+K) and window rules
      configure_okm_binding || err "Failed to add OKM keybinding"

      echo ""
      if $is_update; then
        info "✓ Update complete!"
      else
        info "✓ Installation complete!"
      fi
      echo ""
      echo "════════════════════════════════════════════════════════════════"
      echo "  HOW TO USE"
      echo "════════════════════════════════════════════════════════════════"
      echo ""
      echo "  From Hyprland keybind:"
      echo "  • Press Super+Shift+K to launch OKM"
      echo ""
      echo "  From terminal:"
      echo "  • Run: okm"
      echo ""
      echo "════════════════════════════════════════════════════════════════"
      echo ""
      read -p "Launch OKM now? [Y/n]: " -n 1 -r
      echo
      echo

      if [[ $REPLY =~ ^[Nn]$ ]]; then
        if $is_update; then
          info "Update complete. Use Super+Shift+K to launch."
        else
          info "Installation complete. Use Super+Shift+K to launch."
        fi
        exit 0
      fi
    else
      info "Skipping installation. You can install later by running this script again."
      echo ""
      read -p "Continue running from current location? [Y/n]: " -n 1 -r
      echo
      echo
      if [[ $REPLY =~ ^[Nn]$ ]]; then
        exit 0
      fi
    fi
  else
    # Already running from installed location: ensure binding exists
    configure_okm_binding || err "Failed to ensure OKM keybinding in Hyprland config"
  fi

  # Detect and apply system theme
  detect_system_theme

  # Initialize state on first run
  init_state

  # Main menu loop
  while true; do
    if ! show_main_menu; then
      # User selected Exit - show goodbye message and close
      clear
      echo ""
      gum style --align center --width 70 --border normal --padding "1 2" $'OKM Closed\n\nClosing terminal...' | center_output 74
      echo ""
      sleep 1

      # Force terminal close if launched from desktop
      if [[ -n "${DESKTOP_STARTUP_ID:-}" ]] || [[ -n "${XDG_ACTIVATION_TOKEN:-}" ]]; then
        # Launched from app launcher - kill the terminal window
        kill -TERM $PPID 2>/dev/null || true
      fi

      exit 0
    fi
  done
}

main "$@"
