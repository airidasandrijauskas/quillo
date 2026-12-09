/* Quillo <-> Supabase bridge.
 * Loads real data into the page's existing arrays and sends writes to Supabase.
 * Without config.js values the site runs on built-in demo data and this file does nothing.
 * Only the public anon key is used here. Row Level Security in the database decides what is allowed. */
(function () {
  'use strict';
  var cfg = window.QUILLO_CONFIG || {};
  if (!cfg.SUPABASE_URL || !cfg.SUPABASE_ANON_KEY || !window.supabase) {
    console.info('Quillo: no Supabase config found, showing demo data.');
    return;
  }
  window.QREAL = true;
  var sb = window.supabase.createClient(cfg.SUPABASE_URL, cfg.SUPABASE_ANON_KEY);
  var user = null, authReady = false, giftIds = [], commentsFor = null;

  // Remove demo content. Real content is loaded below.
  [COMMS, POSTS, COMMENTS, DCOMMENTS, RECEIVED, CHALLENGES].forEach(function (a) { a.length = 0; });
  state.joined = {}; state.req = {}; state.votes = {}; state.saved = {}; state.done = {};
  state.coins = 0; state.gifts = {};

  // ---------- helpers
  function ago(ts) {
    var m = Math.max(1, Math.round((Date.now() - new Date(ts)) / 60000));
    return m < 60 ? m + 'm' : m < 1440 ? Math.round(m / 60) + 'h' : Math.round(m / 1440) + 'd';
  }
  function fmt(n) { return n >= 1000 ? (n / 1000).toFixed(1).replace('.0', '') + 'K' : String(n); }
  function paras(t) { return String(t).split(/\n{2,}/).map(function (x) { return x.trim(); }).filter(Boolean); }
  function nice(msg) {
    if (/row-level security/i.test(msg)) return 'You need to join this community first.';
    if (/duplicate key/i.test(msg)) return 'Already done today.';
    return msg;
  }

  function mapPost(r) {
    var th = r.kind === 'thesis';
    return {
      id: r.id, kind: r.kind, com: r.community_id, user: r.username, ver: r.author_verified,
      lvl: r.author_level, st: r.author_streak, time: ago(r.created_at), title: r.title,
      claim: r.claim || '', ctx: r.context ? paras(r.context) : undefined,
      ev: th ? [r.evidence].concat(r.sources || []).filter(Boolean) : undefined,
      rk: r.risks || '', q: r.open_question || 'Not stated.', chg: r.would_change || 'Not stated.',
      body: r.body ? paras(r.body) : undefined, tag: r.topic || '',
      link: r.source_link || (r.unconfirmed ? 'Unconfirmed' : ''),
      score: r.score, cm: r.comment_count, boost: r.boosted
    };
  }

  // ---------- loading
  async function loadAll() {
    var res = await Promise.all([
      sb.from('communities').select('*').order('member_count', { ascending: false }),
      sb.from('posts_feed').select('*').order('created_at', { ascending: false }).limit(100),
      sb.from('gift_catalog').select('*').order('sort'),
      sb.from('challenges').select('*').order('sort')
    ]);
    var cs = res[0], ps = res[1], gs = res[2], ch = res[3];
    var err = cs.error || ps.error || gs.error || ch.error;
    if (err) { console.error(err); toast('Could not load data: ' + err.message); }

    if (cs.data) {
      COMMS.length = 0;
      cs.data.forEach(function (c) {
        COMMS.push({ id: c.id, name: c.name, type: c.type, members: fmt(c.member_count), desc: c.description, tags: c.tags || [], joined: false, mods: [], req: false });
      });
    }
    if (ps.data) { POSTS.length = 0; ps.data.forEach(function (r) { POSTS.push(mapPost(r)); }); }
    if (gs.data) {
      giftIds = gs.data.map(function (g) { return g.id; });
      gs.data.forEach(function (g, i) { if (GIFTS[i]) { GIFTS[i][1] = g.name; GIFTS[i][2] = g.price_coins; } });
    }
    if (ch.data) {
      CHALLENGES.length = 0;
      ch.data.forEach(function (c, i) { CHALLENGES.push({ id: c.id, ic: c.icon, t: c.title, d: c.summary, xp: c.xp, time: c.minutes + ' min', st: i === 0 ? 'today' : 'new' }); });
    }

    state.joined = {}; state.req = {}; state.votes = {}; state.saved = {}; state.done = {};
    window.ME = null;
    if (user) {
      var today = new Date().toISOString().slice(0, 10);
      var q = await Promise.all([
        sb.from('profiles').select('*').eq('id', user.id).maybeSingle(),
        sb.from('community_members').select('community_id,status').eq('user_id', user.id),
        sb.from('votes').select('target_id,value').eq('target_type', 'post'),
        sb.from('saved_posts').select('post_id'),
        sb.from('challenge_completions').select('challenge_id').eq('day', today),
        sb.from('gifts_sent').select('gift_id,from_user,post_id,created_at').eq('to_user', user.id).order('created_at', { ascending: false }).limit(50)
      ]);
      var p = q[0].data;
      if (p) {
        window.ME = { username: p.username, plan: p.plan, xp: p.xp, level: p.level, coins: p.coins, streak: p.streak,
          joined: new Date(p.created_at).toLocaleDateString('en-GB', { month: 'short', year: 'numeric' }) };
        state.coins = p.coins; state.lvl = p.level;
      }
      (q[1].data || []).forEach(function (m) { if (m.status === 'active') state.joined[m.community_id] = true; else state.req[m.community_id] = true; });
      (q[2].data || []).forEach(function (v) { state.votes['p' + v.target_id] = v.value; });
      (q[3].data || []).forEach(function (s) { state.saved[s.post_id] = true; });
      (q[4].data || []).forEach(function (c) { var i = CHALLENGES.findIndex(function (x) { return x.id === c.challenge_id; }); if (i >= 0) state.done[i] = true; });
      var gifts = q[5].data || [];
      RECEIVED.length = 0;
      if (gifts.length) {
        var ids = Array.from(new Set(gifts.map(function (g) { return g.from_user; })));
        var names = {};
        (await sb.from('profiles').select('id,username').in('id', ids)).data.forEach(function (x) { names[x.id] = x.username; });
        gifts.forEach(function (g) {
          var post = POSTS.find(function (x) { return x.id === g.post_id; });
          RECEIVED.push([Math.max(0, giftIds.indexOf(g.gift_id)), names[g.from_user] || 'member', post ? post.title : 'Your post', ago(g.created_at) + ' ago']);
        });
      }
    }
    // The vote box shows score + your own vote, so keep your vote out of the base score.
    POSTS.forEach(function (p) { p.score -= (state.votes['p' + p.id] || 0); });
    render();
  }

  async function loadComments(postId) {
    var r = await sb.from('comments_feed').select('*').eq('post_id', postId).order('created_at');
    if (commentsFor !== postId) return;
    var mine = {};
    if (user) (await sb.from('votes').select('target_id,value').eq('target_type', 'comment')).data.forEach(function (v) { mine[v.target_id] = v.value; });
    COMMENTS.length = 0; DCOMMENTS.length = 0;
    (r.data || []).forEach(function (c, i) {
      var item = { id: c.id, u: c.username, lvl: c.author_level, st: c.author_streak, kind: c.kind, time: ago(c.created_at), t: c.body, s: c.score - (mine[c.id] || 0), reply: !!c.parent_id };
      COMMENTS.push(item); DCOMMENTS.push(item);
      if (mine[c.id]) { state.votes['c' + postId + '-' + i] = mine[c.id]; }
    });
    render();
  }

  // ---------- render wrapper: loads comments for the open post and guards signed-in pages
  var baseRender = window.render;
  window.render = function () {
    var h = location.hash || '#home';
    if (authReady && !user && ['#profile', '#progress', '#preferences'].indexOf(h) >= 0) { location.hash = '#signin'; return; }
    if (h === '#post') {
      var p = POSTS.find(function (x) { return x.id === state.post; }) || POSTS[0];
      var id = p ? p.id : null;
      if (id && id !== commentsFor) { commentsFor = id; COMMENTS.length = 0; DCOMMENTS.length = 0; loadComments(id); }
    }
    baseRender();
  };

  // ---------- sign in / create account page
  ROUTE_NAV.signin = 'home';
  VIEWS.signin = {
    title: 'Sign in', rail: 'none',
    html: function () {
      var up = !!state.authUp;
      return '<div style="max-width:420px;margin:32px auto;padding:0 16px"><h1 style="font-size:26px">' + (up ? 'Create your account' : 'Sign in to Quillo') + '</h1>' +
        '<form id="authform" class="form" style="padding:16px 0">' +
        (up ? '<div class="field"><label for="au-user">Username</label><input id="au-user" autocomplete="username" required minlength="3" maxlength="24" pattern="[A-Za-z0-9_]{3,24}" title="3 to 24 letters, numbers or underscores"></div>' : '') +
        '<div class="field"><label for="au-email">Email</label><input id="au-email" type="email" autocomplete="email" required></div>' +
        '<div class="field"><label for="au-pass">Password</label><input id="au-pass" type="password" autocomplete="' + (up ? 'new-password' : 'current-password') + '" required minlength="8"></div>' +
        '<div id="authmsg" class="fine" role="status"></div>' +
        '<button class="btn primary big" type="submit">' + (up ? 'Create account' : 'Sign in') + '</button></form>' +
        '<p class="fine">' + (up ? 'Already have an account? ' : 'New to Quillo? ') + '<a href="#signin" data-authtoggle>' + (up ? 'Sign in' : 'Create an account') + '</a></p>' +
        '<p class="fine" style="margin-top:12px">Educational discussion only. Quillo does not give personal investment advice.</p></div>';
    }
  };
  document.addEventListener('submit', async function (e) {
    if (e.target.id !== 'authform') return;
    e.preventDefault();
    var msg = document.getElementById('authmsg'), btn = e.target.querySelector('button[type=submit]');
    var email = document.getElementById('au-email').value.trim(), pass = document.getElementById('au-pass').value;
    btn.disabled = true; msg.textContent = '';
    var r;
    if (state.authUp) {
      r = await sb.auth.signUp({ email: email, password: pass, options: { data: { username: document.getElementById('au-user').value.trim() } } });
      if (!r.error && !r.data.session) { msg.textContent = 'Check your email to confirm your account, then sign in.'; btn.disabled = false; return; }
    } else {
      r = await sb.auth.signInWithPassword({ email: email, password: pass });
    }
    if (r.error) { msg.textContent = r.error.message; btn.disabled = false; }
  });
  document.addEventListener('click', function (e) {
    if (e.target.closest('[data-authtoggle]')) { e.preventDefault(); state.authUp = !state.authUp; render(); }
  });

  // ---------- writes (capture phase, so this runs before the page's own demo handlers)
  function needAuth(e) {
    if (user) return false;
    e.preventDefault(); e.stopImmediatePropagation();
    location.hash = '#signin'; toast('Sign in to continue');
    return true;
  }
  document.addEventListener('click', function (e) {
    var t = e.target.closest('[data-vote],[data-join],[data-save],[data-pubpost],[data-pubfinal],[data-sendgift],[data-buy],[data-chal],[data-toast]');
    if (!t) return;
    var d = t.dataset, m;

    if (d.toast && d.toast.indexOf('Logged out') === 0) {
      e.stopImmediatePropagation(); sb.auth.signOut(); toast('Signed out'); location.hash = '#home'; return;
    }
    if (d.toast && d.toast.indexOf('Comment posted') === 0) {
      e.stopImmediatePropagation(); if (needAuth(e)) return;
      var ta = document.getElementById('cm'), body = ta ? ta.value.trim() : '';
      if (!body) { toast('Write something first'); return; }
      var tag = document.querySelector('[data-tag][aria-pressed="true"]');
      var post = POSTS.find(function (x) { return x.id === state.post; }) || POSTS[0];
      sb.from('comments').insert({ post_id: post.id, kind: tag ? tag.textContent.trim() : 'Opinion', body: body }).then(function (r) {
        if (r.error) { toast(nice(r.error.message)); return; }
        ta.value = ''; commentsFor = null; toast('Comment posted'); loadAll();
      });
      return;
    }
    if (d.buy !== undefined) {
      e.stopImmediatePropagation(); toast('Buying coins needs the payment setup. See DEPLOY.md.'); return;
    }
    if (d.vote !== undefined) {
      if (needAuth(e)) return;
      var key = d.vote, dir = +d.d, nv = state.votes[key] === dir ? 0 : dir, type, id;
      if ((m = /^p(\d+)$/.exec(key))) { type = 'post'; id = +m[1]; }
      else if ((m = /^c(\d+)-(\d+)$/.exec(key))) {
        var c = COMMENTS[+m[2]]; if (!c) return; type = 'comment'; id = c.id;
      } else return;
      sb.rpc('cast_vote', { p_type: type, p_id: id, p_value: nv }).then(function (r) { if (r.error) { toast(nice(r.error.message)); loadAll(); } });
      return;   // the page's own handler updates the display
    }
    if (d.join !== undefined) {
      if (needAuth(e)) return;
      var cid = d.join, leaving = state.joined[cid] || state.req[cid];
      var op = leaving ? sb.from('community_members').delete().eq('community_id', cid).eq('user_id', user.id) : sb.rpc('join_community', { cid: cid });
      op.then(function (r) { if (r.error) toast(nice(r.error.message)); loadAll(); });
      return;
    }
    if (d.save !== undefined) {
      if (needAuth(e)) return;
      var pid = +d.save, was = !!state.saved[pid];
      e.stopImmediatePropagation();
      var sop = was ? sb.from('saved_posts').delete().eq('post_id', pid).eq('user_id', user.id) : sb.from('saved_posts').insert({ post_id: pid });
      sop.then(function (r) { if (r.error) toast(nice(r.error.message)); else toast(was ? 'Removed' : 'Saved to your analyses'); loadAll(); });
      return;
    }
    if (d.pubpost !== undefined || d.pubfinal !== undefined) {
      e.stopImmediatePropagation(); if (needAuth(e)) return;
      var p = state.pf, th = state.ptype === 'thesis';
      var com = COMMS.find(function (c) { return c.name === p.com; }) || COMMS.filter(function (c) { return state.joined[c.id]; })[0];
      if (!com) { toast('Join a community first, then post in it.'); return; }
      var title = String((p.title !== undefined ? p.title : state.quick) || '').trim();
      var row = th
        ? { community_id: com.id, kind: 'thesis', title: title, claim: (p.claim || '').trim(), evidence: (p.ev || '').trim(),
            sources: (p.srcs || []).map(function (x) { return x.trim(); }).filter(Boolean), risks: (p.rk || '').trim(),
            open_question: (p.q || '').trim() || null, would_change: (p.chg || '').trim() || null, disclosure: p.pos || 'I hold no position' }
        : { community_id: com.id, kind: 'discussion', title: title, body: (p.body || '').trim(), topic: p.topic || 'Hyped news',
            source_link: (p.dsrc || '').trim() || null, unconfirmed: !!p.unc, disclosure: p.pos || 'I hold no position' };
      t.disabled = true;
      sb.from('posts').insert(row).then(function (r) {
        t.disabled = false;
        if (r.error) { toast('Could not publish: ' + nice(r.error.message)); return; }
        state.pf = {}; state.pstep = 0; state.composing = false; state.quick = '';
        toast(th ? 'Thesis published' : 'Discussion published'); location.hash = '#home'; loadAll();
      });
      return;
    }
    if (d.sendgift !== undefined) {
      if (needAuth(e)) return;
      e.stopImmediatePropagation();
      var gkey = state.giftOpen, gm = /^p(\d+)$/.exec(gkey || '');
      if (!gm) { toast('Gifting learning material is not available yet.'); return; }
      var k = +d.sendgift, g = GIFTS[k];
      if (state.coins < g[2]) { state.buyOpen = true; render(); return; }
      sb.rpc('send_gift', { p_post: +gm[1], p_gift: giftIds[k] }).then(function (r) {
        if (r.error) { toast(/yourself/.test(r.error.message) ? 'You cannot gift your own post.' : nice(r.error.message)); loadAll(); return; }
        state.coins = r.data; if (window.ME) window.ME.coins = r.data;
        var o = state.gifts[gkey] = state.gifts[gkey] || {}; o[k] = (o[k] || 0) + 1;
        toast(g[1] + ' gifted for ' + g[2] + ' coins'); render();
      });
      return;
    }
    if (d.chal !== undefined) {
      if (needAuth(e)) return;
      e.stopImmediatePropagation();
      var ch = CHALLENGES[+d.chal]; if (!ch) return;
      sb.rpc('complete_challenge', { p_id: ch.id }).then(function (r) {
        if (r.error) { toast(nice(r.error.message)); return; }
        var x = Array.isArray(r.data) ? r.data[0] : r.data;
        if (x && window.ME) { ME.xp = x.xp; ME.level = x.level; ME.streak = x.streak; state.lvl = x.level; }
        state.done[d.chal] = true; toast('Challenge complete. +' + ch.xp + ' XP'); render();
      });
    }
  }, true);

  // ---------- go
  sb.auth.onAuthStateChange(function (ev, session) {
    if (['INITIAL_SESSION', 'SIGNED_IN', 'SIGNED_OUT'].indexOf(ev) < 0) return;
    user = session ? session.user : null; authReady = true;
    setTimeout(async function () {
      await loadAll();
      if (user && location.hash === '#signin') location.hash = '#home';
    }, 0);
  });
})();
