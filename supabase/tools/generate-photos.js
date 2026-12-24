// Makes the Ecora Official catalogue photos (catalog.js) as AI images, so every photo shows exactly the
// product its row describes. Each product gets one 2 x 2 sheet of the same product from 4 angles, which is
// cut into 4 gallery photos: <slug>-1 front packshot (card image), -2 side/back, -3 material close-up, -4 in use.
//
// Without an API key (sheets made by hand in ChatGPT):
//   npm run photos -- --grids    writes product-photos/grids.md: one prompt per product
//   (save each ChatGPT image as product-photos/<slug>.png)
//   npm run photos -- --import   cuts each saved sheet into 4 photos of 900 x 900 JPEG
//   npm run photos -- --recut    cuts the sheets in product-photos/sheets/ again
// With an API key (OPENAI_API_KEY or GEMINI_API_KEY in tools/.env; IMAGE_MODEL overrides the model):
//   npm run photos -- [--only <slug-part>] [--limit <n>] [--redo]
// Safe to re-run: products that already have their 4 photos are skipped unless --redo is given.
// Review: product-photos/contact-sheet.html. Nothing is uploaded; seed-catalog.js does that.
require('dotenv').config({ quiet: true });
const fs = require('fs');
const path = require('path');
const sharp = require('sharp');
const { CATEGORIES, PRODUCTS } = require('./catalog');

const OUT_DIR = path.join(__dirname, 'product-photos');
const SHEETS_DIR = path.join(OUT_DIR, 'sheets');
const SHEET = path.join(OUT_DIR, 'contact-sheet.html');
const ANGLES = 4;
const CONCURRENCY = 3;

const args = process.argv.slice(2);
const opt = (name) => { const i = args.indexOf(name); return i === -1 ? null : args[i + 1]; };
const ONLY = opt('--only');
const LIMIT = Number(opt('--limit')) || Infinity;
const REDO = args.includes('--redo');

const slugify = (s) => s.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/(^-|-$)/g, '').slice(0, 60);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const photoFile = (slug, n) => path.join(OUT_DIR, `${slug}-${n}.jpg`);
const hasPhotos = (slug) => Array.from({ length: ANGLES }, (_, i) => photoFile(slug, i + 1)).every((f) => fs.existsSync(f));

// ---------- prompt ----------
/** "(Pack of 4)", "(Set of 3)", "(5 pcs)", "(5 Sizes)", "(Pair)" -> a count the photo must show. Large counts are not enforced. */
function countOf(title) {
  const m = title.match(/\((?:Pack|Set) of (\d+)\)|\((\d+) (?:pcs|Sizes|Varieties)\)|(\d+)-Tier|\((\d+) colours\)|\(Pair\)/i);
  if (!m) return null;
  const n = m[0] === '(Pair)' ? 2 : Number(m.slice(1).find(Boolean));
  return n <= 12 ? n : null;
}

function prompt(category, [title, , , , materials, , , , , description]) {
  const name = title.replace(/\s*\((?:Pack|Set) of \d+\)|\s*\(\d+ pcs\)|\s*\(Pair\)/i, '');
  const n = countOf(title);
  return [
    'Make one square image. Divide it into a 2 x 2 grid of 4 equal square panels. Separate the panels with a thin plain white line.',
    'All 4 panels show the same single product. The product must be identical in all panels: same shape, colour, material, size and parts.',
    `Product: "${name}". Category: ${category}. Materials: ${materials}. ${description}`,
    n ? `The product is a set of exactly ${n} items. Show all ${n} items in the top left panel, no more and no fewer.` : '',
    'TOP LEFT: studio packshot. The complete product, front three-quarter view, centred, filling about 70% of the panel. Seamless plain soft off-white background (#F5F7F2). Soft daylight from the top left. A gentle natural shadow under the product.',
    'TOP RIGHT: the same product from the side or back, same background and light as the top left panel.',
    'BOTTOM LEFT: a close-up of the material and texture of the product, same background.',
    'BOTTOM RIGHT: the product in use in a natural, uncluttered Indian home. Hands are permitted. No faces. Soft daylight. The product is in focus and fills most of the panel.',
    'Photorealistic commercial product photography. Use accurate, real materials, colours and proportions. Do not show plastic or metal unless the materials above name them.',
    'Packaging: a liquid, gel, cream or powder must be in a glass bottle or jar with a wooden, bamboo or metal cap, or in a kraft paper pack. Never use a plastic bottle, plastic pump, plastic spray head or plastic pouch. Do not show plastic sponges or plastic tools in the in-use panel.',
    'Do not put text, letters, numbers, logos, brand names or watermarks anywhere. Packaging must be plain. Do not let a panel cross into another panel.',
  ].filter(Boolean).join('\n');
}

