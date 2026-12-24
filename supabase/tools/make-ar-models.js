// Builds the product cut-outs for "Try in your room" (the live camera try-on in the app).
//
// For every approved product it:
//   1. fills in a typical real-world size when none has been entered (flagged as an estimate, so the app
//      says "approx."; a size entered by the seller is always kept). The try-on uses it for true scale,
//   2. cuts the product out of its front photo with a local AI model (the background becomes transparent),
//   3. uploads the PNG to product-images/cutouts/ and links it to the product.
//
// Usage: node make-ar-models.js [--force] [--only "title words"] [--preview]
//   --force    rebuild cut-outs that already exist
//   --only     limit to products whose title contains the words
//   --preview  write the cut-outs to ar-preview/ instead of uploading (to check them)
require('dotenv').config({ quiet: true });
const fs = require('fs');
const path = require('path');
const sharp = require('sharp');
const { Client } = require('pg');
const { createClient } = require('@supabase/supabase-js');
const { removeBackground } = require('@imgly/background-removal-node');

const args = process.argv.slice(2);
const FORCE = args.includes('--force');
const PREVIEW = args.includes('--preview');
const ONLY = args.includes('--only') ? args[args.indexOf('--only') + 1].toLowerCase() : null;
const BUCKET = process.env.SUPABASE_STORAGE_BUCKET || 'product-images';
const FOLDER = 'cutouts';

// Typical sizes in cm, width x height x depth, of the product as photographed (a set means the whole set).
// These are estimates for the catalogue; sellers can enter exact sizes in the product form.
const SIZES = {
  'Aloe Vera Gel': [7, 9, 7],
  'Areca Leaf Plates': [25.4, 12, 25.4],
  'Baking Soda': [12, 20, 8],
  'Bamboo Bath Mat': [70, 1.5, 45],
  'Bamboo Bathroom Organiser Tray': [30, 4, 15],
  'Bamboo Bread Bin': [38, 20, 25],
  'Bamboo Clothes Hangers': [44, 22, 6],
  'Bamboo Comb': [18, 5, 0.8],
  'Bamboo Cotton Buds': [7.5, 8, 7.5],
  'Bamboo Cutlery Travel Set': [22, 6, 4],
  'Bamboo Cutting Board': [45, 2, 30],
  'Bamboo Desk Organiser': [25, 12, 15],
  'Bamboo Hair Clips': [12, 1, 8],
  'Bamboo Laptop Stand': [28, 15, 24],
  'Bamboo Salad Servers': [30, 2, 8],
  'Bamboo Serving Tray': [40, 6, 28],
  'Bamboo Soap Dish': [12, 2.5, 8.5],
  'Bamboo Spatula & Spoon Set': [30, 2, 20],
  'Bamboo Straws with Cleaning Brush': [22, 1.5, 12],
  'Bamboo Tea Light Holders': [26, 5, 6],
  'Beeswax Food Wraps': [20, 2, 20],
  'Charcoal Face Wash Bar': [8, 3, 5.5],
  'Clay Cooking Pot': [20, 16, 20],
  'Clay Face Mask': [7, 6, 7],
  'Clay Kadai': [30, 9, 25.4],
  'Clay Kulhad Cups': [22, 8, 15],
  'Clay Tawa': [25.4, 2.5, 25.4],
  'Coconut Coir Broom': [25, 100, 10],
  'Coconut Coir Scrubbers': [10, 8, 10],
  'Coconut Laundry Soap Bars': [15, 4, 9],
  'Coconut Shell Bowls': [27, 6, 13],
  'Coconut Shell Ladle & Spoon Set': [30, 4, 10],
  'Conditioner Bar': [7, 3, 7],
  'Cotton Floor Mop Refill': [40, 3, 12],
  'Cotton Laundry Bag': [50, 70, 20],
  'Glass Spray Bottle': [7.5, 22, 7.5],
  'Glass Storage Jars with Bamboo Lids': [42, 15, 10],
  'Granite Mortar & Pestle': [13, 16, 13],
  'Hemp Denim Jacket': [55, 70, 15],
  'Khadi Kurta': [55, 100, 10],
  'Kids Bamboo Toothbrush': [16, 2, 8],
  'Linen Shirt': [52, 75, 10],
  'Lip Balm in Paper Tube': [2, 7, 2],
  'Loofah Dish Sponges': [20, 5, 12],
  'Mango Wood Lunch Box': [18, 9, 12],
  'Menstrual Cup': [4.5, 7, 4.5],
  'Natural Kajal': [3, 6, 3],
  'Natural Loofah Sponge': [18, 8, 12],
  'Neem & Tulsi Handmade Soap': [18, 3.5, 9],
  'Neem Datun Sticks': [18, 4, 6],
  'Neem Wood Ladle Set': [32, 3, 18],
  'Newspaper Bin Liners': [30, 8, 20],
  'Organic Cotton Kitchen Towels': [25, 6, 20],
  'Organic Cotton Makeup Remover Pads': [8, 4, 8],
  'Organic Cotton Roti Wraps': [25, 3, 25],
  'Organic Cotton T-Shirt': [50, 70, 8],
  'Plastic-Free Deodorant': [5, 12, 5],
  'Reusable Microfibre-Free Cleaning Cloths': [20, 6, 20],
  'Sarkanda Reed Straws': [20, 3, 8],
  'Silk Dental Floss': [3, 6, 3],
  'Sisal Scrub Brush': [14, 6, 6],
  'Soapnut Laundry Kit': [18, 24, 8],
  'Solid Bamboo Kids Bowl & Spoon Set': [13, 7, 13],
  'Solid Dish Soap Bar with Coir Scrubber': [14, 5, 9],
  'Swedish Dishcloths': [20, 3, 17],
  'Terracotta Water Bottle': [10, 26, 10],
  'Vegan Food Wraps': [20, 2, 20],
  'Vetiver (Khus) Bath Scrubber': [14, 8, 5],
  'White Vinegar': [8, 26, 8],
  'Wooden Clothes Pegs': [15, 6, 10],
  'Wooden Dish Brush': [7, 24, 5],
  'Wooden Massage Roller': [15, 6, 10],
  'Wooden Rolling Pin & Board': [35, 4, 25],
  'Wooden Salad Bowl': [25, 10, 25],
};
const sizeFor = (title) => Object.entries(SIZES).find(([k]) => title.startsWith(k))?.[1];

