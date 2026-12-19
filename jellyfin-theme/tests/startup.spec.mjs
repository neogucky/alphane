import { test, expect } from '@playwright/test';

// No account required. Keep the real first frame visible until the checks pass.
test('Alphane starts without the stock wordmark or mobile logo', async ({ page, request }) => {
  test.skip(!process.env.ALPHANE_SERVER, 'Requires a server with the optional startup hook.');
  const base = process.env.ALPHANE_SERVER.replace(/\/$/, '') + '/web/';
  const images = [];
  page.on('request', r => {
    if (r.resourceType() === 'image') images.push(new URL(r.url()).pathname);
  });
  let release;
  const ready = new Promise(resolve => { release = resolve; });
  await page.route('**/*', async route => {
    if (route.request().resourceType() === 'script') await ready;
    await route.continue();
  });
  try {
    await page.goto(base + 'index.html', { waitUntil: 'commit' });
    await expect(page).toHaveTitle('Alphane');
    await expect(page.locator('meta[name="application-name"]')).toHaveAttribute('content', 'Alphane');
    await expect(page.locator('#alphane-startup')).toHaveCount(1);
    await expect(page.locator('link[rel="icon"][href^="alphane-icons/icon.svg"]')).toHaveCount(1);
    await expect(page.locator('link[href*=".css"]').first()).toBeAttached();
    await page.waitForFunction(() => [...document.querySelectorAll('link[rel="stylesheet"]')].every(l => l.sheet));
    const splash = page.locator('#reactRoot > .splashLogo');
    await expect(splash).toHaveCSS('background-image', 'none');
    await expect(splash).toHaveCSS('background-color', 'rgb(24, 26, 29)');
    expect(images.filter(url => /\/(banner-(light|dark)|icon-transparent)\./.test(url))).toEqual([]);
    const manifest = await (await request.get(base + 'manifest.json')).json();
    expect(manifest).toMatchObject({ name: 'Alphane', short_name: 'Alphane' });
    expect(manifest.icons.length).toBeGreaterThan(0);
  } finally {
    release();
  }
  await expect(page.locator('#loginPage:not(.hide)')).toBeVisible({ timeout: 20000 });
  await expect(page.locator('.splashLogo')).toHaveCount(0);
  await expect(page).not.toHaveTitle('Jellyfin');
});
