-- Quillo database schema. Run once on a new Supabase project.
-- Every table has Row Level Security enabled. The browser only ever uses the anon key,
-- so all rules that matter (who can read, who can write, coins, votes) are enforced here.


-- ---------------------------------------------------------------- profiles
create table public.profiles (
  id          uuid primary key references auth.users(id) on delete cascade,
  username    text not null unique check (username ~ '^[A-Za-z0-9_]{3,24}$'),
  display_name text,
  verified    boolean not null default false,
  level       int  not null default 1 check (level >= 1),
  xp          int  not null default 0 check (xp >= 0),
  plan        text not null default 'free' check (plan in ('free','plus','student')),
  coins       int  not null default 0 check (coins >= 0),
  streak      int  not null default 0,
  best_streak int  not null default 0,
  created_at  timestamptz not null default now()
);

-- New auth user -> profile row. Username comes from sign-up metadata when valid.
create function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  wanted text := nullif(new.raw_user_meta_data->>'username','');
  final  text;
begin
  if wanted is null or wanted !~ '^[A-Za-z0-9_]{3,24}$' or exists (select 1 from profiles where username = wanted) then
    final := 'user_' || substr(replace(new.id::text,'-',''),1,10);
  else
    final := wanted;
  end if;
  insert into profiles (id, username, display_name) values (new.id, final, final);
  return new;
end $$;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

-- ------------------------------------------------------------ communities
create table public.communities (
  id           text primary key check (id ~ '^[a-z0-9_-]{2,32}$'),
  name         text not null unique check (char_length(name) between 3 and 60),
  description  text not null default '' check (char_length(description) <= 400),
  type         text not null default 'public' check (type in ('public','private')),
  tags         text[] not null default '{}',
  member_count int  not null default 0,
  created_by   uuid references public.profiles(id) on delete set null,
  created_at   timestamptz not null default now()
);

create table public.community_members (
  community_id text not null references public.communities(id) on delete cascade,
  user_id      uuid not null references public.profiles(id) on delete cascade,
  role         text not null default 'member' check (role in ('member','moderator')),
  status       text not null default 'active' check (status in ('active','pending')),
  created_at   timestamptz not null default now(),
  primary key (community_id, user_id)
);

create function public.is_member(cid text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from community_members
                 where community_id = cid and user_id = auth.uid() and status = 'active')
$$;
create function public.is_mod(cid text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from community_members
                 where community_id = cid and user_id = auth.uid() and status = 'active' and role = 'moderator')
$$;
create function public.can_read_community(cid text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from communities c
                 where c.id = cid and (c.type = 'public' or public.is_member(c.id)))
$$;

create function public.sync_member_count() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  update communities c set member_count = (
    select count(*) from community_members m where m.community_id = c.id and m.status = 'active')
  where c.id = coalesce(new.community_id, old.community_id);
  return null;
end $$;
create trigger members_count after insert or update or delete on public.community_members
  for each row execute function public.sync_member_count();

-- The creator of a community becomes its moderator.
create function public.add_creator_as_mod() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.created_by is not null then
    insert into community_members (community_id, user_id, role, status)
    values (new.id, new.created_by, 'moderator', 'active') on conflict do nothing;
  end if;
  return new;
end $$;
create trigger community_creator after insert on public.communities
  for each row execute function public.add_creator_as_mod();

-- ------------------------------------------------------------------ posts
create table public.posts (
  id             bigint generated always as identity primary key,
  author_id      uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  community_id   text not null references public.communities(id) on delete cascade,
  kind           text not null check (kind in ('thesis','discussion')),
  title          text not null check (char_length(title) between 5 and 200),
  claim          text,
  context        text,
  evidence       text,
  sources        text[] not null default '{}',
  risks          text,
  open_question  text,
  would_change   text,
  body           text,
  topic          text,
  source_link    text,
  unconfirmed    boolean not null default false,
  disclosure     text not null default 'I hold no position',
  score          int not null default 0,
  comment_count  int not null default 0,
  boosted        boolean not null default false,
  created_at     timestamptz not null default now(),
  constraint thesis_needs_parts check (
    kind <> 'thesis' or (coalesce(trim(claim),'') <> '' and coalesce(trim(evidence),'') <> '' and coalesce(trim(risks),'') <> '')),
  constraint discussion_needs_body check (
    kind <> 'discussion' or coalesce(trim(body),'') <> '')
);
create index posts_created_idx on public.posts (created_at desc);
create index posts_community_idx on public.posts (community_id, created_at desc);

