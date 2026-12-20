#!/bin/bash
set -euo pipefail

# ==============================================================================
# Orange Pi 5 Plus Max-Debug Image Builder (for x86_64 Ubuntu 22.04 / 24.04)
# ==============================================================================
BOARD="orangepi5plus"
BRANCH="legacy"          # "legacy" (5.10.160 BSP) or "current" (6.1 BSP)
RELEASE="jammy"          # "jammy" (Ubuntu 22.04) or "noble" (Ubuntu 24.04)
BUILD_MINIMAL="no"       # "no" = full server packages, "yes" = minimal CLI

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "${REPO_DIR}"

echo "=== [1/6] Installing Host Dependencies & Fixing Python Symlinks ==="
sudo apt-get update
sudo apt-get install -y git dialog bc bison flex libssl-dev libelf-dev \
  libncurses-dev dwarves cpio rsync kmod device-tree-compiler python3 python-is-python3
sudo ln -sf /usr/bin/python3 /usr/bin/python

# Fix missing HDMI-in script if BRANCH=current is ever selected
if [ -f "external/packages/bsp/rk3588/hdmi-input/test_hdmiin.sh" ] && \
   [ ! -f "external/packages/bsp/rk3588/hdmi-input/test_hdmiin-current.sh" ]; then
  cp external/packages/bsp/rk3588/hdmi-input/test_hdmiin.sh \
     external/packages/bsp/rk3588/hdmi-input/test_hdmiin-current.sh
fi

echo "=== [2/6] Fetching Toolchains & Kernel Sources (Initial Sync) ==="
# Run U-Boot/source sync first so toolchains/ and kernel/ are unpacked locally
sudo ./build.sh \
  BOARD=${BOARD} \
  BRANCH=${BRANCH} \
  BUILD_OPT=u-boot \
  KERNEL_CONFIGURE=no \
  PREFER_DOCKER=no || true

# Ensure 'python' symlink also exists inside the 11.2 cross-compiler bin/ directory
TOOLCHAIN_BIN="${REPO_DIR}/toolchains/gcc-arm-11.2-2022.02-x86_64-aarch64-none-linux-gnu/bin"
if [ -d "${TOOLCHAIN_BIN}" ]; then
  sudo ln -sf /usr/bin/python3 "${TOOLCHAIN_BIN}/python"
fi

# Fetch kernel git tree if not unpacked yet
KDIR=$(find "${REPO_DIR}/kernel" -maxdepth 1 -mindepth 1 -type d | head -n 1 || true)
if [ -z "${KDIR}" ]; then
  echo "=== Unpacking Kernel Source Tree ==="
  sudo ./build.sh \
    BOARD=${BOARD} \
    BRANCH=${BRANCH} \
    BUILD_OPT=kernel \
    KERNEL_CONFIGURE=no \
    PREFER_DOCKER=no \
    CLEAN_LEVEL="" \
    FORCE_CHECKOUT=no || true
  KDIR=$(find "${REPO_DIR}/kernel" -maxdepth 1 -mindepth 1 -type d | head -n 1)
fi

echo "=== [3/6] Applying & Saving Max-Debug, Tracepoints & debugfs Config ==="
CFG_FILE="${REPO_DIR}/external/config/kernel/linux-rockchip-rk3588-${BRANCH}.config"
cp -n "${CFG_FILE}" "${CFG_FILE}.orig"
cp "${CFG_FILE}" "${KDIR}/.config"

${KDIR}/scripts/config --file "${KDIR}/.config" \
  --enable DEBUG_KERNEL \
  --enable DEBUG_INFO \
  --enable DEBUG_INFO_DWARF4 \
  --disable DEBUG_INFO_NONE \
  --disable DEBUG_INFO_REDUCED \
  --enable GDB_SCRIPTS \
  --enable KALLSYMS \
  --enable KALLSYMS_ALL \
  --enable FRAME_POINTER \
  --enable MAGIC_SYSRQ \
  --enable DYNAMIC_DEBUG \
  --enable DEBUG_FS \
  --enable TRACING \
  --enable FTRACE \
  --enable FUNCTION_TRACER \
  --enable FUNCTION_GRAPH_TRACER \
  --enable DYNAMIC_FTRACE \
  --enable STACK_TRACER \
  --enable ENABLE_DEFAULT_TRACERS \
  --enable FTRACE_SYSCALLS \
  --enable TRACEPOINTS \
  --enable EVENT_TRACING \
  --enable KPROBES \
  --enable KRETPROBES \
  --enable UPROBES \
  --enable BPF_SYSCALL \
  --enable BPF_EVENTS \
  --enable PERF_EVENTS \
  --enable PROVE_LOCKING \
  --enable LOCKDEP \
  --enable DEBUG_ATOMIC_SLEEP \
  --enable DEBUG_LIST \
  --enable DEBUG_SG \
  --enable SLUB_DEBUG \
  --enable SLUB_DEBUG_ON \
  --enable KASAN \
  --enable UBSAN \
  --enable DEBUG_DRIVER \
  --enable DEBUG_DEVRES

PATH="${TOOLCHAIN_BIN}:${PATH}" \
  make -C "${KDIR}" ARCH=arm64 CROSS_COMPILE=aarch64-none-linux-gnu- olddefconfig

# Save resolved config back to Orange Pi's config file so future ./build.sh runs keep it
cp "${KDIR}/.config" "${CFG_FILE}"

echo "=== [4/6] Custom Device Tree Check ==="
DTS_PATH="${KDIR}/arch/arm64/boot/dts/rockchip/rk3588-orangepi-5-plus.dts"
echo "Device Tree source is ready at: ${DTS_PATH}"
echo "Tip: To make your DTS changes git-tracked and reusable across clean builds,"
echo "generate a patch in userpatches/kernel/rockchip-rk3588-${BRANCH}/"
read -p "Press [ENTER] after editing ${DTS_PATH} (or press ENTER now to build as-is)..."

echo "=== [5/6] Building Complete Bootable Ubuntu Image ==="
sudo ./build.sh \
  BOARD=${BOARD} \
  BRANCH=${BRANCH} \
  BUILD_OPT=image \
  RELEASE=${RELEASE} \
  BUILD_MINIMAL=${BUILD_MINIMAL} \
  KERNEL_CONFIGURE=no \
  PREFER_DOCKER=no \
  CLEAN_LEVEL="" \
  FORCE_CHECKOUT=no

echo "=== [6/6] Build Complete! ==="
ls -lh "${REPO_DIR}/output/images/"*/*.img