// ---------- cut-out ----------

/** Cuts the product out of its photo with a local AI segmentation model (runs on this PC, nothing is sent
 *  anywhere), then crops to the product. Returns an RGBA PNG and its aspect, or null when nothing is found. */
async function cutout(buffer) {
  const blob = await removeBackground(new Blob([buffer], { type: 'image/jpeg' }), { model: 'medium', output: { format: 'image/png' } });
  const { data, info } = await sharp(Buffer.from(await blob.arrayBuffer())).ensureAlpha().raw().toBuffer({ resolveWithObject: true });
  const { width: w, height: h } = info;
  let minX = w, minY = h, maxX = 0, maxY = 0, solid = 0;
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      if (data[(y * w + x) * 4 + 3] > 24) {
        solid++;
        if (x < minX) minX = x;
        if (x > maxX) maxX = x;
        if (y < minY) minY = y;
        if (y > maxY) maxY = y;
      }
    }
  }
  if (solid < w * h * 0.03 || maxX <= minX || maxY <= minY) return null;
  const pad = 4;
  const left = Math.max(0, minX - pad), top = Math.max(0, minY - pad);
  const cw = Math.min(w - left, maxX - minX + 1 + pad * 2), ch = Math.min(h - top, maxY - minY + 1 + pad * 2);
  const png = await sharp(data, { raw: { width: w, height: h, channels: 4 } })
    .extract({ left, top, width: cw, height: ch })
    .resize(1024, 1024, { fit: 'inside', withoutEnlargement: true })
    .png({ compressionLevel: 9 })
    .toBuffer();
  const meta = await sharp(png).metadata();
  // The product runs off the photo on a side: the model will show it a little cut off
  let edge = 0;
  for (let x = 0; x < w; x++) edge += (data[x * 4 + 3] > 200) + (data[((h - 1) * w + x) * 4 + 3] > 200);
  for (let y = 0; y < h; y++) edge += (data[y * w * 4 + 3] > 200) + (data[(y * w + w - 1) * 4 + 3] > 200);
  const clipped = edge > (w + h) * 0.08;
  return { png, aspect: meta.width / meta.height, clipped };
}