-- Paid placement is set by the server from the author's plan. Clients cannot choose it.
create function public.posts_before_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.score := 0; new.comment_count := 0;
  new.boosted := coalesce((select plan <> 'free' from profiles where id = new.author_id), false);
  return new;
end $$;
create trigger posts_bi before insert on public.posts
  for each row execute function public.posts_before_insert();

-- Feed view: the sketch's post shape, joined with author and streak.
create view public.posts_feed with (security_invoker = true) as
  select p.*, pr.username, pr.level as author_level, pr.streak as author_streak, pr.verified as author_verified
  from public.posts p join public.profiles pr on pr.id = p.author_id;

-- ------------------------------------------------------------- comments
create table public.comments (
  id         bigint generated always as identity primary key,
  post_id    bigint not null references public.posts(id) on delete cascade,
  author_id  uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  parent_id  bigint references public.comments(id) on delete cascade,
  kind       text not null default 'Opinion' check (kind in ('Counterargument','Source','Question','Correction','Opinion')),
  body       text not null check (char_length(body) between 1 and 5000),
  score      int not null default 0,
  created_at timestamptz not null default now()
);
create index comments_post_idx on public.comments (post_id, created_at);

create function public.comments_after_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  update posts set comment_count = comment_count + 1 where id = new.post_id;
  return new;
end $$;
create trigger comments_ai after insert on public.comments
  for each row execute function public.comments_after_insert();
create function public.comments_after_delete() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  update posts set comment_count = greatest(comment_count - 1, 0) where id = old.post_id;
  return old;
end $$;
create trigger comments_ad after delete on public.comments
  for each row execute function public.comments_after_delete();

create view public.comments_feed with (security_invoker = true) as
  select c.*, pr.username, pr.level as author_level, pr.streak as author_streak
  from public.comments c join public.profiles pr on pr.id = c.author_id;

-- ---------------------------------------------------------------- votes
create table public.votes (
  user_id     uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  target_type text not null check (target_type in ('post','comment')),
  target_id   bigint not null,
  value       smallint not null check (value in (-1,1)),
  primary key (user_id, target_type, target_id)
);

-- value: 1, -1, or 0 to remove the vote. The score changes by the difference.
create function public.cast_vote(p_type text, p_id bigint, p_value int) returns int
language plpgsql security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  old_v int := 0;
  new_score int;
begin
  if uid is null then raise exception 'not signed in' using errcode = '28000'; end if;
  if p_value not in (-1,0,1) then raise exception 'bad vote'; end if;
  if p_type = 'post' then
    if not exists (select 1 from posts p where p.id = p_id and public.can_read_community(p.community_id)) then
      raise exception 'post not found'; end if;
  elsif p_type = 'comment' then
    if not exists (select 1 from comments c join posts p on p.id = c.post_id
                   where c.id = p_id and public.can_read_community(p.community_id)) then
      raise exception 'comment not found'; end if;
  else raise exception 'bad target'; end if;

  select value into old_v from votes where user_id = uid and target_type = p_type and target_id = p_id;
  old_v := coalesce(old_v, 0);
  if p_value = 0 then
    delete from votes where user_id = uid and target_type = p_type and target_id = p_id;
  else
    insert into votes (user_id, target_type, target_id, value) values (uid, p_type, p_id, p_value)
    on conflict (user_id, target_type, target_id) do update set value = excluded.value;
  end if;
  if p_type = 'post' then
    update posts set score = score + (p_value - old_v) where id = p_id returning score into new_score;
  else
    update comments set score = score + (p_value - old_v) where id = p_id returning score into new_score;
  end if;
  return new_score;
