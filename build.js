// Vercel build step: writes public/config.js from environment variables.
// SUPABASE_URL and SUPABASE_ANON_KEY are public values by design (the anon key is safe in the browser
// because Row Level Security protects the data). Never put the service_role key here.
const fs = require('fs');
const url = (process.env.SUPABASE_URL || '').trim();
const key = (process.env.SUPABASE_ANON_KEY || '').trim();
function isSecretKey(k) {
  if (k.startsWith('sb_secret_')) return true;                 // new-style secret key
  try {                                                         // old-style JWT keys carry a "role" claim
    const payload = JSON.parse(Buffer.from(k.split('.')[1], 'base64url').toString());
    return payload.role === 'service_role';
  } catch (e) { return false; }
}
if (isSecretKey(key)) {
  console.error('Refusing to build: SUPABASE_ANON_KEY is a secret (service_role) key. Use the anon / publishable key.');
  process.exit(1);
}
if (!url || !key) {
  console.warn('SUPABASE_URL / SUPABASE_ANON_KEY not set. The site will run in demo mode.');
}
const body = 'window.QUILLO_CONFIG=' + JSON.stringify({ SUPABASE_URL: url, SUPABASE_ANON_KEY: key }) + ';\n';
fs.writeFileSync(__dirname + '/public/config.js', body);
console.log('Wrote public/config.js (' + (url && key ? 'Supabase configured' : 'demo mode') + ')');
