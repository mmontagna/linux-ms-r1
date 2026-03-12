# MinisForum MS-R1 (CIX Sky1 / CP8180) Kernel Build Guide

## Source Tree

This is a vanilla Linux 6.19 kernel with CIX Sky1 BSP patches applied
incrementally. Each patch/fix is a separate git commit with a descriptive
message. Run `git log --oneline` to see the full history.

**Hardware:** MinisForum MS-R1, CIX P1 (CP8180) ARM SoC, ACPI boot.

## What Works

- **GPU** — Panthor (Mali-G720-Immortalis), render node at /dev/dri/renderD128
- **Display** — Native DPU pipeline: linlondp → trilin DPTX → DP/HDMI, 1920x1080
  - ACPI graph endpoint resolution (patch 0098)
  - USB-DP combo PHY (CIXH2033) for DP link training
  - GPU _CCA override for correct DMA coherency (patch 0115)
  - ACE-Lite coherency + NC memattr for GPU (patch 0117)
  - DPU render node removed to avoid conflict with Panthor (patch 0116)
- **Audio** — HDA via ALC269VC, headphone jack on pin 0x15 (MS-R1 specific fixup)
- **PCIe/NVMe** — SMMU bypass STEs for Sky1 PCIe (patch 0118)
- **USB** — USB/PHY drivers (patch 0004)
- **WiFi** — mt7921e (upstream driver, works out of the box)

- **HDMI/DP audio** — sky1 sound card with 3 HDMI/DP outputs (card 1)
- **GPU DVFS** — SCMI perf domain scaling 72–1000 MHz (simple_ondemand governor)
- **Fan control** — hwmon driver (cix_fan) with auto/full/off modes via pwm1_enable

## Fresh Build from Clean Config

```bash
cp defconfig-ms-r1 .config
make olddefconfig
make -j$(nproc)
```

`defconfig-ms-r1` is a `savedefconfig` output — a minimal representation
of all non-default kernel options (~8000 lines). It captures everything:
CIX BSP drivers, Ubuntu userland requirements (snaps, AppArmor, cgroups,
squashfs), NVMe built-in for boot, and desktop features.

When updating config, always regenerate with `make savedefconfig` and
copy the result back to `defconfig-ms-r1`.

`ms-r1.config` is a commented reference listing CIX-specific options.
It is not used for building — it exists for documentation when porting
to a new kernel version.

## Patches Applied

~100 patches from the CIX Sky1 BSP, plus MS-R1 specific fixes. Skipped
patches (not applicable or not needed):

- Device Tree patches (17) — MS-R1 boots ACPI, not DT
- Script/tooling patches (8) — not kernel code
- r8125/r8126 networking (5) — RTL8127 works with upstream r8169
- mm movable_ops (1) — Mali GPU specific, not needed

The IOMMU/SMMU patches (0011, 0033, 0040, 0118) were initially skipped but
later added because patch 0118 (ACPI boot-active bypass STEs) is required
for PCIe/NVMe to work during SMMU initialization.

## Build

```bash
cd /home/marco/kernel-build/linux-6.19-vanilla

# Full build (first time or after config changes)
make -j$(nproc)

# The kernel version will be shown by:
make -s kernelrelease
```

The `.config` is already set up. If you need to change it:
```bash
make menuconfig    # or nconfig
make -j$(nproc)
```

### LOCALVERSION

The kernel version string is controlled by `CONFIG_LOCALVERSION` in `.config`.
The `+` suffix is added automatically by git (dirty tree = `+`).

To change the label:
```bash
scripts/config --set-str LOCALVERSION "-your-label-here"
make syncconfig
make -s kernelrelease   # verify
make -j$(nproc)
```

## Install

```bash
KREL=$(make -s kernelrelease)

# 1. Install modules
sudo make modules_install

# 2. Copy kernel image (MUST be vmlinuz.efi, NOT arch/arm64/boot/Image)
sudo cp arch/arm64/boot/vmlinuz.efi "/boot/vmlinuz-${KREL}"
sudo cp System.map "/boot/System.map-${KREL}"
sudo cp .config "/boot/config-${KREL}"

# 3. Generate initramfs (required — NVMe is a module)
sudo update-initramfs -c -k "${KREL}"

# 4. Update GRUB
sudo update-grub
```

## Set as Default Boot Kernel

The `+` in the version string breaks `sed`, so use python to set GRUB_DEFAULT:

```bash
KREL=$(make -s kernelrelease)

sudo python3 -c "
path = '/etc/default/grub'
entry = 'gnulinux-advanced-2b13c13c-0691-40e9-9be2-3c2770304568>gnulinux-${KREL}-advanced-2b13c13c-0691-40e9-9be2-3c2770304568'
with open(path, 'r') as f:
    lines = f.readlines()
with open(path, 'w') as f:
    for line in lines:
        if line.startswith('GRUB_DEFAULT='):
            f.write(f'GRUB_DEFAULT=\"{entry}\"\n')
        else:
            f.write(line)
"

sudo update-grub
sudo reboot
```