end $$;

-- ----------------------------------------------------------- saved posts
create table public.saved_posts (
  user_id    uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  post_id    bigint not null references public.posts(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, post_id)
);
create function public.saved_limit() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if (select plan from profiles where id = new.user_id) = 'free'
     and (select count(*) from saved_posts where user_id = new.user_id) >= 10 then
    raise exception 'Free plan allows 10 saved analyses' using errcode = 'P0001';
  end if;
  return new;
end $$;
create trigger saved_limit_bi before insert on public.saved_posts
  for each row execute function public.saved_limit();

-- ------------------------------------------------- gifts and coin ledger
create table public.gift_catalog (
  id          smallint primary key,
  name        text not null,
  price_coins int not null check (price_coins > 0),
  sort        smallint not null default 0
);
create table public.gifts_sent (
  id          bigint generated always as identity primary key,
  from_user   uuid not null references public.profiles(id) on delete cascade,
  to_user     uuid not null references public.profiles(id) on delete cascade,
  post_id     bigint references public.posts(id) on delete set null,
  gift_id     smallint not null references public.gift_catalog(id),
  price_coins int not null,
  created_at  timestamptz not null default now(),
  check (from_user <> to_user)
);
create table public.coin_ledger (
  id         bigint generated always as identity primary key,
  user_id    uuid not null references public.profiles(id) on delete cascade,
  delta      int not null,
  reason     text not null,   -- 'purchase' | 'gift_sent' | 'adjustment'
  ref        text,            -- payment id or gift id. Unique per reason, so a payment can be credited once.
  created_at timestamptz not null default now()
);
create unique index coin_ledger_ref_once on public.coin_ledger (reason, ref) where ref is not null;

create function public.send_gift(p_post bigint, p_gift smallint) returns int
language plpgsql security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  g gift_catalog%rowtype;
  author uuid;
  left_coins int;
begin
  if uid is null then raise exception 'not signed in' using errcode = '28000'; end if;
  select * into g from gift_catalog where id = p_gift;
  if not found then raise exception 'unknown gift'; end if;
  select p.author_id into author from posts p
   where p.id = p_post and public.can_read_community(p.community_id);
  if author is null then raise exception 'post not found'; end if;
  if author = uid then raise exception 'You cannot gift yourself'; end if;

  perform 1 from profiles where id = uid for update;          -- serialise concurrent spends
  update profiles set coins = coins - g.price_coins where id = uid returning coins into left_coins;
  -- profiles.coins has a >= 0 check, so an overspend raises and rolls everything back.
  insert into gifts_sent (from_user, to_user, post_id, gift_id, price_coins) values (uid, author, p_post, g.id, g.price_coins);
  insert into coin_ledger (user_id, delta, reason, ref) values (uid, -g.price_coins, 'gift_sent', null);
  return left_coins;
end $$;

