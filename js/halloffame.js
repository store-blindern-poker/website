/* Store Blindern Poker: the hall of fame page.
 *
 * Reads five public views, all pseudonym-only, all anon-readable:
 *   v_hall_of_fame_entries  the tournaments organisers have written up in
 *                           admin.html (0027): finals, specials, photos,
 *                           results. A "final" entry's winner is that
 *                           season's champion. There is no other champion
 *                           field anywhere.
 *   v_hall_of_fame          one row per season in the database, for the
 *                           season still in play.
 *   v_season_podiums        top three of a season by settled points.
 *   v_past_nights           every settled night.
 *   v_round_podiums         top three of each settled night by net points.
 *
 * Nothing here writes, and nothing needs a session, so the client is built
 * with the session machinery off, the same way js/app.js builds its fallback
 * client on pages that do not load js/sb.js.
 *
 * Every string from the database goes through esc(). Entries are typed by
 * organisers into a form, and a pseudonym can hold anything a member typed.
 */
(function () {
  'use strict';

  var cfg = window.SBP_CONFIG || {};
  var $ = function (id) { return document.getElementById(id); };

  /* Language, or English if js/i18n.js did not load (the English page does
   * not load it at all). Same fallback every public script takes. */
  var I18N = window.SBP_I18N ||
    { lang: 'en', locale: 'en-GB', t: function (k, en) { return en; } };
  var t = I18N.t;
  var NB = I18N.lang === 'nb';

  /* An entry field in the page's language: "title_nb" on the Norwegian page
   * when an organiser wrote one, the English field otherwise. */
  function L(obj, key) {
    return (NB && obj && obj[key + '_nb']) || (obj && obj[key]) || '';
  }

  /* Season and night names come from the database in English ("Fall 2026",
   * "Round 10 (last round)"). The patterns are few and fixed, so the
   * Norwegian page translates them here rather than growing more columns. */
  function nbName(v) {
    v = String(v == null ? '' : v);
    if (!NB) { return v; }
    return v.replace(/^Fall (\d{4})/, 'Høsten $1').replace(/^Spring (\d{4})/, 'Våren $1')
      .replace(/^Round (\d+)/, 'Runde $1').replace(/\(last round\)/, '(siste runde)')
      .replace(/^Welcome Round$/, 'Velkomstrunde');
  }

  function esc(s) {
    return String(s == null ? '' : s).replace(/[&<>"']/g, function (c) {
      return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c];
    });
  }

  function fmt(n) {
    return Number(n).toLocaleString(I18N.locale);
  }

  function hhmm(t) {
    var m = /^(\d{2}):(\d{2})/.exec(String(t == null ? '' : t));
    return m ? m[1] + ':' + m[2] : '';
  }

  /* "Sunday 10 May 2026". The dates are plain calendar dates, so they are
   * built at noon local time: no timezone can move them across midnight. */
  function longDate(iso) {
    var d = new Date(String(iso).slice(0, 10) + 'T12:00:00');
    if (isNaN(d.getTime())) { return ''; }
    try {
      return d.toLocaleDateString(I18N.locale,
        { weekday: 'long', day: 'numeric', month: 'long', year: 'numeric' }).replace(',', '');
    } catch (e) {
      return String(iso).slice(0, 10);
    }
  }

  function shortDate(iso) {
    var d = new Date(String(iso).slice(0, 10) + 'T12:00:00');
    if (isNaN(d.getTime())) { return ''; }
    try {
      return d.toLocaleDateString(I18N.locale, { day: 'numeric', month: 'short' });
    } catch (e) {
      return String(iso).slice(0, 10);
    }
  }

  /* Only a real web link becomes a link, and only a site path or a web URL
   * becomes an image. Admin-typed, so this is about a typo, not defence. */
  function safeHref(u) {
    u = String(u == null ? '' : u).trim();
    return /^https?:\/\//i.test(u) ? u : '';
  }
  function safeSrc(u) {
    u = String(u == null ? '' : u).trim();
    return (/^https?:\/\//i.test(u) || /^\/[^\/]/.test(u)) ? u : '';
  }

  function client() {
    var ok = cfg.SUPABASE_URL && cfg.SUPABASE_ANON_KEY &&
      String(cfg.SUPABASE_URL).indexOf('__') !== 0 &&
      window.supabase && window.supabase.createClient;
    if (!ok) { return null; }
    return window.supabase.createClient(cfg.SUPABASE_URL, cfg.SUPABASE_ANON_KEY, {
      auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false }
    });
  }

  function q(p) {
    return p.then(function (r) {
      if (r.error) { throw r.error; }
      return r.data || [];
    });
  }

  /* The players sharing a place, as one name: "Big J & Lil Zack". */
  function namesAt(results, place) {
    return (results || []).filter(function (r) { return Number(r.place) === place; })
      .map(function (r) { return r.pseudonym; });
  }

  /* ------------------------------------------------------------------
   * Champions roll. One row per season: the season in play first, with its
   * points leader and an honest "final to come", then every final entry,
   * newest first. A season with a final entry is never also shown as in
   * play, which matters for the week between the final and start_season().
   * ------------------------------------------------------------------ */
  function renderRoll(entries, current, leader) {
    var finals = entries.filter(function (e) { return e.kind === 'final'; });
    var rows = [];

    if (current) {
      var name = String(current.name || '').toLowerCase();
      var decided = finals.some(function (e) {
        return name && String(e.season || '').toLowerCase().indexOf(name) !== -1;
      });
      if (!decided) {
        rows.push(
          '<li class="hof-roll__row hof-roll__row--open">' +
            '<span class="hof-roll__season">' + esc(nbName(current.name)) + '</span>' +
            '<span class="hof-roll__name">' + esc(t('hof.finalToCome', 'Final to come')) + '</span>' +
            '<span class="hof-roll__note">' +
              (leader ? esc(leader.pseudonym) + ' ' + esc(t('hof.leads', 'leads on points,')) +
                        ' ' + esc(fmt(leader.points))
                      : esc(t('hof.inPlay', 'Season in play'))) +
            '</span>' +
          '</li>');
      }
    }

    finals.forEach(function (e) {
      var champ = namesAt(e.results, 1);
      rows.push(
        '<li class="hof-roll__row">' +
          '<span class="hof-roll__season">' + esc(L(e, 'season')) + '</span>' +
          '<span class="hof-roll__name">' +
            esc(champ.length ? champ.join(' & ') : t('hof.notRecorded', 'Not recorded')) + '</span>' +
          '<a class="hof-roll__note link-gold" href="#entry-' + esc(e.id) + '">' +
            esc(e.date_precision === 'season' ? t('hof.theFinal', 'The final')
              : t('hof.finalOn', 'Final,') + ' ' + shortDate(e.held_on)) +
          '</a>' +
        '</li>');
    });

    var roll = $('hof-roll');
    roll.innerHTML = rows.length ? rows.join('')
      : '<li class="hof-roll__row"><span class="hof-roll__note">' +
        esc(t('hof.noFinals', 'No finals recorded yet.')) + '</span></li>';
    roll.removeAttribute('aria-busy');
  }

  /* ------------------------------------------------------------------
   * One tournament
   * ------------------------------------------------------------------ */
  var KIND = {
    final: t('hof.kind.final', 'Season final'),
    special: t('hof.kind.special', 'Special tournament'),
    tournament: t('hof.kind.tournament', 'Tournament')
  };

  function entryHtml(e) {
    var results = (e.results || []).slice().sort(function (a, b) { return a.place - b.place; });
    var medals = [
      e.kind === 'final' ? t('hof.champion', 'Champion') : t('hof.winner', 'Winner'),
      t('hof.second', 'Second'),
      t('hof.third', 'Third')
    ];

    var meta = [];
    meta.push(esc(e.date_precision === 'season'
      ? t('hof.noDate', 'Exact date not recorded') : longDate(e.held_on)));
    var t0 = hhmm(e.start_time), t1 = hhmm(e.end_time);
    if (t0) { meta.push(esc(t0) + (t1 ? ' ' + esc(t('time.to', 'to')) + ' ' + esc(t1) : '')); }
    if (e.venue) { meta.push(esc(e.venue)); }
    if (e.players) { meta.push(esc(fmt(e.players)) + ' ' + esc(t('hof.players', 'players'))); }

    var podium = [1, 2, 3].map(function (place) {
      var who = namesAt(results, place);
      if (!who.length) { return ''; }
      return '<div class="podium__place podium__place--' + place + '">' +
        '<div class="podium__medal">' + medals[place - 1] + '</div>' +
        '<div class="podium__name">' + esc(who.join(' & ')) + '</div>' +
        '<div class="podium__points"></div>' +
      '</div>';
    }).join('');

    // The full list only when it says more than the podium does.
    var more = '';
    var hasDetail = results.some(function (r) { return L(r, 'detail'); });
    if (results.length > 3 || (hasDetail && results.length > 1)) {
      more = '<details class="hof-entry__more">' +
        '<summary>' + esc(t('hof.fullResults', 'Full results')) +
          ' <span class="mono">(' + results.length + ')</span></summary>' +
        '<div class="table-wrapper"><table class="table table--compact">' +
          '<thead><tr><th scope="col" class="num">' + esc(t('hof.place', 'Place')) + '</th>' +
          '<th scope="col">' + esc(t('hof.player', 'Player')) + '</th>' +
          (hasDetail ? '<th scope="col">' + esc(t('hof.notes', 'Notes')) + '</th>' : '') +
          '</tr></thead><tbody>' +
          results.map(function (r) {
            return '<tr><td class="num">' + esc(r.place) + '</td>' +
              '<td>' + esc(r.pseudonym) + '</td>' +
              (hasDetail ? '<td class="hof-entry__detail">' + esc(L(r, 'detail')) + '</td>' : '') +
            '</tr>';
          }).join('') +
        '</tbody></table></div></details>';
    }

    var src = safeSrc(e.photo_url);
    var photo = src
      ? '<figure class="hof-entry__photo"><img src="' + esc(src) + '" alt="' +
          esc(L(e, 'photo_alt') || (t('hof.photoFrom', 'Photo from') + ' ' + L(e, 'title'))) +
          '" loading="lazy" decoding="async"></figure>'
      : '';

    var album = safeHref(e.album_url);

    return '<article class="hof-entry' + (src ? '' : ' hof-entry--nophoto') + '" id="entry-' + esc(e.id) + '">' +
      photo +
      '<div class="hof-entry__body">' +
        '<div class="section__label">' + esc(L(e, 'season')) + ' · ' + esc(KIND[e.kind] || KIND.tournament) + '</div>' +
        '<h3 class="hof-entry__title">' + esc(L(e, 'title')) + '</h3>' +
        '<p class="hof-entry__meta">' + meta.join(' · ') + '</p>' +
        (L(e, 'description') ? '<p class="hof-entry__text">' + esc(L(e, 'description')) + '</p>' : '') +
        (podium ? '<div class="podium hof-entry__podium">' + podium + '</div>' : '') +
        more +
        (album ? '<p class="hof-entry__album"><a class="link-gold" href="' + esc(album) +
          '" target="_blank" rel="noopener">' + esc(t('hof.album', 'Photos from the night')) +
          ' &#8599;</a></p>' : '') +
      '</div>' +
    '</article>';
  }

  function renderEntries(entries) {
    var box = $('hof-entries');
    box.innerHTML = entries.length
      ? entries.map(entryHtml).join('')
      : '<p class="help">' + esc(t('hof.empty', 'Nothing written up yet. The first final will be here.')) + '</p>';
    box.removeAttribute('aria-busy');
  }

  /* ------------------------------------------------------------------
   * This season, round by round. Only nights that count for points get a
   * podium; a stand-alone special is listed with its headcount alone.
   * ------------------------------------------------------------------ */
  function renderRounds(current, nights, pods) {
    if (!current || !nights.length) { return; }
    var byNight = {};
    pods.forEach(function (p) { (byNight[p.night_id] = byNight[p.night_id] || []).push(p); });

    $('hof-rounds-label').textContent = nbName(current.name) + ', ' + t('hof.byRound', 'round by round');
    $('hof-rounds').innerHTML = nights.map(function (n) {
      var top = (byNight[n.night_id] || []).sort(function (a, b) {
        return a.place - b.place || b.net_points - a.net_points;
      });
      var podium = top.length
        ? top.map(function (p) {
            return '<span class="hof-rounds__pick hof-rounds__pick--' + p.place + '">' +
              '<span class="hof-rounds__place">' + esc(p.place) + '</span>' +
              '<span class="hof-rounds__who">' + esc(p.pseudonym) + '</span>' +
              '<span class="hof-rounds__pts">+' + esc(fmt(p.net_points)) + '</span>' +
            '</span>';
          }).join('')
        : '<span class="hof-rounds__none">' +
            esc(n.affects_points ? t('hof.noWinners', 'No winning results recorded')
                               : t('hof.standalone', 'Stand-alone, no points')) + '</span>';
      return '<li class="hof-rounds__row">' +
        '<span class="hof-rounds__date">' + esc(shortDate(n.played_on)) + '</span>' +
        '<span class="hof-rounds__title">' + esc(nbName(n.title) || (t('hof.night', 'Night') + ' ' + n.night_no)) +
          '<span class="hof-rounds__players">' + esc(fmt(n.players)) + ' ' +
            esc(t('hof.players', 'players')) + '</span></span>' +
        '<span class="hof-rounds__podium">' + podium + '</span>' +
      '</li>';
    }).join('');
    $('hof-rounds-section').hidden = false;
  }

  function fail(err) {
    console.warn('Hall of fame unavailable:', err);
    ['hof-roll', 'hof-entries'].forEach(function (id) {
      var el = $(id);
      if (el && el.getAttribute('aria-busy')) { el.innerHTML = ''; el.removeAttribute('aria-busy'); }
    });
    $('hof-error').hidden = false;
  }

  function boot() {
    var c = client();
    if (!c) { fail(new Error('Supabase not configured')); return; }

    var entriesP = q(c.from('v_hall_of_fame_entries')
      .select('id,kind,season,title,held_on,date_precision,venue,start_time,end_time,' +
        'players,description,photo_url,photo_alt,album_url,results,' +
        'season_nb,title_nb,description_nb,photo_alt_nb')
      .order('held_on', { ascending: false }));

    var currentP = q(c.from('v_hall_of_fame')
      .select('season_id,name,is_current,rounds,players').eq('is_current', true).limit(1))
      .then(function (rows) { return rows[0] || null; });

    // The entries are the page. The season in play is a bonus on top, so a
    // failure there costs its rows and not the record.
    var extrasP = currentP.then(function (current) {
      if (!current) { return { current: null, leader: null, nights: [], pods: [] }; }
      return Promise.all([
        q(c.from('v_season_podiums').select('place,pseudonym,points')
          .eq('season_id', current.season_id).order('place').limit(1)),
        q(c.from('v_past_nights')
          .select('night_id,night_no,played_on,title,affects_points,players')
          .eq('season_id', current.season_id).order('played_on', { ascending: false })),
        q(c.from('v_round_podiums').select('night_id,place,pseudonym,net_points')
          .eq('season_id', current.season_id))
      ]).then(function (r) {
        return { current: current, leader: r[0][0] || null, nights: r[1], pods: r[2] };
      });
    }).catch(function (err) {
      console.warn('Season in play unavailable:', err);
      return { current: null, leader: null, nights: [], pods: [] };
    });

    Promise.all([entriesP, extrasP]).then(function (r) {
      var entries = r[0], x = r[1];
      renderRoll(entries, x.current, x.leader);
      renderEntries(entries);
      renderRounds(x.current, x.nights, x.pods);
      if (location.hash) {
        var target = document.getElementById(location.hash.slice(1));
        if (target) { target.scrollIntoView(); }
      }
    }).catch(fail);
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', boot);
  } else {
    boot();
  }
})();