Or for a one-shot test boot (reverts to previous default on next reboot):
```bash
KREL=$(make -s kernelrelease)
sudo grub-reboot "gnulinux-advanced-2b13c13c-0691-40e9-9be2-3c2770304568>gnulinux-${KREL}-advanced-2b13c13c-0691-40e9-9be2-3c2770304568"
sudo reboot
```

## Ubuntu/Snap/k3s Userland Requirements

The `ms-r1.config` fragment includes options beyond hardware drivers that
are essential for the Ubuntu userland and k3s cluster membership:

- **SquashFS compression** (LZO, ZSTD, LZ4, XZ) — Snap packages are
  squashfs images. Without these compression backends, snapd cannot mount
  any snaps and marks them all "broken". This breaks Chromium, Firefox,
  and the snap store.

- **AppArmor** — Required for snap confinement. Without it, snaps lose
  sandbox permissions (namespace creation, file access, networking) and
  either crash or cannot reach the network.

- **nftables + netfilter xtables** — Modern firewall framework. Required
  by kube-proxy and iptables-legacy for k3s pod networking rules.

- **VXLAN** — Flannel CNI overlay backend. Without this module, k3s pods
  have no cross-node networking.

- **Bridge/ebtables** — Container bridge networking and ebtables rules
  used by CNI plugins.

- **Cgroup networking** (NET_PRIO, NET_CLASSID) — Used by k3s for pod
  resource management.

- **OverlayFS xino** — Performance optimization for container image layers.

- **FUSE** — Built-in (not module) so it is always available.

- **Compression libraries** (LZ4, LZO, ZSTD) — Used by squashfs, zram,
  and module compression.

> **Lesson learned:** A minimal kernel config that only includes hardware
> drivers will break Ubuntu snaps (no squashfs compression + no AppArmor)
> and k3s networking (no nftables/VXLAN/bridge). The `ms-r1.config` fragment
> must include these userland requirements alongside the SoC drivers.

## Common Pitfalls

1. **Wrong kernel image format** — Always use `arch/arm64/boot/vmlinuz.efi`
   (~17MB compressed EFI stub). Never use `arch/arm64/boot/Image` (~68MB
   uncompressed) — it causes a black screen on UEFI/GRUB boot.

2. **Missing initramfs** — NVMe is built as a module (`CONFIG_BLK_DEV_NVME=m`).
   Without an initramfs, the kernel can't find the root filesystem and panics
   with "unable to mount root fs on unknown block(0,0)".

3. **GRUB_DEFAULT gets wiped** — The `+` in the kernel version breaks shell
   pattern matching in `sed`. Use the python method above, or `grub-reboot`
   for testing.

4. **BTF validation errors** — If you replace a single module built in a
   different environment, strip BTF: `sudo objcopy --remove-section=.BTF module.ko`

5. **WiFi dies after reading sensors** — Do NOT run `sensors` or read
   `mt7921_phy0-pci-6100` hwmon. It kills the WiFi radio. If it happens:
   `sudo modprobe -r mt7921e && sudo modprobe mt7921e`

## Deployment Notes

**GRUB boot parameters** — Add to `GRUB_CMDLINE_LINUX_DEFAULT` in `/etc/default/grub`:

    pcie_aspm=force pcie_aspm.policy=powersave

This enables PCIe ASPM power saving (~3W reduction at idle). Run `sudo update-grub`
after editing.

**PipeWire config** — HDMI/DP audio requires a quantum of 2048 to avoid stutter:

```bash
sudo mkdir -p /etc/pipewire/pipewire.conf.d
sudo tee /etc/pipewire/pipewire.conf.d/10-quantum.conf <<'EOF'
context.properties = {
    default.clock.quantum = 2048
    default.clock.min-quantum = 1024
    default.clock.max-quantum = 4096
}
EOF
```

This applies system-wide to all users. PipeWire picks it up on next restart.

## Single Module Replacement (without full rebuild)

If you only changed one driver and want to avoid a full reboot cycle:

```bash
KREL=$(uname -r)

# Build just the module
make -j$(nproc) M=path/to/module/dir

# Strip BTF if building against a different tree
sudo objcopy --remove-section=.BTF path/to/module.ko

# Install
sudo cp path/to/module.ko /lib/modules/${KREL}/kernel/path/to/module.ko
sudo depmod ${KREL}

# Reload (if possible — some modules can't be unloaded)
sudo modprobe -r module_name
sudo modprobe module_name
```