-- Only the server (service role, e.g. a payment webhook) may add coins.
create function public.credit_coins(p_user uuid, p_amount int, p_ref text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if p_amount <= 0 then raise exception 'bad amount'; end if;
  insert into coin_ledger (user_id, delta, reason, ref) values (p_user, p_amount, 'purchase', p_ref);
  update profiles set coins = coins + p_amount where id = p_user;
end $$;
revoke all on function public.credit_coins(uuid,int,text) from public, anon, authenticated;
grant execute on function public.credit_coins(uuid,int,text) to service_role;

-- -------------------------------------------- challenges, streaks, levels
create table public.challenges (
  id        text primary key,
  title     text not null,
  summary   text not null,
  xp        int not null,
  minutes   int not null,
  icon      text not null default 'target',
  sort      smallint not null default 0
);
create table public.challenge_completions (
  user_id      uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  challenge_id text not null references public.challenges(id) on delete cascade,
  day          date not null default current_date,
  primary key (user_id, challenge_id, day)
);
create table public.learning_days (
  user_id uuid not null references public.profiles(id) on delete cascade,
  day     date not null,
  primary key (user_id, day)
);

-- Streaks count only days with a finished challenge or lesson. Posting and commenting do not count.
create function public.recompute_streak(p_user uuid) returns void
language plpgsql security definer set search_path = public as $$
declare
  d date := current_date;
  n int := 0;
  best int;
begin
  if not exists (select 1 from learning_days where user_id = p_user and day = d) then d := d - 1; end if;
  while exists (select 1 from learning_days where user_id = p_user and day = d) loop
    n := n + 1; d := d - 1;
  end loop;
  select greatest(best_streak, n) into best from profiles where id = p_user;
  update profiles set streak = n, best_streak = best where id = p_user;
end $$;
revoke all on function public.recompute_streak(uuid) from public, anon, authenticated;

create function public.complete_challenge(p_id text) returns table (xp int, level int, streak int)
language plpgsql security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  c challenges%rowtype;
begin
  if uid is null then raise exception 'not signed in' using errcode = '28000'; end if;
  select * into c from challenges where id = p_id;
  if not found then raise exception 'unknown challenge'; end if;
  insert into challenge_completions (user_id, challenge_id) values (uid, p_id);  -- once per day (primary key)
  insert into learning_days (user_id, day) values (uid, current_date) on conflict do nothing;
  update profiles set xp = profiles.xp + c.xp, level = 1 + (profiles.xp + c.xp) / 1000 where id = uid;
  perform public.recompute_streak(uid);
  return query select pr.xp, pr.level, pr.streak from profiles pr where pr.id = uid;
end $$;

-- --------------------------------------------------- learning material
create table public.learning_materials (
  id          bigint generated always as identity primary key,
  author_id   uuid references public.profiles(id) on delete cascade,   -- null = official
  official    boolean not null default false,
  title       text not null check (char_length(title) between 3 and 120),
  description text not null default '',
  minutes     int not null default 10,
  chapters    jsonb not null default '[]',
  score       int not null default 0,
  created_at  timestamptz not null default now(),
  check (official or author_id is not null)
);
-- Writing material unlocks at level 30.
create function public.my_level() returns int
language sql stable security definer set search_path = public as $$
  select coalesce((select level from profiles where id = auth.uid()), 0)
$$;

-- ============================================================ security (RLS)
alter table public.profiles              enable row level security;
alter table public.communities           enable row level security;
alter table public.community_members     enable row level security;
alter table public.posts                 enable row level security;
alter table public.comments              enable row level security;
alter table public.votes                 enable row level security;
alter table public.saved_posts           enable row level security;
alter table public.gift_catalog          enable row level security;
alter table public.gifts_sent            enable row level security;
alter table public.coin_ledger           enable row level security;
alter table public.challenges            enable row level security;
alter table public.challenge_completions enable row level security;
alter table public.learning_days         enable row level security;
alter table public.learning_materials    enable row level security;

-- profiles: public read (names and levels show next to posts). Users may only change their display name.
create policy profiles_read on public.profiles for select using (true);
create policy profiles_update_own on public.profiles for update using (id = auth.uid()) with check (id = auth.uid());
revoke update on public.profiles from anon, authenticated;
grant  update (display_name) on public.profiles to authenticated;

-- communities: everyone can discover them. Creating needs an account.
create policy communities_read   on public.communities for select using (true);
create policy communities_insert on public.communities for insert to authenticated
  with check (created_by = auth.uid());
create policy communities_update on public.communities for update to authenticated
  using (public.is_mod(id)) with check (public.is_mod(id));
revoke update on public.communities from anon, authenticated;
grant  update (description, tags) on public.communities to authenticated;

-- members: see your own rows, and moderators see their community's rows. Joining goes through join_community().
create policy members_read on public.community_members for select to authenticated
  using (user_id = auth.uid() or public.is_mod(community_id));
create policy members_leave on public.community_members for delete to authenticated
  using (user_id = auth.uid() or public.is_mod(community_id));

create function public.join_community(cid text) returns text
language plpgsql security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  ctype text;
  st text;
begin
  if uid is null then raise exception 'not signed in' using errcode = '28000'; end if;
  select type into ctype from communities where id = cid;
  if ctype is null then raise exception 'community not found'; end if;
  st := case when ctype = 'public' then 'active' else 'pending' end;
  insert into community_members (community_id, user_id, role, status) values (cid, uid, 'member', st)
  on conflict (community_id, user_id) do nothing;
  return st;
end $$;

create function public.approve_member(cid text, uid uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_mod(cid) then raise exception 'moderators only' using errcode = '42501'; end if;
  update community_members set status = 'active' where community_id = cid and user_id = uid;
end $$;

-- posts: readable in public communities, or in private ones you belong to.
create policy posts_read on public.posts for select using (public.can_read_community(community_id));
create policy posts_insert on public.posts for insert to authenticated
  with check (author_id = auth.uid() and public.is_member(community_id));
create policy posts_update_own on public.posts for update to authenticated
  using (author_id = auth.uid()) with check (author_id = auth.uid());
create policy posts_delete_own on public.posts for delete to authenticated
  using (author_id = auth.uid() or public.is_mod(community_id));
revoke update on public.posts from anon, authenticated;
grant  update (title, claim, context, evidence, sources, risks, open_question, would_change, body, topic, source_link, unconfirmed)
  on public.posts to authenticated;

-- comments
create policy comments_read on public.comments for select
  using (exists (select 1 from posts p where p.id = post_id and public.can_read_community(p.community_id)));
create policy comments_insert on public.comments for insert to authenticated
  with check (author_id = auth.uid()
    and exists (select 1 from posts p where p.id = post_id and public.is_member(p.community_id)));
create policy comments_delete_own on public.comments for delete to authenticated using (author_id = auth.uid());
revoke update on public.comments from anon, authenticated;

-- votes: private to the voter. Writes only through cast_vote().
create policy votes_read_own on public.votes for select to authenticated using (user_id = auth.uid());

-- saved posts: private
create policy saved_all_own on public.saved_posts for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

-- gifts and coins
create policy gift_catalog_read on public.gift_catalog for select using (true);
create policy gifts_read_involved on public.gifts_sent for select to authenticated
  using (from_user = auth.uid() or to_user = auth.uid());
create policy ledger_read_own on public.coin_ledger for select to authenticated using (user_id = auth.uid());

-- challenges and learning
create policy challenges_read on public.challenges for select using (true);
create policy completions_read_own on public.challenge_completions for select to authenticated using (user_id = auth.uid());
create policy learning_days_read_own on public.learning_days for select to authenticated using (user_id = auth.uid());

-- learning material: everyone reads; level 30+ members write their own; nobody sets "official" from the browser.
create policy materials_read on public.learning_materials for select using (true);
create policy materials_insert on public.learning_materials for insert to authenticated
  with check (author_id = auth.uid() and official = false and public.my_level() >= 30);
create policy materials_update_own on public.learning_materials for update to authenticated
  using (author_id = auth.uid()) with check (author_id = auth.uid() and official = false);
create policy materials_delete_own on public.learning_materials for delete to authenticated using (author_id = auth.uid());
revoke update on public.learning_materials from anon, authenticated;
grant  update (title, description, minutes, chapters) on public.learning_materials to authenticated;

-- Direct writes that must go through functions are blocked outright.
revoke insert, update, delete on public.votes, public.gifts_sent, public.coin_ledger,
  public.challenge_completions, public.learning_days from anon, authenticated;
revoke insert on public.community_members from anon, authenticated;
grant select on all tables in schema public to anon, authenticated;
grant execute on function public.cast_vote(text,bigint,int), public.send_gift(bigint,smallint),
  public.join_community(text), public.approve_member(text,uuid), public.complete_challenge(text)
  to authenticated;
