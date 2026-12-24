// Seeds the "Ecora Official" store catalogue (catalog.js) with the AI product photos made by
// generate-photos.js (product-photos/<slug>-1..4.jpg: front packshot, side/back, close-up, in use).
// Usage: npm run seed:catalog [-- --only-ai]   (needs DATABASE_URL, SUPABASE_URL, SUPABASE_SECRET_KEY in tools/.env)
//   Products without AI photos keep the photos they have; a new product without photos is added hidden (pending).
//   --only-ai also hides (pending) every catalogue product that has no AI photos yet.
// Old catalogue products that are no longer in catalog.js are deleted (their cart, wishlist and review rows go
// with them); one that appears in an order is only hidden (rejected) so order history keeps it.
// Categories that are not in catalog.js and have no products are deleted. Storage files in catalog/ that no
// product uses are deleted.
// Safe to re-run: products are matched by title; a photo is uploaded again only when its file changes.
require('dotenv').config({ quiet: true });
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const { Pool } = require('pg');
const { createClient } = require('@supabase/supabase-js');
const { CATEGORIES, PRODUCTS } = require('./catalog');

const BUCKET = process.env.SUPABASE_STORAGE_BUCKET || 'product-images';
const PHOTOS_PER_PRODUCT = 4;
const PHOTO_DIR = path.join(__dirname, 'product-photos');
const REPORT_FILE = path.join(__dirname, 'catalog-report.html');
const FOLDER = 'catalog';
const ONLY_AI = process.argv.includes('--only-ai');
const REMOVED_REASON = 'Removed from catalogue';

const pool = new Pool({ connectionString: process.env.DATABASE_URL, ssl: { rejectUnauthorized: false }, max: 4 });
const query = async (text, params) => (await pool.query(text, params)).rows;
const one = async (text, params) => (await query(text, params))[0] || null;
const storage = () =>
  createClient(process.env.SUPABASE_URL, process.env.SUPABASE_SECRET_KEY, { auth: { persistSession: false } }).storage.from(BUCKET);

const slugify = (s) => s.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/(^-|-$)/g, '').slice(0, 60);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

/** Retries network failures (not HTTP errors) with backoff, so one dropped connection doesn't stop the run. */
async function withRetry(label, fn, tries = 3) {
  for (let i = 1; ; i++) {
    try {
      return await fn();
    } catch (err) {
      if (i >= tries || err.httpStatus) throw err;
      console.log(`  ~ ${label}: ${err.message}, retrying (${i}/${tries - 1})…`);
      await sleep(2000 * i);
    }
  }
}

/** Local AI photos for a product: [{ file, key }] with a content hash in the key, or null if any is missing. */
function localPhotos(slug) {
  const list = [];
  for (let n = 1; n <= PHOTOS_PER_PRODUCT; n++) {
    const file = path.join(PHOTO_DIR, `${slug}-${n}.jpg`);
    if (!fs.existsSync(file)) return null;
    const hash = crypto.createHash('sha1').update(fs.readFileSync(file)).digest('hex').slice(0, 10);
    list.push({ file, key: `${FOLDER}/${slug}-${n}-${hash}.jpg` });
  }
  return list;
}

const publicUrl = (key) => storage().getPublicUrl(key).data.publicUrl;

async function upload({ file, key }) {
  const { error } = await withRetry('upload', async () => {
    const r = await storage().upload(key, fs.readFileSync(file), { contentType: 'image/jpeg', upsert: true });
    if (r.error && /fetch failed|network/i.test(r.error.message)) throw new Error(r.error.message);
    return r;
  });
  if (error) throw new Error(`upload ${key} failed: ${error.message}`);
  return publicUrl(key);
}

async function ensureCategories() {
  for (const c of CATEGORIES) {
    await query(
      `insert into categories (name, slug, icon) values ($1, $2, $3)
       on conflict (slug) do update set name = excluded.name, icon = excluded.icon`,
      [c.name, c.slug, c.icon]
    );
  }
  // Old categories that nothing uses any more
  const removed = await query(
    `delete from categories c where c.slug <> all($1::text[])
       and not exists (select 1 from products p where p.category_id = c.id) returning slug`,
    [CATEGORIES.map((c) => c.slug)]
  );
  if (removed.length) console.log(`Removed unused categories: ${removed.map((r) => r.slug).join(', ')}`);
  const rows = await query('select id, slug from categories');
  return Object.fromEntries(rows.map((r) => [r.slug, r.id]));
}

/** The store that sells the catalogue: the first admin account (app_admins), as "Ecora Official". */
async function ensureStore() {
  const store = await one(
    `update profiles set role = 'admin', store_name = 'Ecora Official', seller_verified = true
     where lower(email) = (select lower(email) from app_admins order by email limit 1) returning id, email`
  );
  if (!store) throw new Error('The admin account has no profile yet. Sign in to the app once with it, then re-run.');
  return store.id;
}

/** Deletes files in catalog/ that no product references (old Openverse photos, replaced AI photos). */
async function cleanStorage() {
  const used = new Set((await query('select unnest(images) as url from products')).map((r) => r.url));
  const unused = [];
  for (let offset = 0; ; offset += 1000) {
    const { data, error } = await storage().list(FOLDER, { limit: 1000, offset });
    if (error) throw new Error(`list ${FOLDER} failed: ${error.message}`);
    data.filter((f) => f.id && !used.has(publicUrl(`${FOLDER}/${f.name}`))).forEach((f) => unused.push(`${FOLDER}/${f.name}`));
    if (data.length < 1000) break;
  }
  for (let i = 0; i < unused.length; i += 100) {
    const { error } = await storage().remove(unused.slice(i, i + 100));
    if (error) throw new Error(`remove failed: ${error.message}`);
  }
  return unused.length;
}

