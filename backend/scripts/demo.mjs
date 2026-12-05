// Local wearable demo helper — no smartwatch, no Docker, no Supabase.
//
//   npm run demo:db     start a throwaway local PostgreSQL on port 54329 (leave it running)
//   npm run demo:setup  apply migrations + create the demo elder/caregiver and synthetic data
//   npm run demo:dev    start the backend with WEARABLE_DEMO_MODE=true against that database
//
// Every command reads backend/.env.demo (created from .env.demo.example) and refuses to run
// unless the database is on localhost, so demo data can never reach a real database.
import { spawn } from 'node:child_process';
import { copyFileSync, existsSync, readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const envFile = join(root, '.env.demo');
const DATA_DIR = join(root, '.demo-db');
const PORT = 54329;

function loadDemoEnv() {
  if (!existsSync(envFile)) {
    copyFileSync(join(root, '.env.demo.example'), envFile);
    console.log('Created backend/.env.demo from .env.demo.example');
  }
  const env = {};
  for (const line of readFileSync(envFile, 'utf8').split(/\r?\n/)) {
    const m = line.match(/^\s*([A-Z0-9_]+)\s*=\s*(.*)\s*$/);
    if (m) env[m[1]] = m[2].replace(/^["']|["']$/g, '');
  }
  const host = new URL(env.DATABASE_URL).hostname;
  if (!['localhost', '127.0.0.1', '::1'].includes(host)) {
    console.error('Refusing: the demo DATABASE_URL must point at localhost.');
    process.exit(1);
  }
  if (env.WEARABLE_DEMO_MODE !== 'true') {
    console.error('Refusing: WEARABLE_DEMO_MODE must be true in backend/.env.demo.');
    process.exit(1);
  }
  // DOTENV_CONFIG_PATH makes the app's `dotenv/config` read .env.demo instead of the real .env.
  return { ...process.env, ...env, DOTENV_CONFIG_PATH: envFile };
}

function run(cmd, args, env) {
  return new Promise((resolve, reject) => {
    const child = spawn(cmd, args, { cwd: root, env, stdio: 'inherit', shell: process.platform === 'win32' });
    child.on('exit', (code) => (code === 0 ? resolve() : reject(new Error(`${cmd} ${args.join(' ')} exited with ${code}`))));
  });
}

/**
 * Creates the demo database as UTF-8 if it doesn't exist. On Windows a default cluster is
 * WIN1252, which can't store Hindi (or any non-Latin) text; production (Supabase) is UTF-8,
 * so the demo must be too. An existing non-UTF-8 database is left untouched, with a warning.
 */
async function ensureUtf8Database(pg, name) {
  if (!/^[a-z_][a-z0-9_]*$/.test(name)) throw new Error(`Unexpected demo database name: ${name}`);
  const client = pg.getPgClient();
  await client.connect();
  try {
    const { rows } = await client.query('SELECT pg_encoding_to_char(encoding) AS enc FROM pg_database WHERE datname = $1', [name]);
    if (rows.length === 0) {
      await client.query(`CREATE DATABASE "${name}" WITH ENCODING 'UTF8' LC_COLLATE 'C' LC_CTYPE 'C' TEMPLATE template0`);
      console.log(`Created UTF-8 demo database "${name}". Run \`npm run demo:setup\` to migrate and seed it.`);
    } else if (rows[0].enc !== 'UTF8') {
      console.warn(
        `\nWARNING: demo database "${name}" uses ${rows[0].enc}, which can't store Hindi text. ` +
          'Change the database name in DATABASE_URL/DIRECT_URL in backend/.env.demo (e.g. sathi_demo_utf8), ' +
          'restart `npm run demo:db` (it creates the new one as UTF-8), then run `npm run demo:setup`.\n',
      );
    }
  } finally {
    await client.end();
  }
}

async function startDb() {
  const env = loadDemoEnv();
  const dbName = decodeURIComponent(new URL(env.DATABASE_URL).pathname.replace(/^\//, ''));
  const { default: EmbeddedPostgres } = await import('embedded-postgres');
  const pg = new EmbeddedPostgres({
    databaseDir: DATA_DIR,
    user: 'sathi_demo',
    password: 'sathi_demo',
    port: PORT,
    persistent: true,
    // New clusters are UTF-8 regardless of the machine's code page.
    initdbFlags: ['--encoding=UTF8', '--locale=C'],
  });
  if (!existsSync(join(DATA_DIR, 'PG_VERSION'))) await pg.initialise();
  await pg.start();
  await ensureUtf8Database(pg, dbName);
  console.log(`\nDemo PostgreSQL is running on localhost:${PORT} (data in backend/.demo-db). Leave this window open; Ctrl+C to stop.`);
  const stop = async () => {
    await pg.stop();
    process.exit(0);
  };
  process.on('SIGINT', stop);
  process.on('SIGTERM', stop);
}

const command = process.argv[2];
try {
  if (command === 'db') await startDb();
  else if (command === 'setup') {
    const env = loadDemoEnv();
    await run('npx', ['prisma', 'migrate', 'deploy'], env);
    await run('npx', ['tsx', 'scripts/demo-seed.ts'], env);
  } else if (command === 'seed') await run('npx', ['tsx', 'scripts/demo-seed.ts'], loadDemoEnv());
  else if (command === 'dev') await run('npx', ['tsx', 'watch', 'src/server.ts'], loadDemoEnv());
  else {
    console.log('Usage: node scripts/demo.mjs <db|setup|seed|dev>');
    process.exit(1);
  }
} catch (err) {
  console.error(err.message);
  process.exit(1);
}
