// SPDX-License-Identifier: GPL-2.0
/*
 * PCIe host controller driver for ZTE/Sanechips ZX279133 SoC
 * Based on Synopsys DesignWare PCIe core with ZTE PHY/CSR wrapper.
 */

#include <linux/bitops.h>
#include <linux/delay.h>
#include <linux/gpio/consumer.h>
#include <linux/iopoll.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/of_pci.h>
#include <linux/pinctrl/consumer.h>
#include <linux/platform_device.h>
#include <linux/resource.h>
#include <linux/types.h>

#include "pcie-designware.h"

#define ZX_CSR_LTSSM_CTRL		0x1008
#define ZX_CSR_LTSSM_EN			BIT(11)
#define ZX_CSR_CLK_STAT			0x10cc
#define ZX_CSR_CLK_NOT_READY		BIT(14)
#define ZX_CSR_LINK_STAT		0x1100
#define ZX_CSR_LINK_UP			BIT(0)
#define ZX_CSR_LTSSM_STATE		0x1108

#define ZX_TOP_PCIE_CLK_EN		0x3c
#define ZX_TOP_PCIE_RST_CTRL		0x60
#define ZX_TOP_PCIE_PHY_RST		BIT(6)

#define ZX_SYS_PCIE0_CTRL		0x40
#define ZX_SYS_PCIE1_CTRL		0x48

struct zx279133_pcie {
	struct dw_pcie pci;
	void __iomem *csr_base;
	void __iomem *phy_base;
	void __iomem *top_base;
	void __iomem *sys_base;
	int port_id;
};

#define to_zx279133_pcie(x) dev_get_drvdata((x)->dev)

struct zx_phy_reg {
	u32 offset;
	u32 val;
};

/* Dual 1-lane PHY init table reverse-engineered from stock 4.19 (0x2f3b14..0x2f3e84) */
static const struct zx_phy_reg zx279133_phy_1lane_seq[] = {
	{ 0x000, 0xfffff0f0 },
	{ 0x174, 0x00752752 },
	{ 0x338, 0x00752752 },
	{ 0x17c, 0x00643643 },
	{ 0x340, 0x00643643 },
	{ 0x11c, 0x60000d10 },
	{ 0x0a4, 0x183e0000 },
	{ 0x0b4, 0x0000d009 },
	{ 0x15c, 0x07d55000 },
	{ 0x160, 0x030e3f00 },
	{ 0x168, 0x102a5880 },
	{ 0x16c, 0x0000000b },
	{ 0x180, 0x01970377 },
	{ 0x184, 0x00190287 },
	{ 0x188, 0x00190028 },
	{ 0x2e0, 0x60000d10 },
	{ 0x2e4, 0x08330100 },
	{ 0x264, 0x183e0000 },
	{ 0x274, 0x0000d009 },
	{ 0x320, 0x07d55000 },
	{ 0x324, 0x030e3f00 },
	{ 0x32c, 0x102a5880 },
	{ 0x330, 0x0000000b },
	{ 0x344, 0x01970377 },
	{ 0x348, 0x00190287 },
	{ 0x34c, 0x00190028 },
	{ 0x124, 0x00c21407 },
	{ 0x11c, 0x60000d00 },
	{ 0x128, 0x017c0010 },
	{ 0x2e8, 0x00c21407 },
	{ 0x2e0, 0x60000d00 },
	{ 0x2ec, 0x017c0010 },
};

static bool zx279133_phy_inited;

