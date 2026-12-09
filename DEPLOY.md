# Deploying Quillo on Supabase and Vercel

You need: a free [Supabase](https://supabase.com) account, a free [Vercel](https://vercel.com) account, and a [GitHub](https://github.com) account. Nothing here costs money on the free tiers.

```
quillo-app/
  public/                 the website (index.html, supabase-bridge.js, config.js)
  supabase/migrations/    0001_init.sql   database tables, security rules, functions
  supabase/seed.sql       starter communities, gifts, challenges
  build.js                writes public/config.js from environment variables
  vercel.json             Vercel settings and security headers
```

## 1. Create the Supabase project

1. Go to supabase.com, sign in, and choose **New project**. Pick a name (Quillo), a strong database password (save it in a password manager), and the region closest to your users.
2. Wait about two minutes until the project is ready.

## 2. Create the database

1. In Supabase open **SQL Editor**, then **New query**.
2. Open `supabase/migrations/0001_init.sql` from this folder, copy everything into the editor, and press **Run**. It should finish with "Success. No rows returned".
3. Open a new query, paste `supabase/seed.sql`, and run it. This adds the starter communities, the four gifts and five challenges.
4. Check **Table Editor**: you should see `profiles`, `communities`, `posts`, `comments`, `votes` and the others, each marked with a shield (RLS enabled).

If the first script fails halfway, do not run it again on top of the partial result. Go to **Database > Tables**, delete the tables it created (or reset the project), and run it once from the start.

**Alternative with the CLI:** `npm i -g supabase`, then `supabase login`, `supabase link --project-ref YOUR-REF`, `supabase db push`. The SQL Editor route is simpler for a first deploy.

## 3. Configure sign-in

In Supabase open **Authentication**:

- **Providers > Email**: keep it enabled. Under password rules set a minimum length of 8 or more.
- **URL Configuration**: for now set **Site URL** to `http://localhost:3000`. You will change it in step 6 once you have your Vercel address.
- **Emails**: Supabase's built-in email sender is limited to a few messages per hour and is meant for testing. Before real users arrive, add your own SMTP provider under **Authentication > SMTP Settings** (Resend, Postmark, Brevo and others all work).

For quick local testing you can switch off **Confirm email** under Providers > Email. Turn it back on before launch.

## 4. Copy your two public values

Supabase **Project Settings > API**:

- **Project URL**, for example `https://abcdxyz.supabase.co`
- **anon public** key (or **Publishable key** in the newer dashboard)

These two are meant to be public. Never use or paste the **service_role** (secret) key anywhere in this project. `build.js` refuses to build if you do.

## 5. Try it on your computer (optional but recommended)

```bash
cd quillo-app
cp .env.example .env        # then edit .env and paste your two values
export $(grep -v '^#' .env | xargs)
npm run dev                 # builds config.js and serves http://localhost:3000
```

Create an account, join IndexInvestors, and publish a thesis. In Supabase **Table Editor > posts** you should see it. If you skip this step, the site simply runs on demo data.

## 6. Put the code on GitHub

```bash
cd quillo-app
git init
git add .
git commit -m "Quillo"
```

Create an empty repository on github.com (private is fine), then run the two commands GitHub shows you:

```bash
git remote add origin https://github.com/YOUR-NAME/quillo.git
git push -u origin main
```

`.gitignore` already keeps `.env` and `config.js` out of the repository.

## 7. Deploy on Vercel

1. On vercel.com choose **Add New > Project** and import the GitHub repository.
2. Vercel reads `vercel.json`, so leave **Framework Preset** as "Other" and do not change the build settings.
3. Open **Environment Variables** and add both, for Production, Preview and Development:
   - `SUPABASE_URL` = your Project URL
   - `SUPABASE_ANON_KEY` = your anon / publishable key
4. Press **Deploy**. When it finishes you get an address such as `https://quillo-abc.vercel.app`.

Changing an environment variable later needs a new deploy (**Deployments > Redeploy**), because the values are written into `config.js` during the build.

## 8. Tell Supabase your real address

Back in Supabase **Authentication > URL Configuration**:

- **Site URL**: `https://quillo-abc.vercel.app` (your Vercel address, or your own domain)
- **Redirect URLs**: add `https://quillo-abc.vercel.app/**` and, for Vercel preview deployments, `https://*-YOUR-VERCEL-TEAM.vercel.app/**`

Without this step the links in confirmation emails point to the wrong place.

## 9. Check that it works

Open your Vercel address and test, in order:

1. The feed loads and shows no demo posts.
2. **Create account** with an email. Confirm it by email if confirmation is on, then sign in.
3. Join a community, publish a thesis, and see it in the feed.
4. Vote, save, comment. Refresh the page: everything should still be there.
5. Open the site in a private window and signed out. You can read public communities but cannot vote or post.

## 10. Your own domain (optional)

Vercel **Settings > Domains** > add your domain and follow the DNS steps. Then update the **Site URL** in Supabase (step 8) to the new domain.

---

## What is connected, and what is not yet

Connected to the database: sign up and sign in, communities and joining (public and request-to-join for private), the feed, creating theses and discussions, voting on posts and comments, saving posts (limit 10 on the Free plan), comments, gifts with coins, challenges with XP, levels and learning streaks, and the Progress, Profile and nav details for the signed-in user. Level, XP, coins, plan and streak can only be changed by database functions, never by the browser.

Still demo or not built:

- **Buying coins and the paid plans (Plus, Student).** Real payments need Stripe (or similar). The browser blocks the coin purchase buttons with a message. The database is ready: `credit_coins(user, amount, ref)` can only be called with the service role and refuses to credit the same payment twice. To finish: create a Vercel serverless function (for example `api/stripe-webhook.js`) that verifies Stripe's webhook signature and calls `credit_coins`. Keep the Stripe secret key and the Supabase service_role key in Vercel environment variables, never in `public/`. The same webhook should set `profiles.plan` when someone subscribes.
- **Learning material.** The table and the level 30 rule exist, but the Learn pages still show the three sample books. Writing and publishing material is not wired up. Image uploads would need a Supabase Storage bucket.
- **Moderator tools, reports, search, notifications, email digests, profile editing.** The pages are design only.
- **Posts by community.** Community pages list the real posts of that community, but "About" and "Rules" text is generic.

## Safety checklist before real users

- [ ] Custom SMTP configured, Confirm email on.
- [ ] Redirect URLs list only your real addresses.
- [ ] In Supabase **Authentication > Rate Limits**, review the defaults. Consider enabling CAPTCHA for sign-up.
- [ ] You have never pasted the service_role key into the code or a Vercel variable that starts with `NEXT_PUBLIC` or is used by `build.js`.
- [ ] Run the Supabase **Security Advisor** (Database > Advisors) and fix anything it flags.
- [ ] Decide on a privacy policy and terms page, and age rules (the sketch mentions school clubs). Handle minors' data according to your local law.
- [ ] Take a database backup plan: Supabase free projects have no automatic backups, paid plans do.
- [ ] Keep the "educational discussion, not investment advice" wording visible. Check what financial-content rules apply where you operate before launching.
