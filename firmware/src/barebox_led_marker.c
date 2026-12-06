/* SPDX-License-Identifier: GPL-2.0-only */
#include <clock.h>
#include <common.h>
#include <init.h>
#include <linux/bitops.h>
#include <mfd/mc13xxx.h>
#include <of.h>

/* MC13892 data sheet, LED Control 2. Only the green channel is changed. */
#define GREEN_LED_MASK GENMASK(23, 12)
#define GREEN_LED_ON ((1U << 21) | (32U << 15))

static int d01200_boot_marker(void)
{
	struct mc13xxx *pmic;
	u32 original;
	int ret, restore_ret;

	if (!of_machine_is_compatible("amazon,kindle-d01200"))
		return 0;

	pmic = mc13xxx_get();
	if (!pmic || mc13xxx_type(pmic) != MC13892_TYPE)
		return -ENODEV;

	ret = mc13xxx_reg_read(pmic, MC13892_REG_LED_CTL2, &original);
	if (ret)
		return ret;

	for (int pulse = 0; pulse < 3; pulse++) {
		ret = mc13xxx_set_bits(pmic, MC13892_REG_LED_CTL2, GREEN_LED_MASK, 0);
		if (ret)
			break;
		mdelay(700);
		ret = mc13xxx_set_bits(pmic, MC13892_REG_LED_CTL2, GREEN_LED_MASK, GREEN_LED_ON);
		if (ret)
			break;
		mdelay(700);
	}

	restore_ret = mc13xxx_set_bits(pmic, MC13892_REG_LED_CTL2, GREEN_LED_MASK,
				       original & GREEN_LED_MASK);
	return ret ? ret : restore_ret;
}
late_initcall(d01200_boot_marker);