async function main() {
  const catId = await ensureCategories();
  const sellerId = await ensureStore();

  const existing = await query('select title, images from products where seller_id = $1', [sellerId]);
  const byTitle = new Map(existing.map((p) => [p.title, p]));

  const report = [];
  const hidden = [];
  let created = 0, updated = 0, uploaded = 0;

  for (const cat of CATEGORIES) {
    const rows = PRODUCTS[cat.slug];
    console.log(`\n${cat.name} (${rows.length})`);
    for (const [title, price, mrp, stock, materials, certifications, flags, carbonKg, , description] of rows) {
      const current = byTitle.get(title);
      const photos = localPhotos(slugify(title));
      let images = current ? current.images : [];
      if (photos) {
        images = [];
        for (const p of photos) {
          const url = publicUrl(p.key);
          if (!current || !current.images.includes(url)) { await upload(p); uploaded++; }
          images.push(url);
        }
      }
      const visible = images.length > 0 && (photos || !ONLY_AI);
      if (!visible) hidden.push(title);

      // Eco score and MRP clean-up are computed by the products_derive trigger
      const values = [
        sellerId, catId[cat.slug], title, description, price, Math.max(mrp, price), stock, images, materials, certifications,
        flags.includes('r'), flags.includes('b'), flags.includes('p'), flags.includes('l'), carbonKg, visible ? 'approved' : 'pending',
      ];
      if (current) {
        await query(
          `update products set category_id = $2, description = $4, price = $5, mrp = $6, stock = $7, images = $8,
             materials = $9, certifications = $10, recyclable = $11, biodegradable = $12, plastic_free = $13,
             locally_made = $14, carbon_footprint_kg = $15, status = $16, rejection_reason = null
           where seller_id = $1 and title = $3`,
          values
        );
        updated++;
      } else {
        await query(
          `insert into products (seller_id, category_id, title, description, price, mrp, stock, images, materials, certifications,
             recyclable, biodegradable, plastic_free, locally_made, carbon_footprint_kg, status)
           values ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14, $15, $16)`,
          values
        );
        created++;
      }
      console.log(`  ${visible ? '✓' : '-'} ${title}${photos ? ' (AI photos)' : visible ? ' (old photos)' : ' (hidden: no photos yet)'}`);
      report.push({ category: cat.name, title, price, images, ai: !!photos, visible });
    }
  }

  // Products that left the catalogue: delete them, or hide them when an order points at them
  const titles = Object.values(PRODUCTS).flat().map((r) => r[0]);
  const gone = `seller_id = $1 and title <> all($2::text[])`;
  const ordered = `exists (select 1 from order_items oi where oi.product_id = products.id)`;
  const deleted = await query(`delete from products where ${gone} and not ${ordered} returning title`, [sellerId, titles]);
  const retired = await query(
    `update products set status = 'rejected', rejection_reason = $3 where ${gone} and ${ordered} and status <> 'rejected' returning title`,
    [sellerId, titles, REMOVED_REASON]
  );
  await ensureCategories(); // drops the categories that the deleted products kept alive
  const removedFiles = await cleanStorage();

  const counts = await query(
    `select c.name, count(p.id) as n from categories c left join products p on p.category_id = c.id and p.status = 'approved'
     group by c.name order by c.name`
  );
  console.log(`\nDone: ${created} created, ${updated} updated, ${uploaded} photo(s) uploaded, ${removedFiles} unused file(s) deleted.`);
  if (deleted.length) console.log(`Deleted (removed from catalogue): ${deleted.length}`);
  if (retired.length) console.log(`Hidden (removed from catalogue, but in an order): ${retired.map((r) => r.title).join('; ')}`);
  if (hidden.length) console.log(`Hidden until they have photos (${hidden.length}): ${hidden.join('; ')}`);
  console.log('\nVisible products per category:');
  counts.forEach((c) => console.log(`  ${c.name.padEnd(24)} ${c.n}`));

  fs.writeFileSync(
    REPORT_FILE,
    `<!doctype html><meta charset="utf-8"><title>Ecora catalogue</title>
<style>body{font-family:system-ui;margin:24px;background:#f5f7f2}h2{margin-top:32px}.g{display:grid;grid-template-columns:repeat(auto-fill,minmax(200px,1fr));gap:12px}
.c{background:#fff;border-radius:12px;padding:8px;font-size:13px}.c img{width:100%;aspect-ratio:1;object-fit:cover;border-radius:8px}.q{color:#888}.h{opacity:.45}</style>
${CATEGORIES.map((c) => `<h2>${c.name}</h2><div class="g">${report
      .filter((r) => r.category === c.name)
      .map((r) => `<div class="c${r.visible ? '' : ' h'}">${r.images[0] ? `<img src="${r.images[0]}" loading="lazy">` : ''}<b>${r.title}</b><br>₹${r.price} <span class="q">${r.ai ? 'AI photos' : r.visible ? 'old photos' : 'hidden'}</span></div>`)
      .join('')}</div>`).join('')}`
  );
  console.log(`\nVisual check: ${REPORT_FILE}`);
}

main()
  .catch((err) => {
    console.error(`\nSeed failed: ${err.message}`);
    process.exitCode = 1;
  })
  .finally(() => pool.end());
