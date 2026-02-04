#!/usr/bin/env bash
set -e

### CONFIG ###
QEMU_VERSION="9.0.0"
QEMU_SOURCE_URL="https://download.qemu.org/qemu-${QEMU_VERSION}.tar.xz"

WORKDIR="$PWD/qemu-artifacts"
ALPINE_VERSION="3.19"
IMAGE_SIZE="4G"

# Target architecture(s): specify as argument or default to all common targets
# Usage: ./qemu-artifact.sh [x86_64|arm|aarch64|all]
TARGET_ARG="${1:-all}"

case "$TARGET_ARG" in
  all)
    TARGETS=("x86_64-softmmu" "arm-softmmu" "aarch64-softmmu")
    echo "==> Building for multiple targets: ${TARGETS[*]}"
    ;;
  x86_64)
    TARGETS=("x86_64-softmmu")
    ;;
  arm)
    TARGETS=("arm-softmmu")
    ;;
  aarch64)
    TARGETS=("aarch64-softmmu")
    ;;
  *)
    echo "Usage: $0 [x86_64|arm|aarch64|all]"
    echo "Default: all"
    exit 1
    ;;
esac

### CLEAN ###
rm -rf "$WORKDIR"
mkdir -p "$WORKDIR"/{bin,share/qemu,images}

echo "==> Working dir: $WORKDIR"
echo "==> Targets to build: ${TARGETS[*]}"

# ---------------------------------------------------
# 1️⃣ COMPILE QEMU FROM SOURCE
# ---------------------------------------------------
echo "==> Building QEMU $QEMU_VERSION from source"
echo "    Source: $QEMU_SOURCE_URL"

# Check if build deps are installed
echo "==> Installing build dependencies"
apt-get update -qq --allow-insecure-repositories --allow-unauthenticated 2>/dev/null || apt-get update -qq 2>/dev/null || true
apt-get install -y -qq --allow-unauthenticated \
  build-essential pkg-config libglib2.0-dev libpixman-1-dev \
  ca-certificates curl xz-utils python3-pip 2>/dev/null || \
apt-get install -y -qq \
  build-essential pkg-config libglib2.0-dev libpixman-1-dev \
  ca-certificates curl xz-utils python3-pip > /dev/null 2>&1

# Install Python build packages required for QEMU configure
echo "==> Installing Python build packages"
python3 -m pip install --root-user-action=ignore distlib setuptools wheel meson ninja -q 2>/dev/null || true

# Download and extract QEMU source
QEMU_DIR="qemu-${QEMU_VERSION}"
if [ ! -d "$QEMU_DIR" ]; then
  echo "==> Downloading QEMU source"
  curl -sS -L "$QEMU_SOURCE_URL" | tar xJ
fi

cd "$QEMU_DIR"

# Build each target
TARGET_LIST=$(IFS=,; echo "${TARGETS[*]}")

echo "==> Configuring QEMU for targets: $TARGET_LIST"
./configure \
  --prefix="$WORKDIR" \
  --target-list="$TARGET_LIST" \
  --disable-docs \
  --disable-werror \
  > /dev/null 2>&1

echo "==> Compiling QEMU (this may take a few minutes...)"
make -j$(nproc) > /dev/null 2>&1

echo "==> Installing QEMU binaries"
make install > /dev/null 2>&1

cd ..

# Verify at least one binary exists
FOUND=0
for target in "${TARGETS[@]}"; do
  arch=$(echo "$target" | cut -d- -f1)
  if [ -f "$WORKDIR/bin/qemu-system-$arch" ]; then
    echo "✅ Built: qemu-system-$arch"
    chmod +x "$WORKDIR/bin/qemu-system-$arch"
    FOUND=1
  fi
done

if [ "$FOUND" -eq 0 ]; then
  echo "ERROR: No QEMU binaries found at $WORKDIR/bin/"
  exit 1
fi

echo "✅ QEMU compilation successful"

chmod +x "$WORKDIR/bin/qemu-system-x86_64"
echo "✅ QEMU compiled successfully"

# ---------------------------------------------------
# 2️⃣ BIOS / FIRMWARE
# ---------------------------------------------------
echo "==> Downloading BIOS files"

wget -O "$WORKDIR/share/qemu/bios-256k.bin" \
  https://raw.githubusercontent.com/qemu/qemu/master/pc-bios/bios-256k.bin

wget -O "$WORKDIR/share/qemu/edk2-x86_64-code.fd" \
  https://raw.githubusercontent.com/qemu/qemu/master/pc-bios/edk2-x86_64-code.fd.bz2