static void zx279133_pcie_phy_init_once(struct zx279133_pcie *zx)
{
	struct device *dev = zx->pci.dev;
	u32 val;
	int i;

	if (zx279133_phy_inited) {
		dev_info(dev, "shared PCIe PHY already initialized\n");
		return;
	}
	zx279133_phy_inited = true;

	/* Ensure PCIe clocks are un-gated in topcrm+0x3c (pcie_pclk, pcie_cci_aclk) */
	val = readl(zx->top_base + ZX_TOP_PCIE_CLK_EN);
	dev_info(dev, "top+0x3c before=0x%08x\n", val);
	writel(val | 0x3, zx->top_base + ZX_TOP_PCIE_CLK_EN);

	/* Clear Sys+0x40 and Sys+0x48 bit 0 before PHY reset */
	val = readl(zx->sys_base + ZX_SYS_PCIE0_CTRL);
	writel(val & ~BIT(0), zx->sys_base + ZX_SYS_PCIE0_CTRL);
	val = readl(zx->sys_base + ZX_SYS_PCIE1_CTRL);
	writel(val & ~BIT(0), zx->sys_base + ZX_SYS_PCIE1_CTRL);

	/* Pulse PCIe PHY reset in top+0x60 bit 6 */
	val = readl(zx->top_base + ZX_TOP_PCIE_RST_CTRL);
	dev_info(dev, "top+0x60 before=0x%08x\n", val);
	writel(val & ~ZX_TOP_PCIE_PHY_RST, zx->top_base + ZX_TOP_PCIE_RST_CTRL);
	mdelay(10);
	writel(val | ZX_TOP_PCIE_PHY_RST, zx->top_base + ZX_TOP_PCIE_RST_CTRL);
	mdelay(10);

	/* Write 1-lane dual-port PHY configuration sequence */
	for (i = 0; i < ARRAY_SIZE(zx279133_phy_1lane_seq); i++)
		writel(zx279133_phy_1lane_seq[i].val,
		       zx->phy_base + zx279133_phy_1lane_seq[i].offset);

	/* Release lane resets */
	val = readl(zx->phy_base + 0x000);
	writel(val | 0x808, zx->phy_base + 0x000);
	mdelay(10);

	val = readl(zx->phy_base + 0x000);
	writel(val | 0x707, zx->phy_base + 0x000);
	mdelay(50);

	/* Re-enable Sys+0x40 and Sys+0x48 bit 0 */
	val = readl(zx->sys_base + ZX_SYS_PCIE0_CTRL);
	writel(val | BIT(0), zx->sys_base + ZX_SYS_PCIE0_CTRL);
	val = readl(zx->sys_base + ZX_SYS_PCIE1_CTRL);
	writel(val | BIT(0), zx->sys_base + ZX_SYS_PCIE1_CTRL);
}

static bool zx279133_pcie_link_up(struct dw_pcie *pci)
{
	struct zx279133_pcie *zx = to_zx279133_pcie(pci);

	return !!(readl(zx->csr_base + ZX_CSR_LINK_STAT) & ZX_CSR_LINK_UP);
}

static int zx279133_pcie_start_link(struct dw_pcie *pci)
{
	struct zx279133_pcie *zx = to_zx279133_pcie(pci);
	struct device *dev = pci->dev;
	u32 val;

	/* ZTE DBI tuning from stock 4.19 (0x2f48c8..0x2f4c14) */
	dw_pcie_dbi_ro_wr_en(pci);

	dw_pcie_writel_dbi(pci, 0x708, 0x00400004);

	val = dw_pcie_readl_dbi(pci, 0x8a8);
	val = (val & 0xff0000ff) | 0x2200;
	dw_pcie_writel_dbi(pci, 0x8a8, val);

	val = dw_pcie_readl_dbi(pci, 0x890);
	val &= ~BIT(16);
	dw_pcie_writel_dbi(pci, 0x890, val);
	mdelay(10);

	dw_pcie_writel_dbi(pci, 0x154, 0xff52ff52);

	val = dw_pcie_readl_dbi(pci, 0x8c4);
	val &= ~0xff;
	dw_pcie_writel_dbi(pci, 0x8c4, val);

	/* Allow directed speed change so link negotiates Gen2 (5.0 GT/s) */
	val = dw_pcie_readl_dbi(pci, PCIE_LINK_WIDTH_SPEED_CONTROL);
	val |= PORT_LOGIC_SPEED_CHANGE;
	dw_pcie_writel_dbi(pci, PCIE_LINK_WIDTH_SPEED_CONTROL, val);
	mdelay(20);

	dw_pcie_dbi_ro_wr_dis(pci);

	/* Enable LTSSM */
	val = readl(zx->csr_base + ZX_CSR_LTSSM_CTRL);
	writel(val | ZX_CSR_LTSSM_EN, zx->csr_base + ZX_CSR_LTSSM_CTRL);

	/* Give the endpoint time to reach Gen1 L0, then kick speed change to Gen2 */
	mdelay(100);
	dw_pcie_dbi_ro_wr_en(pci);
	val = dw_pcie_readl_dbi(pci, PCIE_LINK_WIDTH_SPEED_CONTROL);
	val |= PORT_LOGIC_SPEED_CHANGE;
	dw_pcie_writel_dbi(pci, PCIE_LINK_WIDTH_SPEED_CONTROL, val);
	dw_pcie_dbi_ro_wr_dis(pci);

	dev_info(dev, "port%d LTSSM enabled (csr+1008=0x%08x, csr+10cc=0x%08x, csr+1100=0x%08x, csr+1108=0x%08x)\n",
		 zx->port_id,
		 readl(zx->csr_base + ZX_CSR_LTSSM_CTRL),
		 readl(zx->csr_base + ZX_CSR_CLK_STAT),
		 readl(zx->csr_base + ZX_CSR_LINK_STAT),
		 readl(zx->csr_base + ZX_CSR_LTSSM_STATE));

	return 0;
}

