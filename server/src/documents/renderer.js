// HTML → PDF with headless Chrome (Puppeteer). Used only by the document worker process (decision D-I), never by the
// API process. One browser is reused across documents; a fresh page per document.
let browser;

async function launch() {
  if (browser?.connected) return browser;
  const puppeteer = require('puppeteer');
  browser = await puppeteer.launch({ headless: true, args: ['--no-sandbox', '--disable-dev-shm-usage', '--disable-gpu'] });
  return browser;
}

// Pages are self-contained (inline CSS, data-URI images): requests to anywhere else are blocked.
async function renderPdf({ html, headerHtml, footerHtml }) {
  const b = await launch();
  const page = await b.newPage();
  try {
    await page.setRequestInterception(true);
    page.on('request', (r) => (r.url().startsWith('data:') || r.url() === 'about:blank' ? r.continue() : r.abort()));
    await page.setContent(html, { waitUntil: 'load', timeout: 30_000 });
    return Buffer.from(await page.pdf({
      format: 'A4', printBackground: true, displayHeaderFooter: true, headerTemplate: headerHtml, footerTemplate: footerHtml,
      margin: { top: '22mm', bottom: '24mm', left: '14mm', right: '14mm' },
    }));
  } finally {
    await page.close();
  }
}

async function close() {
  if (browser) await browser.close();
  browser = null;
}

let renderer = { renderPdf, close };
const getRenderer = () => renderer;
const setRenderer = (r) => { renderer = r; }; // tests

module.exports = { getRenderer, setRenderer };
