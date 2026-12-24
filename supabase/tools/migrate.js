// Applies supabase/migrations/*.sql in order, once each (tracked in public.schema_migrations).
// Usage: npm run migrate   (needs DATABASE_URL in tools/.env)
require('dotenv').config({ quiet: true });
const fs = require('fs');
const path = require('path');
const { Client } = require('pg');

const DIR = path.join(__dirname, '..', 'migrations');

async function main() {
  if (!process.env.DATABASE_URL) throw new Error('Set DATABASE_URL in supabase/tools/.env');
  const client = new Client({
    connectionString: process.env.DATABASE_URL,
    ssl: process.env.DATABASE_SSL === 'false' ? false : { rejectUnauthorized: false },
  });
  await client.connect();
  // Always close the connection, or a failed migration leaves the process hanging
  try {
    await run(client);
  } finally {
    await client.end();
  }
}

async function run(client) {
  await client.query('create table if not exists public.schema_migrations (name text primary key, applied_at timestamptz not null default now())');
  await client.query('alter table public.schema_migrations enable row level security');
  const done = new Set((await client.query('select name from public.schema_migrations')).rows.map((r) => r.name));

  for (const file of fs.readdirSync(DIR).filter((f) => f.endsWith('.sql')).sort()) {
    if (done.has(file)) continue;
    process.stdout.write(`Applying ${file}… `);
    try {
      await client.query('begin');
      await client.query(fs.readFileSync(path.join(DIR, file), 'utf8'));
      await client.query('insert into public.schema_migrations (name) values ($1)', [file]);
      await client.query('commit');
      console.log('done');
    } catch (err) {
      await client.query('rollback');
      console.log('FAILED');
      throw new Error(`${file}: ${err.message}${err.position ? ` (at character ${err.position})` : ''}`);
    }
  }
  console.log('Database is up to date.');
}

main().catch((err) => {
  console.error(err.message);
  process.exitCode = 1;
});