// ---------- main ----------

async function main() {
  const db = new Client({ connectionString: process.env.DATABASE_URL, ssl: process.env.DATABASE_SSL === 'false' ? false : { rejectUnauthorized: false } });
  await db.connect();
  const storage = createClient(process.env.SUPABASE_URL, process.env.SUPABASE_SECRET_KEY, { auth: { persistSession: false } }).storage.from(BUCKET);
  const previewDir = path.join(__dirname, 'ar-preview');
  if (PREVIEW) fs.mkdirSync(previewDir, { recursive: true });
  try {
    // 1. Estimated sizes where none was entered
    const missing = (await db.query("select id, title from products where status = 'approved' and width_cm is null")).rows;
    let sized = 0;
    for (const p of missing) {
      const s = sizeFor(p.title);
      if (!s) continue;
      if (!PREVIEW) {
        await db.query('update products set width_cm = $2, height_cm = $3, depth_cm = $4, size_estimated = true where id = $1 and width_cm is null', [p.id, ...s]);
      }
      sized++;
    }
    console.log(`Sizes: ${sized} filled in as estimates${PREVIEW ? ' (preview: not saved)' : ''}; ${missing.length - sized} without a known size.`);

    // 2–4. Models
    const rows = (await db.query(
      "select id, title, images, width_cm, height_cm, depth_cm, cutout_image from products where status = 'approved' order by title")).rows;
    let built = 0, skipped = 0;
    for (const p of rows) {
      if (ONLY && !p.title.toLowerCase().includes(ONLY)) continue;
      if (!p.images?.length) { skipped++; continue; }
      if (p.cutout_image && !FORCE && !PREVIEW) continue;
      let photo;
      for (let attempt = 1; attempt <= 3 && !photo; attempt++) {
        try {
          const res = await fetch(p.images[0]);
          if (res.ok) photo = Buffer.from(await res.arrayBuffer());
        } catch {
          await new Promise((r) => setTimeout(r, 1500 * attempt)); // network blip: try again
        }
      }
      if (!photo) { console.log(`  ! ${p.title}: could not download the photo, skipped`); skipped++; continue; }
      let cut;
      try {
        cut = await cutout(photo);
      if (!cut) { console.log(`  ! ${p.title}: no product found in the photo, skipped`); skipped++; continue; }
      if (PREVIEW) {
        const slug = p.title.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '');
        fs.writeFileSync(path.join(previewDir, `${slug}.png`), cut.png);
      } else {
        const key = `${FOLDER}/${p.id}-${Date.now()}.png`;
        const { error } = await storage.upload(key, cut.png, { contentType: 'image/png', upsert: true });
        if (error) throw new Error(`${p.title}: ${error.message}`);
        const url = storage.getPublicUrl(key).data.publicUrl;
        await db.query('update products set cutout_image = $2 where id = $1', [p.id, url]);
        // Drop the previous cut-out of this product, if any
        if (p.cutout_image) await storage.remove([p.cutout_image.split(`/${BUCKET}/`).pop()]).catch(() => {});
      }
      } catch (e) {
        // One product failing (e.g. a network blip during upload) should not stop the rest
        console.log(`  ! ${p.title}: ${e.message}, skipped (run again to retry)`);
        skipped++;
        continue;
      }
      built++;
      console.log(`  ✓ ${p.title}  ${(cut.png.length / 1024).toFixed(0)} KB${cut.clipped ? '  [photo edge cuts it off]' : ''}`);
    }
    console.log(`Cut-outs: ${built} made${PREVIEW ? ' into ar-preview/' : ' and uploaded'}, ${skipped} skipped.`);
  } finally {
    await db.end();
  }
}

main().catch((err) => {
  console.error(err.message);
  process.exitCode = 1;
});
