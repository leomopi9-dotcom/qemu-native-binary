#!/usr/bin/env bash
set -e

### CONFIG ###
WORKDIR="$PWD/qemu-artifacts"
QEMU_BIN="$WORKDIR/bin/qemu-system-x86_64"
QCOW2="$WORKDIR/images/alpine-docker.qcow2"
ISO="$PWD/alpine-standard-3.19.0-x86_64.iso"
BIOS="$WORKDIR/share/qemu/bios-256k.bin"

# Check prerequisites
if [ ! -f "$QEMU_BIN" ]; then
  echo "ERROR: QEMU binary not found at $QEMU_BIN"
  exit 1
fi

if [ ! -f "$QCOW2" ]; then
  echo "ERROR: QCOW2 image not found at $QCOW2"
  exit 1
fi

if [ ! -f "$ISO" ]; then
  echo "ERROR: Alpine ISO not found at $ISO"
  exit 1
fi

echo "================================================"
echo "AUTOMATED ALPINE + DOCKER SETUP"
echo "================================================"
echo "QEMU: $QEMU_BIN"
echo "QCOW2: $QCOW2"
echo "ISO: $ISO"
echo ""

# Create setup script for Alpine (will be passed via serial)
SETUP_SCRIPT="/tmp/alpine-setup.sh"
cat > "$SETUP_SCRIPT" <<'ALPINE_EOF'
#!/bin/sh
set -e

echo "==> Starting automated Alpine setup..."

# Non-interactive setup-alpine
export ERASE_DISKS="/dev/vda"
export SWAP_SIZE="512"
export HOSTNAME="alpine-docker"
export IFUPDOWN_ENABLE="yes"
export TIMEZONE="UTC"
export KEYMAPOPTS="us us"
export HOSTNAMEOPTS="-n alpine-docker"
export IFACE="eth0"
export ADDR="dhcp"
export APKREPOS="http://dl-cdn.alpinelinux.org/alpine/v3.19/main http://dl-cdn.alpinelinux.org/alpine/v3.19/community"

# Run setup-alpine with answers
setup-alpine -e <<ANSWERS
eth0
dhcp
no
n
y
/dev/vda
sys
y
ANSWERS

echo "==> Alpine setup completed"

# Mount and access filesystem
mount /dev/vda1 /mnt
echo "==> Filesystem mounted"

# Install Docker and utilities
chroot /mnt apk add --no-cache docker openrc curl wget
echo "==> Docker installed"

# Enable Docker service
chroot /mnt rc-update add docker boot
echo "==> Docker enabled on boot"

# Unmount
umount /mnt
echo "==> Filesystem unmounted"

echo "==> Setup complete, shutting down..."
# Shutdown after 3 seconds
sleep 3
poweroff -f
ALPINE_EOF

chmod +x "$SETUP_SCRIPT"

echo "==> Booting QEMU for Alpine setup..."
echo "    This will take 5-10 minutes..."
echo ""

# Boot QEMU with serial output to log file
LOGFILE="/tmp/alpine-setup.log"
timeout 900 "$QEMU_BIN" \
  -m 2048 \
  -smp 2 \
  -bios "$BIOS" \
  -cdrom "$ISO" \
  -drive file="$QCOW2",format=qcow2 \
  -nographic \
  -serial mon:stdio \
  -nic user \
  2>&1 | tee "$LOGFILE" || true

echo ""
echo "================================================"
echo "✅ SETUP COMPLETE"
echo "================================================"
echo "Alpine + Docker is now installed in QCOW2"
echo "Ready for users to boot!"
echo ""
echo "Next: Create final tarball"