/** All products in catalogue order. */
function allProducts() {
  const list = [];
  for (const cat of CATEGORIES) {
    for (const row of PRODUCTS[cat.slug]) {
      const slug = slugify(row[0]);
      if (!ONLY || slug.includes(ONLY)) list.push({ slug, title: row[0], prompt: prompt(cat.name, row) });
    }
  }
  return list;
}

// ---------- sheets ----------
/**
 * Finds a divider between panels along one axis: the sharpest change between neighbouring lines in the middle
 * 30-70% of the image, widened over any light divider line. Returns [last line of first panel, first line of second].
 */
function findDivider(gray, width, height, vertical) {
  const len = vertical ? width : height, across = vertical ? height : width;
  const px = (i, j) => (vertical ? gray[j * width + i] : gray[i * width + j]);
  const mean = (i) => { let s = 0; for (let j = 0; j < across; j++) s += px(i, j); return s / across; };
  let best = Math.floor(len / 2), bestDiff = -1;
  for (let i = Math.floor(len * 0.3); i < len * 0.7; i++) {
    let d = 0;
    for (let j = 0; j < across; j++) d += Math.abs(px(i, j) - px(i + 1, j));
    if (d > bestDiff) { bestDiff = d; best = i; }
  }
  let a = best, b = best + 1;
  while (a > len * 0.3 && mean(a) > 235) a--;
  while (b < len * 0.7 && mean(b) > 235) b++;
  return [a, b];
}

/** Cuts a 2 x 2 sheet into its 4 photos (<slug>-1..4, reading order) along the dividers ChatGPT actually drew. */
async function cutGrid(src, slug) {
  const { data, info } = await sharp(src).greyscale().raw().toBuffer({ resolveWithObject: true });
  const { width, height } = info;
  const [x1, x2] = findDivider(data, width, height, true);
  const [y1, y2] = findDivider(data, width, height, false);
  const inset = Math.round(Math.min(width, height) * 0.006); // drops the soft edge of the divider
  const cols = [[0, x1 - inset], [x2 + inset, width - 1]], rows = [[0, y1 - inset], [y2 + inset, height - 1]];
  for (let k = 0; k < ANGLES; k++) {
    const [l, r] = cols[k % 2], [t, b] = rows[Math.floor(k / 2)];
    await sharp(src).extract({ left: l, top: t, width: r - l + 1, height: b - t + 1 })
      .resize(900, 900, { fit: 'cover' }).jpeg({ quality: 82, mozjpeg: true }).toFile(photoFile(slug, k + 1));
  }
}

function writeGrids() {
  const todo = allProducts().filter((p) => REDO || !hasPhotos(p.slug));
  const md = todo.map((p, i) => `## ${i + 1}. ${p.title}\n\n\`\`\`text\n${p.prompt}\n\`\`\`\nSave as: product-photos/${p.slug}.png\n`);
  fs.writeFileSync(path.join(OUT_DIR, 'grids.md'), `# Ecora catalogue photo prompts (${todo.length} products, 1 image each)\n\n${md.join('\n')}`);
  console.log(`Wrote ${todo.length} prompts to ${path.join(OUT_DIR, 'grids.md')}`);
}

/** Cuts every saved <slug>.png/.webp/.jpg sheet, then moves the sheet into sheets/. */
async function importSaved() {
  const slugs = new Set(allProducts().map((p) => p.slug));
  let n = 0;
  for (const file of fs.readdirSync(OUT_DIR)) {
    const m = file.match(/^(.+)\.(png|webp|jpe?g)$/i);
    if (!m || !slugs.has(m[1])) continue;
    await cutGrid(path.join(OUT_DIR, file), m[1]);
    fs.renameSync(path.join(OUT_DIR, file), path.join(SHEETS_DIR, file));
    n++;
  }
  console.log(`Imported ${n} sheet(s), ${n * ANGLES} photo(s).`);
}

/** Cuts the already imported sheets in sheets/ again (after a change to cutGrid). */
async function recutAll() {
  const files = fs.readdirSync(SHEETS_DIR).filter((f) => /\.(png|webp|jpe?g)$/i.test(f));
  for (const file of files) await cutGrid(path.join(SHEETS_DIR, file), file.replace(/\.[^.]+$/, ''));
  console.log(`Re-cut ${files.length} sheet(s).`);
}

