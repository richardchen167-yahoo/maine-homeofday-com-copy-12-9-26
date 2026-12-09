import { cp, mkdir, readdir, writeFile, access } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const validStates = 'AL AK AZ AR CA CO CT DE FL GA HI ID IL IN IA KS KY LA ME MD MA MI MN MS MO MT NE NV NH NJ NM NY NC ND OH OK OR PA RI SC SD TN TX UT VT VA WA WV WI WY'.split(' ');
const state = (process.env.SI ?? '').trim().toUpperCase();
if (state && !validStates.includes(state)) throw new Error('SI must be a valid two-letter US state code.');
const output = path.join(root, 'supabase', `state-template-11-14-26${state ? `-${state}` : ''}`);
try {
  await access(output);
  throw new Error('Template output already exists; choose a new state or move the existing export before regenerating.');
} catch (error) {
  if (error.code !== 'ENOENT') throw error;
}
await mkdir(output, { recursive: true });
const rootFiles = ['package.json', 'package-lock.json', 'index.html', 'vite.config.mjs', 'tsconfig.json', 'tsconfig.app.json', 'tsconfig.node.json', 'tailwind.config.js', 'postcss.config.js', 'eslint.config.js', '.gitignore'];
for (const file of rootFiles) await cp(path.join(root, file), path.join(output, file));
for (const dir of ['src', 'public']) {
  await cp(path.join(root, dir), path.join(output, dir), {
    recursive: true,
    filter: (file) => !/(?:working| copy|_\(\d+\))/i.test(path.basename(file)),
  });
}
await mkdir(path.join(output, 'supabase'), { recursive: true });
await cp(path.join(root, 'supabase/config.toml'), path.join(output, 'supabase/config.toml'));
for (const dir of await readdir(path.join(root, 'supabase/functions'), { withFileTypes: true })) {
  if (dir.isDirectory()) await cp(path.join(root, 'supabase/functions', dir.name), path.join(output, 'supabase/functions', dir.name), { recursive: true });
}
for (const file of ['Setup_state-deployment-11-14-26.txt', 'turnkey_setup-11-14-26.sql', 'export-state-template.mjs']) {
  await cp(path.join(root, 'supabase', file), path.join(output, 'supabase', file));
}
const example = `VITE_STATE_INITIAL=${state || 'XX'}\nVITE_SUPABASE_URL=\nVITE_SUPABASE_ANON_KEY=\nVITE_MASTER_SUPABASE_URL=\nVITE_MASTER_SUPABASE_ANON_KEY=\n`;
await writeFile(path.join(output, '.env.example'), example);
if (state) await writeFile(path.join(output, '.env'), `VITE_STATE_INITIAL=${state}\n`);
await writeFile(path.join(output, 'README.txt'), `STATE TEMPLATE — 11-14-26\nTarget: ${state || 'choose SI before deployment'}\nRead supabase/Setup_state-deployment-11-14-26.txt first.\nUse SI=XX npm run template to create a state-specific copy, then work INSIDE that copy.\nThe export does not deploy, import data, copy secrets, or configure database connections.\nPreserve the target platform's provisioned credentials. Configure its shared master connection.\nHistorical migrations, cached deploy records, Indiana credentials, CSVs, and build output are deliberately excluded.\nThe shared frontend and all nine function sources are the template versions; do not globally replace state names in state maps.\n`);
const files = [];
async function inventory(dir) {
  for (const item of await readdir(dir, { withFileTypes: true })) {
    const file = path.join(dir, item.name);
    if (item.isDirectory()) await inventory(file);
    else files.push(path.relative(output, file));
  }
}
await inventory(output);
await writeFile(path.join(output, 'template-manifest.json'), JSON.stringify({ date: '11-14-26', state: state || null, files: files.sort() }, null, 2));
console.log(`Prepared ${files.length} files for ${state || 'a new state'}; Indiana was not modified.`);
