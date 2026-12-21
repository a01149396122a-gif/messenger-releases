// قياس نسخة الويب في كروم حقيقي (headless) على الـrunner.
// بيقرا: توقيتات التحميل، حجم الملفات، وعلامات [perf] اللي التطبيق نفسه
// بيطبعها في الكونسول (PERF_TRACE)، وبعد كده Lighthouse.
import puppeteer from 'puppeteer-core';

const URL = process.env.PERF_URL || 'http://127.0.0.1:8080/';
const OUT = process.env.PERF_OUT || 'web-perf.json';
const RUNS = Number(process.env.PERF_RUNS || 3);

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function oneRun(browser, cold) {
  const page = await browser.newPage();
  await page.setViewport({ width: 1280, height: 800, deviceScaleFactor: 1 });
  const perfLines = [];
  page.on('console', (msg) => {
    const t = msg.text();
    const m = /\[perf\]\s+(\w+):\s*(\d+)ms/.exec(t);
    if (m) perfLines.push({ name: m[1], ms: Number(m[2]) });
  });
  if (cold) {
    const cdp = await page.target().createCDPSession();
    await cdp.send('Network.setCacheDisabled', { cacheDisabled: true });
  }
  const t0 = Date.now();
  await page.goto(URL, { waitUntil: 'load', timeout: 60000 });
  const loaded = Date.now() - t0;
  // استنى أول إطار حقيقي للتطبيق: علامة cold_start أو أول نص في شجرة الـsemantics
  const deadline = Date.now() + 30000;
  let firstFrame = null;
  while (Date.now() < deadline) {
    if (perfLines.some((l) => l.name === 'cold_start')) {
      firstFrame = Date.now() - t0;
      break;
    }
    await sleep(100);
  }
  const nav = await page.evaluate(() => {
    const n = performance.getEntriesByType('navigation')[0] || {};
    const paints = {};
    for (const p of performance.getEntriesByType('paint')) paints[p.name] = Math.round(p.startTime);
    const res = performance.getEntriesByType('resource').map((r) => ({
      u: (r.name.split('/').pop() || '').slice(0, 40),
      b: Math.round(r.transferSize || 0),
      d: Math.round(r.duration),
    }));
    return {
      ttfb: Math.round(n.responseStart || 0),
      dcl: Math.round(n.domContentLoadedEventEnd || 0),
      load: Math.round(n.loadEventEnd || 0),
      fcp: paints['first-contentful-paint'] || null,
      totalKB: Math.round(res.reduce((s, r) => s + r.b, 0) / 1024),
      canvaskit: res.filter((r) => /canvaskit/.test(r.u)).length,
      gstatic: res.filter((r) => r.u.includes('gstatic')).length,
      top: res.sort((a, b) => b.b - a.b).slice(0, 8),
      memMB: performance.memory ? +(performance.memory.usedJSHeapSize / 1048576).toFixed(1) : null,
    };
  });
  await sleep(1500);
  const marks = {};
  for (const l of perfLines) marks[l.name] = l.ms;
  await page.close();
  return { cold, loaded_ms: loaded, first_frame_ms: firstFrame, ...nav, marks };
}

const browser = await puppeteer.launch({
  executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome',
  headless: 'new',
  args: ['--no-sandbox', '--disable-dev-shm-usage', '--enable-precise-memory-info'],
});

const results = [];
// أول مرة: كاش فاضي (زي أول زيارة للمستخدم)
results.push(await oneRun(browser, true));
// مرات بعدها: زي الزيارة التانية
for (let i = 1; i < RUNS; i++) results.push(await oneRun(browser, false));

await browser.close();

const pick = (k) => results.map((r) => r[k]).filter((v) => typeof v === 'number');
const med = (a) => (a.length ? a.sort((x, y) => x - y)[Math.floor(a.length / 2)] : null);
const summary = {
  runs: results,
  median: {
    first_frame_ms: med(pick('first_frame_ms')),
    ttfb: med(pick('ttfb')),
    fcp: med(pick('fcp')),
    dcl: med(pick('dcl')),
    load: med(pick('load')),
    totalKB: med(pick('totalKB')),
    memMB: med(pick('memMB')),
  },
};
console.log('WEB_PERF ' + JSON.stringify(summary));
const fs = await import('node:fs');
fs.writeFileSync(OUT, JSON.stringify(summary, null, 2));
