/* The stock launcher waits for Android properties before opening /dev/stpwmt.
 * On Alpine the bring-up script supplies these only after checking that the
 * kernel driver has initialized. This preload is private to wmt_launcher.
 */
static int equal(const char *a, const char *b)
{
	while (*a && *a == *b) {
		a++;
		b++;
	}
	return *a == *b;
}

int property_get(const char *key, char *value, const char *fallback)
{
	const char *src = fallback ? fallback : "";
	int n = 0;

	if (equal(key, "vendor.connsys.driver.ready"))
		src = "yes";
	else if (equal(key, "persist.vendor.connsys.chipid"))
		src = "0x8167";
	while (n < 91 && src[n]) {
		value[n] = src[n];
		n++;
	}
	value[n] = 0;
	return n;
}
