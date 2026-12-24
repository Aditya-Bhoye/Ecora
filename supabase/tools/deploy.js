// Deploys Ecora's Edge Functions and their secrets to Supabase, then wires up the email cron and payment flag.
// Usage: npm run deploy
// Needs in tools/.env: SUPABASE_ACCESS_TOKEN, SUPABASE_URL, DATABASE_URL, SUPABASE_SECRET_KEY
// Optional: GMAIL_USER + GMAIL_APP_PASSWORD (emails), CASHFREE_APP_ID + CASHFREE_SECRET_KEY + CASHFREE_ENV (online payments)
require('dotenv').config({ quiet: true });
const crypto = require('crypto');
const fs = require('fs');
const path = require('path');
const { execFileSync } = require('child_process');
const { Client } = require('pg');
const { createClient } = require('@supabase/supabase-js');
const sharp = require('sharp');

const ROOT = path.join(__dirname, '..', '..');
const FUNCTIONS = ['cashfree-create-order', 'cashfree-verify', 'cashfree-webhook', 'cancel-order', 'send-emails', 'unsubscribe'];
const env = process.env;

async function main() {
  for (const k of ['SUPABASE_ACCESS_TOKEN', 'SUPABASE_URL', 'DATABASE_URL', 'SUPABASE_SECRET_KEY']) {
    if (!env[k]) throw new Error(`Set ${k} in supabase/tools/.env`);
  }
  const ref = new URL(env.SUPABASE_URL).hostname.split('.')[0];
  const db = new Client({ connectionString: env.DATABASE_URL, ssl: { rejectUnauthorized: false } });
  await db.connect();

  // The cron job proves itself to send-emails with this shared secret
  let cronSecret = (await db.query("select value from app_settings where key = 'cron_secret'")).rows[0]?.value;
  if (!cronSecret) cronSecret = crypto.randomBytes(24).toString('hex');

  const secrets = { CRON_SECRET: cronSecret };
  for (const k of ['GMAIL_USER', 'GMAIL_APP_PASSWORD', 'CASHFREE_APP_ID', 'CASHFREE_SECRET_KEY', 'CASHFREE_ENV']) {
    if (env[k]) secrets[k] = env[k];
  }
  if (secrets.CASHFREE_APP_ID && !secrets.CASHFREE_ENV) secrets.CASHFREE_ENV = 'sandbox';

  console.log(`Setting ${Object.keys(secrets).length} secrets: ${Object.keys(secrets).join(', ')}`);
  const res = await fetch(`https://api.supabase.com/v1/projects/${ref}/secrets`, {
    method: 'POST',
    headers: { Authorization: `Bearer ${env.SUPABASE_ACCESS_TOKEN}`, 'Content-Type': 'application/json' },
    body: JSON.stringify(Object.entries(secrets).map(([name, value]) => ({ name, value }))),
  });
  if (!res.ok) throw new Error(`Setting secrets failed: ${res.status} ${await res.text()}`);

  for (const fn of FUNCTIONS) {
    console.log(`Deploying ${fn}…`);
    execFileSync('npx', ['-y', 'supabase@latest', 'functions', 'deploy', fn, '--project-ref', ref, '--use-api'], {
      cwd: ROOT,
      stdio: 'inherit',
      env: { ...env, SUPABASE_ACCESS_TOKEN: env.SUPABASE_ACCESS_TOKEN },
    });
  }

  // Logo for email headers
  const storage = createClient(env.SUPABASE_URL, env.SUPABASE_SECRET_KEY, { auth: { persistSession: false } }).storage.from('product-images');
  const { error } = await storage.upload('brand/ecora-logo.png', fs.readFileSync(path.join(ROOT, 'assets', 'ecora_logo.png')), {
    contentType: 'image/png',
    upsert: true,
  });
  if (error) throw new Error(`Logo upload failed: ${error.message}`);

  // Email banners: tools/email-art/<email type>.png|jpg, resized to 1200 px (PNG stays PNG for crisp illustrations)
  const ART = path.join(__dirname, 'email-art');
  const arts = fs.existsSync(ART) ? fs.readdirSync(ART).filter((f) => /^[a-z_]+\.(png|jpe?g|webp)$/i.test(f)) : [];
  for (const f of arts) {
    const kind = f.replace(/\.[^.]+$/, '').toLowerCase();
    const png = /\.png$/i.test(f);
    const img = sharp(path.join(ART, f)).resize({ width: 1200, withoutEnlargement: true });
    const buf = png ? await img.png({ compressionLevel: 9 }).toBuffer() : await img.jpeg({ quality: 82, mozjpeg: true }).toBuffer();
    const { error: artError } = await storage.upload(`brand/email/${kind}.${png ? 'png' : 'jpg'}`, buf, {
      contentType: png ? 'image/png' : 'image/jpeg',
      upsert: true,
    });
    if (artError) throw new Error(`Banner ${f} upload failed: ${artError.message}`);
  }
  if (arts.length) console.log(`Uploaded ${arts.length} email banner(s): ${arts.join(', ')}`);

  const online = secrets.CASHFREE_APP_ID && secrets.CASHFREE_SECRET_KEY ? 'true' : 'false';
  const settings = {
    cron_secret: cronSecret,
    send_emails_url: `${env.SUPABASE_URL}/functions/v1/send-emails`,
    online_payments: online,
  };
  for (const [key, value] of Object.entries(settings)) {
    await db.query('insert into app_settings (key, value) values ($1, $2) on conflict (key) do update set value = excluded.value', [key, value]);
  }
  await db.end();

  console.log(`\nDone. Emails: ${secrets.GMAIL_APP_PASSWORD ? 'on' : 'off (no Gmail app password yet)'}. ` +
    `Online payments: ${online === 'true' ? `on (${secrets.CASHFREE_ENV})` : 'off (COD only)'}.`);
  if (online === 'true') {
    console.log(`Cashfree webhook URL (add it in Cashfree dashboard → Developers → Webhooks): ${env.SUPABASE_URL}/functions/v1/cashfree-webhook`);
  }
}

main().catch((err) => {
  console.error(`\nDeploy failed: ${err.message}`);
  process.exitCode = 1;
});