function writeSheet() {
  const card = ([title, price]) => {
    const slug = slugify(title);
    const imgs = Array.from({ length: ANGLES }, (_, i) =>
      fs.existsSync(photoFile(slug, i + 1)) ? `<img src="${slug}-${i + 1}.jpg" loading="lazy">` : '<div class="miss">missing</div>').join('');
    return `<div class="c"><div class="p">${imgs}</div><b>${title}</b><br>₹${price}</div>`;
  };
  fs.writeFileSync(
    SHEET,
    `<!doctype html><meta charset="utf-8"><title>Ecora catalogue photos</title>
<style>body{font-family:system-ui;margin:24px;background:#f5f7f2}h2{margin-top:32px}.g{display:grid;grid-template-columns:repeat(auto-fill,minmax(420px,1fr));gap:12px}
.c{background:#fff;border-radius:12px;padding:8px;font-size:13px}.p{display:grid;grid-template-columns:repeat(4,1fr);gap:4px;margin-bottom:6px}
.p img,.miss{width:100%;aspect-ratio:1;object-fit:cover;border-radius:6px}.p img:first-child{outline:2px solid #5a8f4e}.miss{background:#eee;display:grid;place-items:center;color:#a33;font-size:11px}</style>
<p>The first photo of each product (green outline) is the card image in the app.</p>
${CATEGORIES.map((c) => `<h2>${c.name}</h2><div class="g">${PRODUCTS[c.slug].map(card).join('')}</div>`).join('')}`
  );
}

// ---------- image APIs ----------
const PROVIDERS = {
  openai: {
    key: () => process.env.OPENAI_API_KEY,
    model: 'gpt-image-1',
    async generate(text, model) {
      const res = await fetch('https://api.openai.com/v1/images/generations', {
        method: 'POST',
        headers: { Authorization: `Bearer ${process.env.OPENAI_API_KEY}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({ model, prompt: text, size: '1024x1024', quality: 'high', n: 1 }),
      });
      const body = await res.json().catch(() => ({}));
      if (!res.ok) throw Object.assign(new Error(body.error?.message || `HTTP ${res.status}`), { status: res.status });
      return Buffer.from(body.data[0].b64_json, 'base64');
    },
  },
  gemini: {
    key: () => process.env.GEMINI_API_KEY,
    model: 'gemini-2.5-flash-image',
    async generate(text, model) {
      const res = await fetch(`https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent`, {
        method: 'POST',
        headers: { 'x-goog-api-key': process.env.GEMINI_API_KEY, 'Content-Type': 'application/json' },
        body: JSON.stringify({
          contents: [{ parts: [{ text }] }],
          generationConfig: { responseModalities: ['IMAGE'], imageConfig: { aspectRatio: '1:1' } },
        }),
      });
      const body = await res.json().catch(() => ({}));
      if (!res.ok) throw Object.assign(new Error(body.error?.message || `HTTP ${res.status}`), { status: res.status });
      const part = body.candidates?.[0]?.content?.parts?.find((p) => p.inlineData);
      if (!part) throw new Error(`no image returned (${body.candidates?.[0]?.finishReason || 'unknown reason'})`);
      return Buffer.from(part.inlineData.data, 'base64');
    },
  },
};

/** Retries rate limits and server errors with backoff; other errors fail at once. */
async function generate(provider, model, text) {
  for (let i = 1; ; i++) {
    try {
      return await provider.generate(text, model);
    } catch (err) {
      const retryable = !err.status || err.status === 429 || err.status >= 500;
      if (!retryable || i >= 4) throw err;
      console.log(`  ~ ${err.message}, retrying (${i}/3)…`);
      await sleep(5000 * i * i);
    }
  }
}

async function generateAll() {
  const [providerName, provider] = Object.entries(PROVIDERS).find(([, p]) => p.key()) || [];
  if (!provider) throw new Error('Set OPENAI_API_KEY or GEMINI_API_KEY in tools/.env, or use --grids to make the images in ChatGPT');
  const model = process.env.IMAGE_MODEL || provider.model;
  const todo = allProducts().filter((p) => REDO || !hasPhotos(p.slug)).slice(0, LIMIT);
  console.log(`${providerName} / ${model}: ${todo.length} sheet(s) to make`);

  let done = 0;
  const failed = [];
  const worker = async () => {
    for (let p; (p = todo.shift()); ) {
      try {
        const file = path.join(SHEETS_DIR, `${p.slug}.png`);
        fs.writeFileSync(file, await generate(provider, model, p.prompt));
        await cutGrid(file, p.slug);
        console.log(`  ✓ ${p.slug} (${++done})`);
      } catch (err) {
        failed.push(`${p.slug}: ${err.message}`);
        console.log(`  ! ${p.slug}: ${err.message}`);
      }
    }
  };
  await Promise.all(Array.from({ length: CONCURRENCY }, worker));
  console.log(`\nDone: ${done} made, ${failed.length} failed.`);
  failed.forEach((f) => console.log(`  ${f}`));
  if (failed.length) process.exitCode = 1;
}

async function main() {
  fs.mkdirSync(SHEETS_DIR, { recursive: true });
  if (args.includes('--grids')) return writeGrids();
  if (args.includes('--recut')) await recutAll();
  else if (args.includes('--import')) await importSaved();
  else await generateAll();
  writeSheet();
  console.log(`Review: ${SHEET}`);
}

main().catch((err) => {
  console.error(`\nPhoto generation failed: ${err.message}`);
  process.exitCode = 1;
});
