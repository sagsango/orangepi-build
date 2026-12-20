#!/bin/bash
set -euo pipefail

# ==============================================================================
# Flash latest built Orange Pi 5 Plus .img to a target USB / SD / NVMe device
# Usage: ./flash_usb.sh <target-device> [optional-path-to-img]
# ==============================================================================

show_help() {
  echo "Usage: $0 <target-device> [optional-path-to-img]"
  echo ""
  echo "Arguments:"
  echo "  <target-device>         Target block device (e.g., /dev/sda, sda, /dev/nvme0n1)"
  echo "  [optional-path-to-img]  Specific .img file (defaults to newest in output/images/)"
  echo ""
  echo "Examples:"
  echo "  $0 /dev/sda"
  echo "  $0 /dev/nvme0n1"
  echo ""
  echo "Available drives:"
  lsblk -d -o NAME,SIZE,MODEL,TRAN,MOUNTPOINT
}

if [ $# -lt 1 ] || [ "$1" == "-h" ] || [ "$1" == "--help" ]; then
  show_help
  exit 0
fi

# Normalize input (accepts either "sda" or "/dev/sda")
TARGET_DEV="$1"
[[ "${TARGET_DEV}" != /dev/* ]] && TARGET_DEV="/dev/${TARGET_DEV}"

# Locate the latest .img file if not explicitly passed as 2nd argument
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
IMG_FILE="${2:-$(find "${REPO_DIR}/output/images" -type f -name "*.img" -printf "%T@ %p\n" 2>/dev/null | sort -nr | head -n 1 | cut -d' ' -f2-)}"

if [ -z "${IMG_FILE}" ] || [ ! -f "${IMG_FILE}" ]; then
  echo "Error: Could not find any .img file in ${REPO_DIR}/output/images/"
  exit 1
fi

if [ ! -b "${TARGET_DEV}" ]; then
  echo "Error: '${TARGET_DEV}' is not a valid block device."
  echo "Run '$0 --help' to list available drives."
  exit 1
fi

# Safety check: refuse to flash the drive hosting / or /boot (works for both sdaX and nvmeXnYpZ)
ROOT_PART="$(findmnt -no SOURCE /)"
ROOT_DISK="/dev/$(lsblk -no PKNAME "${ROOT_PART}" 2>/dev/null | head -n 1)"
if [ "${TARGET_DEV}" == "${ROOT_DISK}" ] || [ "${TARGET_DEV}" == "${ROOT_PART}" ]; then
  echo "CRITICAL SAFETY STOP: ${TARGET_DEV} is your host OS root drive!"
  exit 1
fi

echo "========================================================"
echo "  Source Image : ${IMG_FILE}"
echo "  Image Size   : $(du -h "${IMG_FILE}" | cut -f1)"
echo "  Target Drive : ${TARGET_DEV}"
lsblk -o NAME,SIZE,MODEL,FSTYPE,MOUNTPOINT "${TARGET_DEV}"
echo "========================================================"
read -p "ALL DATA ON ${TARGET_DEV} WILL BE ERASED. Type 'yes' to continue: " CONFIRM

if [ "${CONFIRM}" != "yes" ]; then
  echo "Aborted."
  exit 0
fi

echo "=== [1/3] Unmounting any mounted partitions on ${TARGET_DEV} ==="
for part in $(lsblk -ln -o NAME "${TARGET_DEV}" | tail -n +2); do
  sudo umount "/dev/${part}" 2>/dev/null || true
done

echo "=== [2/3] Writing image to ${TARGET_DEV} ==="
sudo dd if="${IMG_FILE}" of="${TARGET_DEV}" bs=4M status=progress conv=fsync

echo "=== [3/3] Flushing write caches & reloading partition table ==="
sync
sudo partprobe "${TARGET_DEV}" 2>/dev/null || true

echo "=== Done! Safe to unplug ${TARGET_DEV} and boot your Orange Pi 5 Plus. ==="

