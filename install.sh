#!/bin/bash
set -euo pipefail

# Install kernel for MinisForum MS-R1
# Must be run from the kernel source directory.

KREL=$(make -s kernelrelease)
VMLINUZ="arch/arm64/boot/vmlinuz.efi"

if [ ! -f "$VMLINUZ" ]; then
    echo "ERROR: $VMLINUZ not found. Did you build with CONFIG_EFI_ZBOOT=y?" >&2
    exit 1
fi

file "$VMLINUZ" | grep -q "PE32+" || {
    echo "ERROR: $VMLINUZ is not an EFI executable. Wrong format." >&2
    exit 1
}

echo "Installing kernel: $KREL"

sudo make modules_install
sudo cp "$VMLINUZ"  "/boot/vmlinuz-${KREL}"
sudo cp System.map  "/boot/System.map-${KREL}"
sudo cp .config     "/boot/config-${KREL}"
sudo update-initramfs -c -k "$KREL"
sudo update-grub

echo ""
echo "Installed: $KREL"
echo "To set as default:"
echo "  sudo sed -i 's|^GRUB_DEFAULT=.*|GRUB_DEFAULT=\"gnulinux-advanced-2b13c13c-0691-40e9-9be2-3c2770304568>gnulinux-${KREL}-advanced-2b13c13c-0691-40e9-9be2-3c2770304568\"|' /etc/default/grub"
echo "  sudo update-grub"
