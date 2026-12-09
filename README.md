# Quillo

Investment discussion and learning platform. A static website (`public/`) backed by Supabase (database, sign-in, security rules) and hosted on Vercel.

- **Deploy it:** follow [DEPLOY.md](DEPLOY.md).
- **Without Supabase values** the site runs on built-in demo data, so you can open `public/index.html` or run `npm run dev` straight away.
- **Database:** `supabase/migrations/0001_init.sql` (tables, Row Level Security, functions) and `supabase/seed.sql`.
- **How the site talks to the database:** `public/supabase-bridge.js`. It uses only the public anon key. All permission rules live in the database.
