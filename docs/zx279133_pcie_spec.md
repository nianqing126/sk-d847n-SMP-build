# ZX279133 PCIe & MSI Reverse-Engineering Specification (SK-D849N)

Source: Stock Linux 4.19 ARM64 kernel `Image` extracted from `mtd3_kernel0.bin` (`0x2d4`), disassembled at `0x2f2000..0x2f5778`, cross-checked with `sk-d849n-stock.dtb` (`0x497d44`).

## 1. Hardware Overview
- **Core IP**: Standard **Synopsys DesignWare PCIe (DWC)** with unroll iATU (`0x300000 + (idx << 9)`) + ZTE custom PHY/CSR wrapper + DWC built-in MSI (`DBI + 0x820..0x830`) routed to 32 GIC SPIs.
- **Board Wi-Fi Power GPIO**: `wifi-power-ctr = <0x1>` (GPIO 1, from `tdy09_2@0`, `vid = 2`).
- **Pinctrl**:
  - `pcie0-pins`: `p4-2`, `p4-3`
  - `pcie1-pins`: `p4-4`, `p4-5`

## 2. Register Maps

| Region | PCIe0 (`domain 0`) | PCIe1 (`domain 1`) | Size | Notes |
| :--- | :--- | :--- | :--- | :--- |
| `Csr` | `0x15200000` | `0x15202000` | `0x2000` | ZTE PCIe wrapper CSR |
| `Phy` | `0x15204000` | `0x15204000` | `0x1000` | Shared dual-lane PCIe PHY |
| `Dbi` | `0x1f000000` | `0x1f400000` | `0x400000` | Standard Synopsys DWC DBI |
| `Config` | `0x2f800000` | `0x3f800000` | `0x800000` | ECAM / CFG0+CFG1 |
| `Msi` | `0x10e00000` | `0x10e00004` | `0x4` | MSI doorbell target (`vector_slave`) |
| `Sys` | `0x10e00000` | `0x10e00000` | `0x10000` | `zx279133-sysctrl` |
| `Top` | `0x10e10000` | `0x10e10000` | `0x10000` | `zx279133-topcrm` (`top_reset` @ `+0x60`) |
| `I/O` | `0x2f000000` | `0x3f000000` | `0x100000` | PCIe I/O window |
| `MEM` | `0x20000000` | `0x30000000` | `0xf000000` | PCIe 32-bit MEM window (240 MiB) |
| `DMA` | `0x80000000` | `0x80000000` | `0x40000000` | `dma-coherent` |
| `INTx` | GIC SPI `0x71,0x70,0x6f,0x6e` | GIC SPI `0xa4,0xa3,0xa2,0xa1` | — | Level high |
| `MSI` | GIC SPI `0x43..0x62` (32) | GIC SPI `0x76..0x95` (32) | — | `DBI + 0x820..0x830` |

## 3. Exact PHY & Clock Init Sequence (`0x2f34d4`, 1-lane per port)
Executed once globally for the shared PHY (`0x15204000`):
1. `Sys + 0x40 &= ~BIT(0);` `Sys + 0x48 &= ~BIT(0);`
2. Select pinctrl `pcie0` (`p4-2`, `p4-3`) and `pcie1` (`p4-4`, `p4-5`).
3. Toggle PCIe PHY reset via `Top + 0x60` (`top_reset` bit 6):
   - `Top + 0x60 &= ~0x40; mdelay(10);`
   - `Top + 0x60 |=  0x40; mdelay(10);`
4. Write 1-lane dual-port PHY register sequence to `Phy` (`0x15204000`):
   - `0x000 = 0xfffff0f0`
   - `0x174 = 0x00752752`, `0x338 = 0x00752752`
   - `0x17c = 0x00643643`, `0x340 = 0x00643643`
   - `0x11c = 0x60000d10`
   - `0x0a4 = 0x183e0000`, `0x0b4 = 0x0000d009`
   - `0x15c = 0x07d55000`, `0x160 = 0x030e3f00`, `0x168 = 0x102a5880`, `0x16c = 0x0000000b`
   - `0x180 = 0x01970377`, `0x184 = 0x00190287`, `0x188 = 0x00190028`
   - `0x2e0 = 0x60000d10`, `0x2e4 = 0x08330100`
   - `0x264 = 0x183e0000`, `0x274 = 0x0000d009`
   - `0x320 = 0x07d55000`, `0x324 = 0x030e3f00`, `0x32c = 0x102a5880`, `0x330 = 0x0000000b`
   - `0x344 = 0x01970377`, `0x348 = 0x00190287`, `0x34c = 0x00190028`
   - `0x124 = 0x00c21407`, `0x11c = 0x60000d00`, `0x128 = 0x017c0010`
   - `0x2e8 = 0x00c21407`, `0x2e0 = 0x60000d00`, `0x2ec = 0x017c0010`
5. Release PHY lane resets:
   - `Phy + 0x00 |= 0x808; mdelay(10);`
   - `Phy + 0x00 |= 0x707; mdelay(50);`
6. Poll `Csr + 0x10cc` until `(val & 0x4000) == 0` (PHY clock ready).
7. Re-enable `Sys + 0x40 |= BIT(0); Sys + 0x48 |= BIT(0);`.

## 4. DWC RC Setup, LTSSM Enable & Link Up (`0x2f46d8`, `0x2f40f8`, `0x2f2fd4`)
- Standard `dw_pcie_setup_rc()` handles DBI `0x710`, `0x80c`, `0xa0`, `0x8bc`, iATU.
- Extra ZTE DBI tweaks (with `DBI+0x8bc |= 1`):
  - `DBI + 0x708 = 0x00400004`
  - `DBI + 0x8a8 = (val & 0xff0000ff) | 0x2200`
  - `DBI + 0x890 &= ~0x10000`
  - `DBI + 0x154 = 0xff52ff52`
  - `DBI + 0x8c4 &= ~0xff`
- **Start Link (LTSSM Enable)**: `Csr + 0x1008 |= BIT(11)` (`0x800`).
- **Link Up Check**: `readl(Csr + 0x1100) & BIT(0)` (and `Csr + 0x1108` holds LTSSM state).
- **MSI**: Standard DWC MSI registers (`DBI+0x820` addr lo = `0x10e00000`/`0x10e00004`, `DBI+0x824` addr hi = `0`, `DBI+0x828` enable = `0xffffffff`, `DBI+0x82c` mask = `0`, `DBI+0x830` W1C status). Mainline Linux `pcie-designware-host` can use INTx first for bring-up, and/or standard DWC MSI with the 32 GIC SPIs!