static int zx279133_pcie_host_init(struct dw_pcie_rp *pp)
{
	struct dw_pcie *pci = to_dw_pcie_from_pp(pp);
	struct zx279133_pcie *zx = to_zx279133_pcie(pci);
	struct device *dev = pci->dev;
	u32 val;
	int ret;

	zx279133_pcie_phy_init_once(zx);

	ret = readl_poll_timeout(zx->csr_base + ZX_CSR_CLK_STAT, val,
				 !(val & ZX_CSR_CLK_NOT_READY), 1000, 200000);
	dev_info(dev, "port%d clk_stat=0x%08x (poll ret=%d)\n",
		 zx->port_id, val, ret);

	return 0;
}

static const struct dw_pcie_ops zx279133_dw_pcie_ops = {
	.link_up = zx279133_pcie_link_up,
	.start_link = zx279133_pcie_start_link,
};

static const struct dw_pcie_host_ops zx279133_pcie_host_ops = {
	.init = zx279133_pcie_host_init,
};

static int zx279133_pcie_probe(struct platform_device *pdev)
{
	struct device *dev = &pdev->dev;
	struct zx279133_pcie *zx;
	struct dw_pcie *pci;
	struct resource *res;
	int ret;

	zx = devm_kzalloc(dev, sizeof(*zx), GFP_KERNEL);
	if (!zx)
		return -ENOMEM;

	pci = &zx->pci;
	pci->dev = dev;
	pci->ops = &zx279133_dw_pcie_ops;
	pci->pp.ops = &zx279133_pcie_host_ops;

	zx->port_id = of_alias_get_id(dev->of_node, "pcie");
	if (zx->port_id < 0)
		zx->port_id = 0;

	zx->csr_base = devm_platform_ioremap_resource_byname(pdev, "csr");
	if (IS_ERR(zx->csr_base))
		return PTR_ERR(zx->csr_base);

	/* Shared regions (phy, top, sys) must use ioremap, not request_mem_region */
	res = platform_get_resource_byname(pdev, IORESOURCE_MEM, "phy");
	if (!res)
		return -EINVAL;
	zx->phy_base = devm_ioremap(dev, res->start, resource_size(res));
	if (!zx->phy_base)
		return -ENOMEM;

	res = platform_get_resource_byname(pdev, IORESOURCE_MEM, "top");
	if (!res)
		return -EINVAL;
	zx->top_base = devm_ioremap(dev, res->start, resource_size(res));
	if (!zx->top_base)
		return -ENOMEM;

	res = platform_get_resource_byname(pdev, IORESOURCE_MEM, "sys");
	if (!res)
		return -EINVAL;
	zx->sys_base = devm_ioremap(dev, res->start, resource_size(res));
	if (!zx->sys_base)
		return -ENOMEM;

	platform_set_drvdata(pdev, zx);

	ret = dw_pcie_host_init(&pci->pp);
	if (ret) {
		dev_err(dev, "port%d dw_pcie_host_init failed: %d (csr+1100=0x%08x, csr+1108=0x%08x)\n",
			zx->port_id, ret,
			readl(zx->csr_base + ZX_CSR_LINK_STAT),
			readl(zx->csr_base + ZX_CSR_LTSSM_STATE));
		return ret;
	}

	dev_info(dev, "port%d initialized (link_up=%d, csr+1108=0x%08x, dbi+80=0x%08x)\n",
		 zx->port_id,
		 zx279133_pcie_link_up(pci),
		 readl(zx->csr_base + ZX_CSR_LTSSM_STATE),
		 dw_pcie_readl_dbi(pci, 0x80));

	return 0;
}

static const struct of_device_id zx279133_pcie_of_match[] = {
	{ .compatible = "zte,zx279133-pcie" },
	{},
};
MODULE_DEVICE_TABLE(of, zx279133_pcie_of_match);

static struct platform_driver zx279133_pcie_driver = {
	.probe = zx279133_pcie_probe,
	.driver = {
		.name = "zx279133-pcie",
		.of_match_table = zx279133_pcie_of_match,
		.suppress_bind_attrs = true,
	},
};
builtin_platform_driver(zx279133_pcie_driver);
