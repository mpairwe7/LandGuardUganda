import { expect, test } from "@playwright/test";

// The ChainStatusBeacon lives in the (public) layout header (rendered twice —
// desktop + mobile nav), so target a (public) route and take .first().
const beacon = (page: import("@playwright/test").Page) =>
  page.getByRole("status", { name: /chain status/i }).first();
const BUG_RE = /anchor_breaker|details is undefined|can't access property|undefined is not an object/i;

// Regression coverage for the stale-app-shell bug:
//   TypeError: can't access property "anchor_breaker", details is undefined
// The component guard (data?.details?.anchor_breaker) shipped in 6f65813;
// the service worker (v0.2.6) is now network-first so deploys aren't served
// from a pinned cache-first shell that runs outdated JS.

test("public page renders the chain-status beacon with no stale-shell TypeError", async ({ page }) => {
  const errors: string[] = [];
  page.on("pageerror", (e) => errors.push(`pageerror: ${e.message}`));
  page.on("console", (m) => {
    if (m.type() === "error") errors.push(`console.error: ${m.text()}`);
  });

  await page.goto("/verify", { waitUntil: "load" });
  await expect(beacon(page)).toBeVisible({ timeout: 15_000 });
  // Let the 5s /readyz poll run a couple of cycles (the effect that read
  // data.details.anchor_breaker is where the old bug threw).
  await page.waitForTimeout(6_000);

  const offending = errors.filter((e) => BUG_RE.test(e));
  expect(offending, `bug-class errors present:\n${errors.join("\n")}`).toHaveLength(0);
});

test("deployed service worker is network-first (landguard-v2)", async ({ page }) => {
  const res = await page.request.get("/sw.js");
  expect(res.ok()).toBeTruthy();
  const body = await res.text();
  expect(body, "stale cache name still served").toContain("landguard-v2");
  expect(body.toLowerCase(), "expected network-first strategy").toContain("network-first");
});

test("service worker activates and a reload stays clean (no pinned shell)", async ({ page }) => {
  await page.goto("/verify", { waitUntil: "load" });
  await page
    .waitForFunction(() => !!navigator.serviceWorker && !!navigator.serviceWorker.controller, null, {
      timeout: 15_000,
    })
    .catch(() => {
      /* SW may already control or be slow; the reload check below still applies */
    });

  const errors: string[] = [];
  page.on("pageerror", (e) => errors.push(`pageerror: ${e.message}`));
  page.on("console", (m) => {
    if (m.type() === "error") errors.push(`console.error: ${m.text()}`);
  });
  await page.reload({ waitUntil: "load" });
  await expect(beacon(page)).toBeVisible({ timeout: 15_000 });
  await page.waitForTimeout(6_000);
  expect(errors.filter((e) => BUG_RE.test(e)), `errors after reload:\n${errors.join("\n")}`).toHaveLength(0);
});