# decompress edk2 image if we downloaded the .bz2
if [ -f "$WORKDIR/share/qemu/edk2-x86_64-code.fd" ]; then
  # already present (maybe user provided uncompressed file)
  :
elif [ -f "$WORKDIR/share/qemu/edk2-x86_64-code.fd.bz2" ]; then
  bunzip2 -c "$WORKDIR/share/qemu/edk2-x86_64-code.fd.bz2" > "$WORKDIR/share/qemu/edk2-x86_64-code.fd"
  rm -f "$WORKDIR/share/qemu/edk2-x86_64-code.fd.bz2"
else
  echo "ERROR: edk2 firmware not found in $WORKDIR/share/qemu/"
  exit 1
fi

# ---------------------------------------------------
# 3️⃣ BUILD ALPINE + DOCKER IMAGE
# ---------------------------------------------------
IMG="$WORKDIR/images/alpine-docker.qcow2"
qemu-img create -f qcow2 "$IMG" "$IMAGE_SIZE"

ISO="alpine-standard-${ALPINE_VERSION}.0-x86_64.iso"
wget -O "$ISO" \
  https://dl-cdn.alpinelinux.org/alpine/v${ALPINE_VERSION}/releases/x86_64/$ISO

echo ""
echo "================================================"
echo "MANUAL STEP (ONE TIME)"
echo "================================================"
echo "Run:"
echo ""
echo "$WORKDIR/bin/qemu-system-x86_64 \\"
echo " -m 1024 \\"
echo " -bios $WORKDIR/share/qemu/bios-256k.bin \\"
echo " -cdrom $ISO \\"
echo " -drive file=$IMG,format=qcow2 \\"
echo " -nic user \\"
echo " -nographic"
echo ""
echo "Inside Alpine:"
echo "  setup-alpine"
echo "  apk add docker openrc"
echo "  rc-update add docker boot"
echo "  poweroff"
echo "================================================"
read -p "Press ENTER after installation is finished..."

# ---------------------------------------------------
# 4️⃣ VERIFY & LIST BINARIES
# ---------------------------------------------------
echo "==> Verifying built binaries:"
ls -lh "$WORKDIR/bin/qemu-system-"* 2>/dev/null || true

# Get list of built architectures for README
BUILT_ARCHS=""
for target in "${TARGETS[@]}"; do
  arch=$(echo "$target" | cut -d- -f1)
  if [ -f "$WORKDIR/bin/qemu-system-$arch" ]; then
    if [ -z "$BUILT_ARCHS" ]; then
      BUILT_ARCHS="$arch"
    else
      BUILT_ARCHS="$BUILT_ARCHS, $arch"
    fi
  fi
done

# ---------------------------------------------------
# 5️⃣ README
# ---------------------------------------------------
cat > "$WORKDIR/README-QEMU.md" <<EOF
QEMU ARTIFACTS – MULTI-ARCHITECTURE

Binaries:
- Architectures: $BUILT_ARCHS
- Version: $QEMU_VERSION
- Built from source
- Targets: $(echo "${TARGETS[*]}" | tr ' ' ', ')
- Headless

Guest:
- Alpine Linux $ALPINE_VERSION
- Docker enabled

Available binaries:
EOF

for target in "${TARGETS[@]}"; do
  arch=$(echo "$target" | cut -d- -f1)
  if [ -f "$WORKDIR/bin/qemu-system-$arch" ]; then
    echo "  - qemu-system-$arch (for $target guests)" >> "$WORKDIR/README-QEMU.md"
  fi
done

cat >> "$WORKDIR/README-QEMU.md" <<EOF

Example usage (x86_64):
  qemu-system-x86_64 -nographic -m 512 -drive file=alpine.qcow2

Example usage (ARM):
  qemu-system-arm -nographic -m 512 -drive file=alpine.qcow2

Example usage (aarch64):
  qemu-system-aarch64 -nographic -m 512 -drive file=alpine.qcow2
EOF

# ---------------------------------------------------
# 6️⃣ CHECKSUM + COMPRESS
# ---------------------------------------------------
cd "$WORKDIR"
sha256sum bin/qemu-system-* share/qemu/* > SHA256SUMS.txt 2>/dev/null || sha256sum bin/qemu-system-* > SHA256SUMS.txt
cd ..

tar -czf qemu-artifacts.tar.gz qemu-artifacts

echo ""
echo "================================================"
echo "✅ ARTIFACT BUILT SUCCESSFULLY"
echo "================================================"
echo "Location: qemu-artifacts.tar.gz"
echo "Binaries built for: $BUILT_ARCHS"
echo ""
echo "Extract with: tar -xzf qemu-artifacts.tar.gz"
echo "================================================"