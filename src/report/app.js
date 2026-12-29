'use strict';
(function () {
  var boot = JSON.parse(document.getElementById('data').textContent), def = boot.defaults;
  var $ = function (id) { return document.getElementById(id); };
  var list = function (v) { return v === null || v === undefined ? [] : Array.isArray(v) ? v : [v]; };
  function el(tag, text, cls) { var e = document.createElement(tag); if (text !== undefined && text !== null) e.textContent = text; if (cls) e.className = cls; return e; }
  function add(p) { for (var i = 1; i < arguments.length; i++) if (arguments[i]) p.append(arguments[i]); return p; }
  function btn(text, cls, click) { var b = el('button', text, cls); b.type = 'button'; b.addEventListener('click', click); return b; }
  function count(n, one, many) { return n + ' ' + (n === 1 ? one : many || one + 's'); }
  function fail(id, message) { $(id).textContent = message || ''; $(id).hidden = !message; }

  var closed = false;
  async function call(action, body) {
    var r;
    try { r = await fetch('/api/' + action, { method: 'POST', headers: { 'X-App-Key': boot.key, 'Content-Type': 'application/json' }, body: JSON.stringify(body || {}) }); }
    catch (e) { closed = true; $('gone').hidden = false; throw new Error('The tool has closed.'); }
    var data = await r.json();
    if (!r.ok) throw new Error(data.error || 'That did not work.');
    return data;
  }
  document.title = boot.name; document.querySelectorAll('.brandname').forEach(function (e) { e.textContent = boot.name; }); $('ver').textContent = boot.version; $('me').textContent = 'Signed in as ' + boot.user;
  if (def.readOnly) { $('navfix').hidden = $('vfix').hidden = true; $('me').textContent += ', read-only'; }

  var TYPES = {
    Service: { set: 'Accounts', name: 'Service accounts', hint: 'Owners, what they run, old passwords and admin rights', long: 'Finds service accounts by what they run, their name, or their type. Flags admin rights, old passwords, missing owners and risky sign-in settings.', base: true },
    Leaver: { set: 'Accounts', name: 'Leavers', hint: 'People HR says have left, checked against AD', long: 'Compares the list from HR with AD. Finds accounts that are still active, were disabled late, or were used after the person left.' },
    Inactive: { set: 'Accounts', name: 'Inactive accounts', hint: 'Users and computers nobody uses', long: 'Finds enabled accounts with no recent sign-in, so you can turn them off.', base: true },
    Disabled: { set: 'Accounts', name: 'Disabled accounts', hint: 'Turned off, but still in groups', long: 'Finds disabled accounts that still hold group memberships.', base: true },
    Group: { set: 'Only', name: 'Groups', hint: 'Pick one group or many. See everyone who can get in', long: 'Lists everyone with access through one group or many at once, shows the path that lets them in, and flags anyone who should not be there.', pick: 'group' },
    User: { set: 'Only', name: 'Users', hint: 'Pick one person or many. See every group they are in', long: 'Shows every group an account is in and which of them give admin rights. Useful when someone changes jobs.', pick: 'user' },
    Admin: { set: 'Access', name: 'Admin rights', hint: 'Everyone in the built-in admin groups', long: 'Checks the built-in admin groups, such as Domain Admins and Backup Operators, and everyone nested inside them.' },
    Privilege: { set: 'Access', name: 'Least privilege', hint: 'People with more rights than they need', long: 'Finds rights given out outside the admin groups, everyday accounts with admin rights, people with far more access than teammates, and pairs of groups nobody should hold together.', base: true },
    GroupHealth: { set: 'Setup', name: 'Group health', hint: 'Groups with no members or no owner', long: 'Finds groups that are empty, have no owner, or have no description.', base: true },
    Domain: { set: 'Setup', name: 'Domain settings', hint: 'Password rules and known weak spots', long: 'Checks password rules, lockout, managed local admin passwords, the krbtgt password, passwords left in group policy, and old domain controllers.' }
  };
  // What each audit can be narrowed to, by finding code.
  var FINDS = {
    Service: ['NoOwner', 'OldPassword', 'PasswordNeverExpires', 'Privileged', 'UnconstrainedDelegation', 'ProtocolTransition', 'NoPreauth', 'ReversiblePassword', 'PasswordNotRequired', 'WeakEncryption', 'Stale', 'NeverSignedIn', 'Disabled', 'Expired'],
    Leaver: ['LeaverActive', 'LeaverSignedIn', 'LeaverLate', 'LeaverGroups', 'Privileged'], Inactive: ['Stale', 'NeverSignedIn'], GroupHealth: ['NoGroupOwner', 'NoDescription', 'EmptyGroup'], Privilege: ['EverydayAdmin', 'DirectRight', 'Outlier', 'ToxicPair'],
    Group: ['Disabled', 'Expired', 'Stale', 'NeverSignedIn', 'BroadAccess', 'External', 'Privileged', 'PasswordNotRequired', 'PasswordNeverExpires', 'NoManager']
  };
  var READY = [
    { name: 'Groups with no owner', hint: 'Nobody to approve or review members', type: 'GroupHealth', finds: ['NoGroupOwner'] },
    { name: 'Groups with no description', hint: 'Nobody can tell what they give access to', type: 'GroupHealth', finds: ['NoDescription'] },
    { name: 'Empty groups', hint: 'Can probably be retired', type: 'GroupHealth', finds: ['EmptyGroup'] },
    { name: 'Service accounts with no owner', hint: 'Nobody answers for them', type: 'Service', finds: ['NoOwner'] },
    { name: 'Old service account passwords', hint: 'Not changed for a year or more', type: 'Service', finds: ['OldPassword'] },
    { name: 'Passwords that never expire', hint: 'On any account, not only service accounts', type: 'Service', finds: ['PasswordNeverExpires'], more: { neverExpires: true } },
    { name: 'Everyday accounts with admin rights', hint: 'Email and admin work on one account', type: 'Privilege', finds: ['EverydayAdmin'] },
    { name: 'Rights outside the admin groups', hint: 'Given out quietly on an OU or the domain', type: 'Privilege', finds: ['DirectRight'] },
    { name: 'Far more access than teammates', hint: 'Often left over from earlier jobs', type: 'Privilege', finds: ['Outlier'] },
    { name: 'Conflicting duties', hint: 'People holding two groups that should not mix', type: 'Privilege', finds: ['ToxicPair'] },
    { name: 'Accounts never used', hint: 'Made, but nobody has signed in', type: 'Inactive', finds: ['NeverSignedIn'] },
    { name: 'Computers nobody uses', hint: 'No sign-in for 90 days or more', type: 'Inactive', finds: [], more: { include: 'Computers' } }
  ];
  Object.keys(TYPES).forEach(function (t) { add($('does'), add(el('div'), el('dt', 'Audit ' + TYPES[t].name.toLowerCase()), el('dd', TYPES[t].long))); });
  var SETS = [['Only', 'Specific people or groups'], ['Accounts', 'Accounts'], ['Access', 'Access'], ['Setup', 'How AD is set up'], ['Ready', 'Ready-made checks'], ['Own', 'Make your own']], multi = false, ticks = new Set();
  function readyOptions(x) { return Object.assign(standard(x.type), { findings: x.finds, title: x.name, skipCompare: x.finds.indexOf('Outlier') < 0 }, x.more || {}); }
  var TILES = Object.keys(TYPES).map(function (t) { return { set: TYPES[t].set, name: TYPES[t].name, hint: TYPES[t].hint, icon: 't-' + t, words: TYPES[t].long, options: function () { return standard(t); }, long: TYPES[t].long }; })
    .concat(READY.map(function (x) { return { set: 'Ready', name: x.name, hint: x.hint, icon: 't-' + x.type, words: TYPES[x.type].name, options: function () { return readyOptions(x); }, long: x.hint + '. This looks only for this one thing.' }; }))
    .concat([{ set: 'Own', name: 'Custom audit', hint: 'Pick any mix of checks and run them together', icon: 't-Custom', words: 'mix own', custom: true }]);
  function drawTiles() {
    var q = $('nsearch').value.trim().toLowerCase(), any = false; $('tiles').textContent = '';
    SETS.forEach(function (set) {
      var some = TILES.filter(function (t) { return t.set === set[0] && (!q || [t.name, t.hint, t.words, set[1]].join(' ').toLowerCase().indexOf(q) >= 0); }); if (!some.length) return; any = true;
      var box = el('div', null, 'types'); add($('tiles'), el('h3', set[1]), box);
      some.forEach(function (t) {
        var alone = t.custom || needsYou(t.options()), b = btn(null, 'tile', function () {
          if (!multi) { if (t.custom) show('custom'); else prepare(t.options(), null, '', t); return; }
          if (ticks.has(t)) ticks.delete(t); else ticks.add(t); drawTiles();
        });
        add(b, icon(t.icon), el('b', t.name), el('span', multi && alone ? 'Needs something from you, so run it on its own' : t.hint)); if (multi) { b.disabled = alone; b.setAttribute('aria-pressed', String(ticks.has(t))); } box.append(b);
      });
    });
    if (!any) $('tiles').append(el('p', 'No audit matches that. Try another word.', 'empty'));
    $('nbar').hidden = !multi; $('nsel').textContent = ticks.size ? count(ticks.size, 'audit') + ' ticked' : 'Tick the audits you want'; $('nrun').disabled = !ticks.size; $('nrun').textContent = ticks.size > 1 ? 'Run ' + ticks.size + ' audits' : 'Run audit';
    $('nmulti').setAttribute('aria-pressed', String(multi)); $('nmulti').hidden = multi; $('nmultisay').hidden = !multi;
  }
  function setMulti(on) { multi = on; ticks.clear(); drawTiles(); }
  $('nsearch').addEventListener('input', drawTiles); $('nmulti').addEventListener('click', function () { setMulti(true); }); $('nstop').addEventListener('click', function () { setMulti(false); });
  $('nrun').addEventListener('click', function () { var jobs = Array.from(ticks).map(function (t) { return { name: t.name, options: t.options() }; }); setMulti(false); runAll(jobs, 'saved'); });
  function icon(id) { var ns = 'http://www.w3.org/2000/svg', v = document.createElementNS(ns, 'svg'), u = document.createElementNS(ns, 'use'); u.setAttribute('href', '#' + id); v.append(u); v.setAttribute('aria-hidden', 'true'); return v; }
  [['Follow a standard', 'Checklists for ISO 27001, PCI DSS, SOX and CIS, or your own. Each requirement shows its latest evidence and whether it is out of date.'], ['Review access', 'Makes a list for each manager or owner to answer, takes the answers back in, proves the removals happened and signs it off.'], ['Look up', 'See details, groups, members and managers for many users or groups at once, then export the rows and columns you pick.'], ['Fix access', 'Add or remove members, turn an account on or off, and correct a title, department, manager, owner or description. Every change can be put back from History.'], ['Export', 'Every audit saves an Excel workbook with columns for decisions, a report you can print, and CSV files.'], ['Keep evidence', 'Each audit records who ran it, when, the exact queries and a hash of every file, so later edits show.']]
    .forEach(function (x) { add($('does'), add(el('div'), el('dt', x[0]), el('dd', x[1]))); });
  var type = 'Service', lists = { group: [], user: [] };
  // The findings to keep. All ticked means no filter.
  var findBoxes = function () { return Array.from(document.querySelectorAll('#finds input')); };
  function findings() { var all = findBoxes(), on = all.filter(function (b) { return b.checked; }); return on.length === all.length ? [] : on.map(function (b) { return b.value; }); }
  var onlyPairs = function () { return type === 'Privilege' && findings().join() === 'ToxicPair'; };
  function placePairs() { var need = onlyPairs(); $(need ? 'pairneed' : 'pairopt').append($('pairbox')); $('noneed').hidden = !!TYPES[type].pick || type === 'Leaver' || need; }
  function setType(t, only) {
    type = t; var pick = TYPES[type].pick;
    $('finds').textContent = ''; (FINDS[type] || []).forEach(function (code) { var c = el('input'); c.type = 'checkbox'; c.value = code; c.checked = !only || !only.length || only.indexOf(code) >= 0; c.addEventListener('change', function () { fail('runerr'); placePairs(); summary(); }); $('finds').append(add(el('label'), c, el('span', boot.findings[code]))); });
    $('checkbox').hidden = !FINDS[type];
    $('pickbox').hidden = !pick; $('leaverbox').hidden = type !== 'Leaver'; $('propbox').hidden = type === 'GroupHealth' || type === 'Domain';
    document.querySelectorAll('#v-setup [data-for]').forEach(function (e) { e.hidden = e.dataset.for.split(' ').indexOf(type) < 0; });
    $('basebox').hidden = !TYPES[type].base; placePairs();
    if (pick) {
      groups = lists[pick]; $('pickh').textContent = pick === 'user' ? 'Which people or accounts?' : 'Which groups?'; $('picklabel').textContent = pick === 'user' ? 'Find an account' : 'Find a group';
      $('pickp').textContent = pick === 'user' ? 'Search by name, account, email or employee ID. Pick one or as many as you need, or paste a whole list.' : 'Search and pick one or as many as you need, or paste a whole list.'; $('gsearch').placeholder = pick === 'user' ? 'Type part of a name, or paste a list' : 'Type part of a group name, or paste a list'; drawGroups();
    }
    fail('runerr'); summary();
  }
  setInterval(function () { if (!closed) call('ping').catch(function () { }); }, 20000);

  var TITLES = {
    home: ['Home', ''], 'new': ['New audit', 'Choose what to check. The next page asks only for what that audit needs.'], setup: ['', ''], custom: ['Custom audit', 'Pick any mix of checks and run them together.'], run: ['Running the audit', 'Audits only read. Nothing in Active Directory is changed.'],
    look: ['Look up', 'Details, groups, members and managers for one person or hundreds. Pick what you need and export it.'], comply: ['Compliance', 'What each standard asks about Active Directory, and the evidence you have for it.'], reviews: ['Access reviews', 'Ask managers and owners who still needs access, then prove it was cleaned up.'],
    saved: ['Results', ''], fix: ['Fix access', 'Change what someone can reach. You see every change before it happens.'], history: ['History', 'Every audit, review and change, newest first.'], domains: ['Domains', 'The domains that audits and look ups read.'], about: ['About', '']
  };
  // Where Back goes. Running is a step, not a place, so it is never remembered.
  var trail = [], here = '';
  function show(view, back) {
    if (!back && here && here !== view && here !== 'run') { trail.push(here); if (trail.length > 30) trail.shift(); }
    here = view; $('backbtn').hidden = view === 'home';
    document.querySelectorAll('.view').forEach(function (v) { v.classList.toggle('on', v.id === 'v-' + view); });
    document.querySelectorAll('nav button').forEach(function (b) { if (b.dataset.view === (['run', 'setup', 'custom'].indexOf(view) >= 0 ? 'new' : view)) b.setAttribute('aria-current', 'page'); else b.removeAttribute('aria-current'); });
    $('title').textContent = TITLES[view][0]; $('subtitle').textContent = view === 'saved' ? 'Saved in ' + $('output').value : view === 'fix' && fix && !$('fixaudit').hidden ? fix.title + ', read ' + fix.started : TITLES[view][1];
    window.scrollTo(0, 0);
    if (view === 'saved' || view === 'home' || view === 'comply' || view === 'reviews') loadLibrary();
    if (view === 'history') loadHistory();
    if (view === 'domains') drawDomains();
    if (view === 'about') { aboutTab('me'); drawFacts(); }
  }
  $('backbtn').addEventListener('click', function () {
    // Close what is open on this screen first, then go to the screen before it.
    if (here === 'reviews' && $('wlist').hidden) { showReview(null); loadLibrary(); return; }
    if (here === 'comply' && !$('cedit').hidden) { $('cecancel').click(); return; }
    if (here === 'new' && multi) { setMulti(false); return; }
    var to = trail.pop(); while (to === here) to = trail.pop(); show(to || 'home', true);
  });
  document.querySelectorAll('nav button').forEach(function (b) { b.addEventListener('click', function () {
    var v = b.dataset.view; if (v === 'new' && !running) { startNew(); setMulti(false); }
    if (v === 'reviews') showReview(null); if (v === 'comply') $('cedit').hidden = !($('cshow').hidden = false);
    show(running && v === 'new' ? 'run' : v);
  }); });
  function note(id, text, bad) { $(id).textContent = text || ''; $(id).className = 'note' + (bad ? ' bad' : ''); $(id).hidden = !text; }

  // Domains and connection
  var conn = null, conn0 = '', attempt = 0, demo = !!def.demo, doms = { real: list(def.server), demo: def.demo ? list(def.server) : [] }, status = [];
  var domList = function () { return demo ? doms.demo : doms.real; };
  var hasDomains = function (text) { if (!conn) return false; var mine = conn.domain.split(', '); return String(text).split(', ').every(function (d) { return mine.indexOf(d) >= 0; }); };
  function connText(state, text) { $('conn').className = 'conn ' + state; $('conn').textContent = ''; add($('conn'), el('i'), document.createTextNode(text)); }
  $('conn').addEventListener('click', function () { show('domains'); });
  async function connect() {
    var mine = ++attempt; fail('connerr'); conn = null; summary(); $('limits').hidden = true; connText('', 'Connecting');
    try {
      var found = await call('connect', { demo: demo, domains: domList() });
      if (mine !== attempt) return;
      if (conn0 !== found.domain) { look.reset(); one = null; $('ocard').hidden = true; wpicked.length = 0; conn0 = found.domain; }
      conn = found; $('limits').hidden = !found.hidden; $('limitsay').textContent = 'You are signed in as ' + boot.user + '. Accounts like that show as Unknown, and audits say they are incomplete. ' + (found.advice || ''); status = list(found.domains); var down = status.filter(function (d) { return !d.Ok; }).length, up = status.length - down;
      connText(down ? 'bad' : 'on', (up > 1 ? up + ' domains' : found.domain) + (demo ? ' (demo)' : '') + (down ? ', ' + down + ' not reachable' : ''));
      ['group', 'user'].forEach(function (k) { if (TYPES[type].pick !== k) lists[k].length = 0; });
      if (groups.length) { var names = groups.map(function (g) { return g.input; }); groups.length = 0; await addNames(names); }
    } catch (e) { if (mine === attempt) { status = domList().map(function (d) { return { Name: d, Domain: d, Ok: false, Message: e.message }; }); connText('bad', 'Not connected'); fail('connerr', e.message); } }
    if (mine !== attempt) return;
    drawDomains(); summary(); loadLibrary();
  }
  function drawDomains() {
    document.querySelector('[name=source][value=' + (demo ? 'demo' : 'domain') + ']').checked = true;
    $('dlist').textContent = '';
    status.forEach(function (d) {
      var li = add(el('li'), add(el('div'), el('b', d.Domain || 'The domain you are signed in to'), el('span', d.Ok ? 'Reading from ' + d.Server : d.Message)), el('span', d.Ok ? 'Connected' : 'Not reachable', 'tag ' + (d.Ok ? 'OK' : 'High')));
      if (domList().length > 1 || (domList().length && !demo)) li.append(btn('Take off list', 'link', function () { var l = domList(); l.splice(l.indexOf(d.Name), 1); saveDomains(); }));
      $('dlist').append(li);
    });
    Array.from($('dfound').children).forEach(function (li) { li.querySelector('button').disabled = domList().concat(status.map(function (s) { return s.Domain; })).indexOf(li.dataset.name) >= 0; });
  }
  async function saveDomains() {
    if (!demo) call('savedomains', { domains: doms.real, outputPath: $('output').value }).catch(function (e) { fail('connerr', e.message); });
    await connect();
  }
  async function addDomain(name) {
    name = name.trim(); if (!name) { $('server').focus(); return; }
    var l = domList();
    // Going from "my own domain" to a list: keep the own one on it.
    if (!l.length && conn) l.push(conn.domain.split(', ')[0]);
    if (l.map(function (x) { return x.toLowerCase(); }).indexOf(name.toLowerCase()) < 0) l.push(name);
    $('server').value = ''; await saveDomains();
  }
  document.querySelectorAll('[name=source]').forEach(function (r) { r.addEventListener('change', function () { demo = r.value === 'demo' && r.checked; $('dfound').textContent = ''; $('dfsay').textContent = ''; connect(); }); });
  $('connect').addEventListener('click', function () { addDomain($('server').value); });
  $('server').addEventListener('keydown', function (e) { if (e.key === 'Enter') { e.preventDefault(); addDomain(this.value); } });
  $('dfind').addEventListener('click', async function () {
    $('dfsay').textContent = 'Looking'; $('dfound').textContent = '';
    try {
      list((await call('finddomains')).found).forEach(function (d) { var li = add(el('li'), add(el('div'), el('b', d.Domain), el('span', d.Source)), btn('Add', 'btn', function () { addDomain(d.Domain); })); li.dataset.name = d.Domain; $('dfound').append(li); });
      $('dfsay').textContent = $('dfound').children.length ? '' : 'No other domains were found.'; drawDomains();
    } catch (e) { $('dfsay').textContent = e.message; }
  });

  // Groups
  var groups = lists.group, hits = [], at = -1, timer, asked = 0;
  function drawGroups() {
    $('glist').textContent = ''; $('gempty').hidden = groups.length > 0;
    groups.forEach(function (g) {
      var li = el('li', null, g.found ? '' : 'bad'), box = add(el('div'), el('b', g.Name), el('span', g.found ? g.Description || 'No description' : 'Not found in this domain. Check the spelling or remove it.'));
      var x = btn('Take off list', 'link', function () { groups.splice(groups.indexOf(g), 1); drawGroups(); }); x.setAttribute('aria-label', 'Take ' + g.Name + ' off the list');
      add(li, box, g.note ? el('span', g.note) : null, x); $('glist').append(li);
    });
    summary();
  }
  async function addNames(names) {
    names = names.map(function (n) { return n.trim().replace(/^"|"$/g, ''); }).filter(function (n) { return n && n[0] !== '#'; });
    if (!names.length) return;
    if (!conn) { fail('runerr', 'Connect to a domain first.'); return; }
    try {
      var target = groups;
      list((await call('resolve', { names: names, kind: TYPES[type].pick })).found).forEach(function (g) {
        if (!target.some(function (o) { return g.found ? o.DN === g.DN : o.Name.toLowerCase() === g.Name.toLowerCase(); })) target.push(g);
      });
      fail('runerr');
    } catch (e) { fail('runerr', e.message); }
    drawGroups();
  }
  function closeHits() { hits = []; at = -1; $('ghits').hidden = true; $('gsearch').setAttribute('aria-expanded', 'false'); $('gsearch').removeAttribute('aria-activedescendant'); }
  function markHit() {
    Array.from($('ghits').children).forEach(function (li, i) { li.setAttribute('aria-selected', String(i === at)); if (i === at) { li.scrollIntoView({ block: 'nearest' }); $('gsearch').setAttribute('aria-activedescendant', li.id); } });
  }
  function pick(name) { closeHits(); asked++; $('gsearch').value = ''; $('gsearch').focus(); addNames([name]); }
  async function search() {
    var text = $('gsearch').value.trim(), mine = ++asked;
    if (text.length < 2 || !conn) { closeHits(); return; }
    var found;
    try { found = list((await call('search', { text: text, kind: TYPES[type].pick })).found); } catch (e) { return; }
    if (mine !== asked) return;
    hits = found.filter(function (h) { return !groups.some(function (g) { return g.DN === h.DN; }); }); at = best(hits, text);
    $('ghits').textContent = '';
    hits.forEach(function (h, i) {
      var li = add(el('li', h.Name), h.Description ? el('span', h.Description) : null); li.id = 'hit' + i; li.setAttribute('role', 'option');
      li.addEventListener('mousedown', function (e) { e.preventDefault(); pick(h.DN); }); $('ghits').append(li);
    });
    if (!hits.length) $('ghits').append(el('li', found.length ? 'Already added.' : 'Nothing matches.', 'none'));
    $('ghits').hidden = false; $('gsearch').setAttribute('aria-expanded', 'true'); markHit();
  }
  $('gsearch').addEventListener('input', function () { at = -1; asked++; clearTimeout(timer); timer = setTimeout(search, 220); });
  $('gsearch').addEventListener('blur', closeHits);
  $('gsearch').addEventListener('paste', function (e) {
    var text = e.clipboardData.getData('text');
    if (/[\r\n;]/.test(text.trim())) { e.preventDefault(); closeHits(); addNames(text.split(/[\r\n;]+/)); }
  });
  $('gsearch').addEventListener('keydown', function (e) {
    if ((e.key === 'ArrowDown' || e.key === 'ArrowUp') && hits.length) { e.preventDefault(); at = (at + (e.key === 'ArrowDown' ? 1 : at < 0 ? 0 : -1) + hits.length) % hits.length; markHit(); }
    else if (e.key === 'Escape') closeHits();
    else if (e.key === 'Enter') { e.preventDefault(); clearTimeout(timer); if (at >= 0) pick(hits[at].DN); else if (this.value.trim()) { var v = this.value; pick(v); } }
  });
  $('gfile').addEventListener('click', function () { $('gfileinput').click(); });
  // Lists from Excel, CSV or text. The tool finds the right column by its heading.
  async function readNames(input, kind) { var f = input.files[0]; if (!f) return []; if (f.size > 8e6) throw new Error('Use a file smaller than 8 MB.'); var data = await base64(f); input.value = ''; return list((await call('readnames', { name: f.name, data: data, kind: kind })).names); }
  function template(name, text) { var a = el('a'); a.href = URL.createObjectURL(new Blob(['\uFEFF' + text], { type: 'text/csv' })); a.download = name; document.body.append(a); a.click(); a.remove(); setTimeout(function () { URL.revokeObjectURL(a.href); }, 5000); }
  function nameTemplate(kind) { if (kind === 'user') template('users-template.csv', 'Account\r\n# Write one account name or email or employee ID on each line\r\n'); else template('groups-template.csv', 'Group\r\n# Write one group name on each line\r\n'); }
  $('gfileinput').addEventListener('change', async function () { try { await addNames(await readNames(this, TYPES[type].pick)); } catch (e) { fail('runerr', e.message); } });
  $('gtemplate').addEventListener('click', function () { nameTemplate(TYPES[type].pick); });
  $('hrtemplate').addEventListener('click', function () { template('leavers-template.csv', 'Employee ID,Name,Termination date\r\n'); $('hrsay').textContent = ''; });

  // Properties and settings
  list(boot.properties).forEach(function (p) {
    var c = el('input'); c.type = 'checkbox'; c.value = p.Id; c.checked = true; c.addEventListener('change', summary); $('props').append(add(el('label'), c, el('span', p.Label)));
  });
  var boxes = function () { return Array.from(document.querySelectorAll('#props input')); };
  $('pall').addEventListener('click', function () { boxes().forEach(function (b) { b.checked = true; }); summary(); });
  $('pnone').addEventListener('click', function () { boxes().forEach(function (b) { b.checked = false; }); summary(); });
  var chosen = function () { return boxes().filter(function (b) { return b.checked; }).map(function (b) { return b.value; }); };
  var extras = function () { return $('extra').value.split(/[,;\s]+/).filter(Boolean); };
  $('prefixes').value = def.prefixes; $('output').value = def.outputPath;
  ['extra', 'stale'].forEach(function (id) { $(id).addEventListener('input', function () { fail('runerr'); summary(); }); });
  $('form').addEventListener('submit', function (e) { e.preventDefault(); });

  list(boot.frameworks).forEach(function (f) { $('framework').append(new Option(f.name, f.id)); });
  $('framework').addEventListener('change', function () { var id = this.value; list(boot.frameworks).forEach(function (f) { if (f.id === id) $('stale').value = f.stale; }); });

  // The form as options, and back again
  function options() {
    var t = TYPES[type];
    return {
      type: type, names: t.pick ? groups.map(function (g) { return g.DN || g.input; }) : [], labels: t.pick ? groups.map(function (g) { return g.Name; }) : [], properties: chosen(), extra: type === 'GroupHealth' || type === 'Domain' ? [] : extras(), title: $('rtitle').value, staleDays: $('stale').value, passwordDays: $('pwdays').value, prefixes: $('prefixes').value.split(','),
      searchBase: t.base ? $('searchbase').value : '', include: $('include').value, neverExpires: $('neverexp').checked, framework: $('framework').value, graceDays: $('grace').value, pairs: $('pairs').value.split('\n'), skipCompare: !$('compare').checked || (findings().length > 0 && findings().indexOf('Outlier') < 0), findings: findings()
    };
  }
  function standard(t, frame) {
    var f = list(boot.frameworks).filter(function (x) { return x.id === frame; })[0];
    return { type: t, names: [], properties: list(boot.properties).map(function (p) { return p.Id; }), extra: [], title: '', staleDays: f ? f.stale : 90, passwordDays: 365, prefixes: def.prefixes.split(','), searchBase: '', include: 'Users', neverExpires: false, framework: frame || '', graceDays: 1, pairs: [], skipCompare: false, findings: [] };
  }
  var editing = null, leavers = null;
  async function fill(o) {
    setType(o.type, list(o.findings));
    $('rtitle').value = o.title || ''; $('stale').value = o.staleDays; $('pwdays').value = o.passwordDays; $('prefixes').value = list(o.prefixes).join(', '); $('searchbase').value = o.searchBase || ''; $('include').value = o.include || 'Users'; $('neverexp').checked = !!o.neverExpires;
    $('framework').value = o.framework || ''; $('grace').value = o.graceDays === undefined ? 1 : o.graceDays; $('pairs').value = list(o.pairs).filter(Boolean).join('\n'); $('compare').checked = !o.skipCompare; $('extra').value = list(o.extra).join(', ');
    boxes().forEach(function (b) { b.checked = list(o.properties).indexOf(b.value) >= 0; });
    if (TYPES[o.type].pick) { groups.length = 0; drawGroups(); await addNames(list(o.names)); }
    summary();
  }
  function keepBox() { $('keeph').textContent = editing ? 'Saved audit' : 'Run it again later'; $('keep').textContent = editing ? 'Save changes' : 'Save to My audits'; $('kname').value = editing ? editing.name : ''; $('kevery').value = editing ? String(editing.every) : '31'; $('ksay').textContent = ''; }
  function startNew() { if (editing) { editing = null; lists.group.length = lists.user.length = 0; } keepBox(); }
  // Opens the form ready to go. Used for audits that need something from you first.
  async function prepare(o, saved, message, tile) { editing = saved || null; TITLES.setup = saved ? [saved.name, TYPES[o.type].long] : tile ? [tile.name, tile.long] : [TYPES[o.type].name, TYPES[o.type].long]; show('setup'); keepBox(); await fill(o); if (message) fail('runerr', message); }
  $('keep').addEventListener('click', async function () {
    var name = $('kname').value.trim(); if (!name) { $('ksay').textContent = 'Give it a name first.'; $('kname').focus(); return; }
    if ((TYPES[type].pick && !groups.length) || (onlyPairs() && !$('pairs').value.trim())) { $('ksay').textContent = $('runhint').textContent; return; }
    try {
      var r = await call('saveaudit', { audit: { id: editing ? editing.id : '', name: name, every: $('kevery').value, options: options() }, outputPath: $('output').value });
      var was = editing; editing = { id: r.id, name: name, every: +$('kevery').value }; keepBox(); $('ksay').textContent = was ? 'Changes saved.' : 'Saved. You will find it on Home, ready to run again.';
    } catch (e) { $('ksay').textContent = e.message; }
  });

  // Leavers from HR
  var hr = null;
  async function base64(file) { return new Promise(function (ok, no) { var r = new FileReader(); r.onload = function () { ok(String(r.result).replace(/^[^,]*,/, '')); }; r.onerror = function () { no(new Error('That file could not be read.')); }; r.readAsDataURL(file); }); }
  async function readHr(order) {
    fail('hrerr');
    try { var r = await call('readleavers', { name: hr.name, data: hr.data, order: order || '' }); } catch (e) { leavers = null; $('hrout').hidden = true; fail('hrerr', e.message); summary(); return; }
    leavers = r; $('hrout').hidden = false;
    $('hrsay').textContent = count(r.count, 'person', 'people') + ' in ' + hr.name + (r.idColumn ? ', matched by ' + r.idColumn : '') + '.' + (r.noDate ? ' ' + r.noDate + ' without a leaving date' + (r.unread ? ', ' + r.unread + ' of them written in a way that could not be read' : '') + '.' : '') + (r.unsure ? ' Say how the dates are written before you run this.' : '');
    $('hrorder').hidden = !r.slashed; $('hrorder').querySelectorAll('button').forEach(function (b) { b.setAttribute('aria-pressed', String(!r.unsure && b.dataset.order === r.order)); });
    var body = $('hrt').tBodies[0]; body.textContent = ''; list(r.sample).forEach(function (p) { body.append(add(el('tr'), el('td', p.id), el('td', p.name), el('td', p.left || 'No date'))); });
    summary();
  }
  $('hrfile').addEventListener('click', function () { $('hrinput').click(); });
  $('hrinput').addEventListener('change', async function () { var f = this.files[0]; if (!f) return; try { if (f.size > 8e6) throw new Error('Use a file smaller than 8 MB.'); hr = { name: f.name, data: await base64(f) }; } catch (e) { fail('hrerr', e.message); return; } this.value = ''; readHr(); });
  $('hrorder').addEventListener('click', function (e) { if (e.target.dataset.order) readHr(e.target.dataset.order); });

  $('pairs').addEventListener('input', summary); $('fall').addEventListener('click', function () { findBoxes().forEach(function (b) { b.checked = true; }); placePairs(); summary(); }); $('fnone').addEventListener('click', function () { findBoxes().forEach(function (b) { b.checked = false; }); placePairs(); summary(); });

  function summary() {
    var pick = TYPES[type].pick, missing = pick ? groups.filter(function (g) { return !g.found; }).length : 0, rows = [['Audit', TYPES[type].name], ['Looks in', conn ? conn.domain : 'Not connected']], plain = type === 'GroupHealth' || type === 'Domain';
    if (pick) rows.push([pick === 'user' ? 'Accounts' : 'Groups', String(groups.length)]);
    if (type === 'Leaver') rows.push(['Leavers', leavers ? String(leavers.count) : 'No list yet']);
    if (FINDS[type]) { var f = findings(); rows.push(['Checks', f.length ? f.length === 1 ? boot.findings[f[0]] : f.length + ' of ' + FINDS[type].length : 'Everything']); }
    if (!plain) rows.push(['Details per person', String(chosen().length + extras().length)]);
    $('propsum').textContent = chosen().length === boxes().length ? 'All' : chosen().length + ' of ' + boxes().length;
    $('sum').textContent = ''; rows.forEach(function (x) { $('sum').append(add(el('div'), el('dt', x[0]), el('dd', x[1]))); });
    var wait = !conn ? 'Connect to a domain to start.' : pick && !groups.length ? 'Add at least one ' + (pick === 'user' ? 'account' : 'group') + ' to start.' : missing ? missing + ' not found. Fix or take ' + (missing === 1 ? 'it' : 'them') + ' off the list.' : type === 'Leaver' && !leavers ? 'Choose the list from HR to start.' : type === 'Leaver' && leavers.unsure ? 'Say how the dates are written.' : FINDS[type] && !findBoxes().some(function (b) { return b.checked; }) ? 'Tick at least one thing to check.' : onlyPairs() && !$('pairs').value.trim() ? 'Write at least one pair of groups to start.' : '';
    $('gorun').disabled = !!wait;
    $('gorun').textContent = pick && groups.length > 1 ? 'Audit ' + groups.length + (pick === 'user' ? ' accounts' : ' groups') : 'Run audit';
    $('runhint').textContent = wait || 'Audits only read. Nothing in AD is changed.';
  }

  // Run one audit, or several in a row
  var running = false, queue = [], done = [], back = 'setup', total = 0;
  $('gorun').addEventListener('click', function () { fail('runerr'); var o = options(); if (editing) o.savedId = editing.id; runAll([{ name: $('rtitle').value.trim() || (editing ? editing.name : TYPES[type].name + ' audit'), options: o }], 'setup'); });
  function needsYou(o) { return o.type === 'Leaver' || !!(TYPES[o.type].pick && !list(o.names).length) || (list(o.findings).join() === 'ToxicPair' && !list(o.pairs).filter(Boolean).length); }
  var SAY = { comply: 'csay', home: 'hsay', saved: 'psay', reviews: 'wsay' }, then = null;
  function runAll(jobs, view, next2) {
    if (running) { show('run'); return; }
    then = next2 || null; note('psay', ''); queue = jobs.slice(); total = jobs.length; done = []; back = view; running = true; next();
  }
  async function next() {
    var job = queue[0], o = Object.assign({}, job.options, { outputPath: $('output').value }); if (!o.title) o.title = job.name; if (job.savedId) o.savedId = job.savedId;
    if (here !== 'run' && here !== back) trail.push(here);
    $('rhead').textContent = total > 1 ? job.name + ' (' + (total - queue.length + 1) + ' of ' + total + ')' : job.name; $('rstatus').textContent = 'Connecting'; $('rbar').style.width = '3%'; show('run', true);
    try { await call('run', o); poll(); } catch (e) { finished({ state: 'failed', message: e.message }); }
  }
  function finished(s) {
    var job = queue.shift(); done.push({ job: job, s: s });
    if (queue.length) { next(); return; }
    running = false; show(back, true);
    if (total === 1) {
      if (s.state === 'done' && then) then(s);
      else if (s.state === 'done') openReport({ id: s.id, name: job.name, hash: s.hash, folder: s.folder, type: s.type });
      else if (back === 'setup') fail('runerr', s.message); else if (back === 'custom') fail('cuerr', s.message); else note(SAY[back], job.name + ' did not finish. ' + s.message, true);
      return;
    }
    var bad = done.filter(function (d) { return d.s.state !== 'done'; });
    note(SAY[back], (total - bad.length) + ' of ' + total + ' audits finished.' + bad.map(function (d) { return ' ' + d.job.name + ': ' + d.s.message; }).join(''), bad.length > 0);
  }
  async function poll() {
    if (!running) return;
    var s;
    try { s = await call('status'); } catch (e) { finished({ state: 'failed', message: e.message }); return; }
    if (!running) return;
    if (s.state === 'running') { $('rstatus').textContent = s.status; $('rbar').style.width = Math.max(3, s.percent) + '%'; setTimeout(poll, 400); return; }
    finished(s.state === 'idle' ? { state: 'failed', message: 'It stopped before it finished.' } : s);
  }
  $('cancel').addEventListener('click', function () { running = false; queue = []; call('cancel').catch(function () { }); show(back, true); });

  // A mix of checks. Those that need the same data run as one audit.
  var MIX = ['Service', 'Privilege', 'GroupHealth', 'Inactive', 'Disabled', 'Admin', 'Domain'];
  MIX.forEach(function (t) {
    var box = add(el('fieldset'), el('legend', TYPES[t].name)), row = function (text, code) { var c = el('input'); c.type = 'checkbox'; c.value = code; c.dataset.type = t; box.append(add(el('label'), c, el('span', text))); };
    if (FINDS[t]) FINDS[t].forEach(function (code) { if (code !== 'ToxicPair') row(boot.findings[code], code); }); else row(TYPES[t].hint, ''); $('cgroups').append(box);
  });
  var savedMix = {};   // what was saved here, so running it now counts as that audit's run
  function mix() {
    var by = {}, name = $('cuname').value.trim() || 'Custom audit'; $('cgroups').querySelectorAll('input:checked').forEach(function (c) { (by[c.dataset.type] = by[c.dataset.type] || []).push(c.value); });
    var kinds = Object.keys(by); return kinds.map(function (t) { var some = by[t].filter(Boolean), all = FINDS[t] && some.length === FINDS[t].length, title = kinds.length > 1 ? name + ': ' + TYPES[t].name.toLowerCase() : name; return { name: title, options: Object.assign(standard(t), { title: title, findings: all ? [] : some, skipCompare: some.indexOf('Outlier') < 0 }) }; });
  }
  $('cform').addEventListener('submit', function (e) { e.preventDefault(); fail('cuerr'); $('cusay').textContent = ''; var jobs = mix(); if (!conn) fail('cuerr', 'Connect to a domain first.'); else if (!jobs.length) fail('cuerr', 'Tick at least one check.'); else { jobs.forEach(function (j) { var k = savedMix[j.name]; if (k && k.is === JSON.stringify(j.options)) j.savedId = k.id; }); runAll(jobs, jobs.length > 1 ? 'saved' : 'custom'); } });
  $('cusave').addEventListener('click', async function () {
    fail('cuerr'); var jobs = mix(); if (!jobs.length) { fail('cuerr', 'Tick at least one check.'); return; } if (!$('cuname').value.trim()) { fail('cuerr', 'Give it a name first.'); $('cuname').focus(); return; }
    try { for (var i = 0; i < jobs.length; i++) savedMix[jobs[i].name] = { id: (await call('saveaudit', { audit: { id: (savedMix[jobs[i].name] || {}).id || '', name: jobs[i].name, every: $('cuevery').value, options: jobs[i].options }, outputPath: $('output').value })).id, is: JSON.stringify(jobs[i].options) }; $('cusay').textContent = 'Saved. You will find ' + (jobs.length > 1 ? 'them' : 'it') + ' on Home, ready to run again.'; } catch (x) { fail('cuerr', x.message); }
  });

  // A search box with a list of matches under it. Used wherever one user or group has to be found.
  // Enter takes the exact name if it is there, otherwise the first suggestion.
  function best(hits, text) { text = text.toLowerCase(); for (var i = 0; i < hits.length; i++) if (hits[i].Name.toLowerCase() === text || (hits[i].Description || '').toLowerCase().split(', ').indexOf(text) >= 0) return i; return hits.length ? 0 : -1; }
  function combo(id, listId, kind, take, skip) {
    var box = $(id), ul = $(listId), hits = [], at = -1, timer, asked = 0;
    function shut() { hits = []; at = -1; ul.hidden = true; box.setAttribute('aria-expanded', 'false'); box.removeAttribute('aria-activedescendant'); }
    function mark() { Array.from(ul.children).forEach(function (li, i) { li.setAttribute('aria-selected', String(i === at)); if (i === at) { li.scrollIntoView({ block: 'nearest' }); box.setAttribute('aria-activedescendant', li.id); } }); }
    function pick(h) { shut(); asked++; box.value = ''; take(h); }
    async function search() {
      var text = box.value.trim(), mine = ++asked, found = []; if (text.length < 2 || !conn) { shut(); return; }
      try { (await Promise.all(kind().map(function (k) { return call('search', { text: text, kind: k }); }))).forEach(function (r) { found = found.concat(list(r.found)); }); } catch (e) { return; }
      if (mine !== asked) return; hits = found.filter(function (h) { return !skip || !skip(h.DN); }); at = best(hits, text); ul.textContent = '';
      hits.forEach(function (h, i) { var li = add(el('li', h.Name), h.Description ? el('span', h.Description) : null); li.id = listId + i; li.setAttribute('role', 'option'); li.addEventListener('mousedown', function (e) { e.preventDefault(); pick(h); }); ul.append(li); });
      if (!hits.length) ul.append(el('li', found.length ? 'Already there.' : 'Nothing matches.', 'none')); ul.hidden = false; box.setAttribute('aria-expanded', 'true'); mark();
    }
    box.addEventListener('input', function () { at = -1; asked++; clearTimeout(timer); timer = setTimeout(search, 220); }); box.addEventListener('blur', shut);
    box.addEventListener('keydown', function (e) {
      if ((e.key === 'ArrowDown' || e.key === 'ArrowUp') && hits.length) { e.preventDefault(); at = (at + (e.key === 'ArrowDown' ? 1 : -1) + hits.length) % hits.length; mark(); }
      else if (e.key === 'Escape') shut(); else if (e.key === 'Enter') { e.preventDefault(); clearTimeout(timer); if (at >= 0) pick(hits[at]); else search(); }
    });
  }
  function pills(id, items, change) { $(id).textContent = ''; items.forEach(function (x) { var b = btn(x.Name, 'pick', function () { items.splice(items.indexOf(x), 1); change(); }); b.setAttribute('aria-label', 'Take ' + x.Name + ' off the list'); $(id).append(b); }); }

  // Report
  var open = null;
  function openReport(r) {
    open = r; $('vname').textContent = r.name; $('vhash').textContent = 'Saved in ' + r.folder;
    $('vcopy').hidden = !r.hash; $('vfix').hidden = !!def.readOnly || !canFix(r.type); $('vreview').hidden = REVIEWABLE.indexOf(r.type) < 0; $('vmsg').hidden = true; $('viewer').hidden = false; $('shell').inert = true;
    $('frame').src = '/report/' + r.id + '#' + document.documentElement.dataset.theme; $('vback').focus();
  }
  $('vback').addEventListener('click', function () { $('viewer').hidden = true; $('shell').inert = false; $('frame').src = 'about:blank'; loadLibrary(); });
  function say(text, bad) { $('vmsg').textContent = text; $('vmsg').className = bad ? 'bad' : ''; $('vmsg').hidden = false; }
  $('vcopy').addEventListener('click', async function () {
    try { await navigator.clipboard.writeText(open.hash); say('Manifest hash copied. Keep it with your review ticket: ' + open.hash); } catch (e) { say('Manifest hash: ' + open.hash); }
  });
  $('vverify').addEventListener('click', async function () {
    try {
      var bad = list((await call('verify', { id: open.id, hash: open.hash || '' })).files).filter(function (f) { return f.Result === 'Changed' || f.Result === 'Missing'; });
      if (bad.length) say('Not as saved: ' + bad.map(function (f) { return f.File + ' (' + f.Result.toLowerCase() + ')'; }).join(', '), true);
      else say(open.hash ? 'All files are unchanged since the audit ran.' : 'All files match the manifest. To prove the manifest itself is unchanged, compare it with the hash you saved.');
    } catch (e) { say(e.message, true); }
  });
  $('vfolder').addEventListener('click', function () { call('openfolder', { id: open.id }).catch(function (e) { say(e.message, true); }); });

  $('vexcel').addEventListener('click', function () { call('openworkbook', { id: open.id }).catch(function (e) { say(e.message, true); }); });
  $('vreview').addEventListener('click', async function () { var id = open.id; $('vback').click(); show('reviews'); await loadLibrary(); reviewForm(id); });
  $('vfix').addEventListener('click', function () { var r = open; $('vback').click(); openFix(r.id); });

  // Everything kept on disk: results, saved audits, checklists and reviews
  var lib = { audits: [], saved: [], lists: [], reviews: [] }, asking = 0, listed = '';
  var STATE = { Never: ['Not checked yet', 'Info'], Due: ['Out of date', 'Review'], Incomplete: ['Data incomplete', 'High'], Findings: ['Open findings', 'High'], Good: ['Nothing open', 'OK'] };
  var every = function (d) { return { 0: 'When I choose', 7: 'Every week', 31: 'Every month', 92: 'Every quarter', 183: 'Every 6 months', 182: 'Every 6 months', 366: 'Every year', 365: 'Every year' }[d] || 'Every ' + d + ' days'; };
  var day = function (t) { return String(t || '').slice(0, 10); };
  function stateTag(x) { var s = STATE[x.state], n = x.open === undefined ? (x.last ? x.last.toFix : 0) : x.open; return el('span', x.state === 'Findings' ? count(n, 'open finding') : s[0], 'tag ' + s[1]); }
  function opener(a, text) { return btn(text || 'Open', 'link', function () { openReport({ id: a.id, name: a.title, folder: a.folder, type: a.type }); }); }
  async function loadLibrary() {
    var mine = ++asking, l;
    try { l = await call('library', { outputPath: $('output').value }); } catch (e) { note('hsay', e.message, true); return; }
    if (mine !== asking) return;
    ['audits', 'saved', 'lists', 'reviews', 'domains'].forEach(function (k) { lib[k] = list(l[k]); }); lib.lists.forEach(function (c) { c.controls = list(c.controls); });
    var late = lib.reviews.filter(function (r) { return r.state === 'Overdue' || r.state === 'Ready to sign'; }).length; $('b-reviews').textContent = late; $('b-reviews').hidden = !late;
    drawHome(); drawPast(); drawLists(); drawReviews();
  }

  // Home
  function dueAudits() { return lib.saved.filter(function (s) { return s.every && (s.state === 'Never' || s.state === 'Due'); }); }
  function job(s) { return { name: s.name, options: s.options, savedId: s.id }; }
  function runSaved(s) { if (needsYou(s.options)) prepare(s.options, s, s.options.type === 'Leaver' ? 'Choose the latest list from HR, then run it.' : ''); else runAll([job(s)], 'home'); }
  function drawHome() {
    var due = dueAudits(), items = [];
    due.forEach(function (s) { items.push([s.name, s.last ? 'Last run ' + day(s.last.started) + ', repeats ' + every(s.every).toLowerCase() : 'Has not run yet', 'Run now', function () { runSaved(s); }]); });
    lib.reviews.forEach(function (r) { if (r.state === 'Overdue') items.push([r.title, 'Answers were due ' + r.due + ', ' + (r.total - r.answered) + ' still open', 'Open review', function () { openReview(r.id); }]); else if (r.state === 'Ready to sign') items.push([r.title, 'Everything is answered and removed', 'Sign it off', function () { openReview(r.id); }]); });
    lib.saved.forEach(function (s) { if (due.indexOf(s) < 0 && s.last && (s.state === 'Findings' || s.state === 'Incomplete')) items.push([s.name, s.state === 'Findings' ? count(s.last.toFix, 'finding') + ' to look at' + (s.last.changed ? ', ' + count(s.last.changed, 'change') + ' since the time before' : '') : 'Some data could not be read', 'Open report', function () { openReport({ id: s.last.id, name: s.last.title, folder: s.last.folder, type: s.last.type }); }]); });
    $('hlead').textContent = items.length ? count(items.length, 'thing needs', 'things need') + ' you.' : lib.saved.length ? 'Nothing is due.' : 'See who has access, find what is risky, and fix it safely.';
    $('hnote').textContent = !conn ? 'Connect to a domain to start.' : 'Looking at ' + conn.domain + (demo ? ', a made-up company to try things on.' : '.');
    $('todobox').hidden = !items.length; $('todo').textContent = '';
    items.slice(0, 12).forEach(function (x) { $('todo').append(add(el('li'), add(el('div'), el('b', x[0]), el('span', x[1])), btn(x[2], 'btn', x[3]))); });
    var ready = due.filter(function (s) { return !needsYou(s.options); }); $('rundue').hidden = ready.length < 2; $('rundue').textContent = 'Run all ' + ready.length + ' that are due'; $('rundue').onclick = function () { runAll(ready.map(job), 'home'); };
    var body = $('mine').tBodies[0]; body.textContent = '';
    lib.saved.forEach(function (s) {
      var acts = el('td', null, 'acts'), del = btn('Delete', 'link', async function () {
        if (del.textContent === 'Delete') { del.textContent = 'Delete for good?'; setTimeout(function () { del.textContent = 'Delete'; }, 4000); return; }
        try { await call('deleteitem', { kind: 'audits', id: s.id, outputPath: $('output').value }); note('hsay', 'Deleted ' + s.name + '. Its past results are kept.'); } catch (e) { note('hsay', e.message, true); } loadLibrary();
      });
      add(acts, btn('Run', 'btn', function () { runSaved(s); }), btn('Change', 'link', function () { prepare(s.options, s); }), del);
      body.append(add(el('tr'), add(el('td'), el('b', s.name), el('span', TYPES[s.options.type].name + (list(s.options.findings).length ? ', only ' + list(s.options.findings).slice(0, 2).map(function (f) { return boot.findings[f].toLowerCase(); }).join(', ') + (list(s.options.findings).length > 2 ? ' and more' : '') : '') + (list(s.options.labels).length ? ': ' + list(s.options.labels).slice(0, 3).join(', ') + (list(s.options.labels).length > 3 ? ' and more' : '') : ''), 'subt')), el('td', every(s.every)), s.last ? add(el('td', day(s.last.started) + ' '), opener(s.last)) : el('td', 'Never'), add(el('td'), stateTag(s)), acts));
    });
    if (!lib.saved.length) { var c = el('td', 'Nothing saved yet. Set up an audit under New audit and choose Save to My audits.', 'empty'); c.colSpan = 5; body.append(add(el('tr'), c)); }
  }
  [['t-Service', 'Check service accounts', 'Owners, old passwords and admin rights', function () { prepare(standard('Service')); }], ['t-Leaver', 'Check who has left', 'Compare the list from HR with AD', function () { prepare(standard('Leaver')); }], ['i-comply', 'Get ready for an audit', 'ISO 27001, PCI DSS, SOX, CIS or your own', function () { show('comply'); }], ['i-look', 'Look someone up', 'Groups, manager and account details', function () { show('look'); }]]
    .forEach(function (x) { var b = btn(null, 'start', x[3]); add(b, icon(x[0]), el('b', x[1]), el('span', x[2])); $('starts').append(b); });

  // Results
  function drawPast() {
    var body = $('past').tBodies[0]; body.textContent = '';
    lib.audits.forEach(function (r) {
      var box = add(el('td', null, 'acts'), btn('Open', 'btn', function () { openReport({ id: r.id, name: r.title, folder: r.folder, type: r.type }); }));
      if (!def.readOnly && canFix(r.type)) box.append(btn('Fix access', 'btn', function () { openFix(r.id); }));
      add(body, add(el('tr'), add(el('td', r.title), el('span', [r.kind, r.domain, r.framework].filter(Boolean).join(', '), 'subt')), el('td', r.started), el('td', r.accounts, 'n'), el('td', r.high, 'n'), el('td', r.compared ? r.changed : 'First run', 'n'), add(el('td'), el('span', r.result, 'tag ' + (r.result === 'Complete' ? 'Match' : 'Incomplete'))), box));
    });
    if (!lib.audits.length) { var c = el('td', 'No audits in this folder yet. Run one, or change the folder under New audit.', 'empty'); c.colSpan = 7; body.append(add(el('tr'), c)); }
  }

  // Compliance
  function drawLists() {
    if (!lib.lists.some(function (c) { return c.id === listed; })) listed = lib.lists.length ? lib.lists[0].id : '';
    $('ctabs').textContent = '';
    lib.lists.forEach(function (c) { var b = btn(c.name, '', function () { listed = c.id; $('cedit').hidden = true; $('cshow').hidden = false; note('csay', ''); drawLists(); }); b.setAttribute('role', 'tab'); b.setAttribute('aria-selected', String(c.id === listed)); $('ctabs').append(b); });
    $('ctabs').append(btn('New checklist', 'plus', function () { editList(null); }));
    var c = lib.lists.filter(function (x) { return x.id === listed; })[0]; if (!c) return;
    $('cname').textContent = c.name; $('cnote').textContent = c.note || ''; $('cfoot').hidden = c.own;
    var jobs = [], seen = {}, waiting = 0, tally = { Good: 0, Findings: 0, Incomplete: 0, Due: 0, Never: 0 }, body = $('ct').tBodies[0]; body.textContent = '';
    c.controls.forEach(function (x) {
      tally[x.state]++;
      var saved = lib.saved.filter(function (s) { return s.id === x.audit; })[0], what = c.own ? saved && job(saved) : { name: TYPES[x.type].name + ' for ' + c.name, options: standard(x.type, c.id) }, key = c.own ? x.audit : x.type, ask = what && (needsYou(what.options) || x.pairs);
      if (what && (x.state === 'Never' || x.state === 'Due') && !seen[key]) { seen[key] = true; if (ask) { waiting++; if (x.pairs) seen[key] = false; } else jobs.push(what); }
      var run = what ? btn(ask ? 'Set up' : x.last ? 'Run again' : 'Run', 'btn', function () { if (ask) prepare(what.options, saved, x.pairs ? 'Write down which groups one person should not hold together, then run it.' : ''); else runAll([what], 'comply'); }) : null;
      body.append(add(el('tr'), el('td', x.ref, 'ref'), add(el('td', x.text), el('span', (c.own ? x.auditName || 'No audit chosen' : TYPES[x.type].name + ' audit') + ', ' + every(x.every).toLowerCase(), 'subt')), add(el('td'), stateTag(x)), x.last ? add(el('td', null, 'ev'), opener(x.last, x.last.title), el('span', day(x.last.started), 'subt'), signed(x)) : add(el('td', x.review ? null : 'None yet'), signed(x)), add(el('td', null, 'acts'), run)));
    });
    $('cbar').textContent = ''; [['Good', 'OK'], ['Findings', 'High'], ['Incomplete', 'High'], ['Due', 'Review'], ['Never', 'none']].forEach(function (k) { if (tally[k[0]]) { var i = el('i', null, k[1]); i.style.flex = tally[k[0]]; $('cbar').append(i); } });
    $('csum').textContent = tally.Good + ' of ' + c.controls.length + ' have current evidence and nothing open.' + (tally.Findings ? ' ' + tally.Findings + ' with open findings.' : '') + (tally.Incomplete ? ' ' + tally.Incomplete + ' with incomplete data.' : '') + (tally.Due ? ' ' + tally.Due + ' out of date.' : '') + (tally.Never ? ' ' + tally.Never + ' not checked yet.' : '');
    var box = $('cbtns'); box.textContent = '';
    if (c.own) {
      var del = btn('Delete', 'btn', async function () { if (del.textContent === 'Delete') { del.textContent = 'Delete for good?'; setTimeout(function () { del.textContent = 'Delete'; }, 4000); return; } try { await call('deleteitem', { kind: 'checklists', id: c.id, outputPath: $('output').value }); } catch (e) { note('csay', e.message, true); } loadLibrary(); });
      add(box, del, btn('Change', 'btn', function () { editList(c); }));
    }
    box.append(btn('Export evidence list', 'btn', async function () { try { var f = await call('exportchecklist', { id: c.id, outputPath: $('output').value }); note('csay', 'Saved as ' + f.file + '. '); $('csay').append(btn('Open it', 'link', function () { call('openexport').catch(function (e) { note('csay', e.message, true); }); })); } catch (e) { note('csay', e.message, true); } }));
    if (jobs.length) box.append(btn(jobs.length > 1 ? 'Run ' + jobs.length + ' missing audits' : 'Run the missing audit', 'btn pri', function () { note('csay', ''); runAll(jobs, 'comply'); }));
    else if (waiting) $('csum').textContent += ' The rest need something from you. Choose Set up.';
  }
  function signed(x) { return x.review ? add(el('div'), btn(x.review.title, 'link', function () { openReview(x.review.id); }), el('span', 'Review signed off ' + day(x.review.signed.On), 'subt')) : null; }
  var editId = '';
  function editRow(x) {
    x = x || { ref: '', text: '', audit: '', every: 92 };
    var row = el('div', null, 'cerow'), field = function (label, input, cls) { input.className = 'k-' + cls; return add(el('label', label, 'field f-' + cls), input); }, ref = el('input'), text = el('input'), pick = el('select'), rep = el('select');
    ref.value = x.ref; ref.maxLength = 40; ref.placeholder = 'AC-1'; text.value = x.text; text.maxLength = 300; text.placeholder = 'Admin accounts are checked every month';
    pick.append(new Option('Not chosen yet', '')); if (lib.saved.length) { var g = el('optgroup'); g.label = 'My audits'; lib.saved.forEach(function (s) { g.append(new Option(s.name, s.id)); }); pick.append(g); }
    var h = el('optgroup'); h.label = 'Standard audits'; Object.keys(TYPES).forEach(function (t) { if (!TYPES[t].pick) h.append(new Option(TYPES[t].name, 'std:' + t)); }); pick.append(h); pick.value = x.audit || '';
    [7, 31, 92, 183, 366, 0].forEach(function (d) { rep.append(new Option(d ? every(d) : 'Once', d)); }); rep.value = String(x.every); if (!rep.value) { rep.append(new Option(every(x.every), x.every)); rep.value = String(x.every); }
    add(row, field('Reference', ref, 'ref'), field('What it asks', text, 'text'), field('Answered by', pick, 'audit'), field('Check', rep, 'every'), btn('Take out', 'link', function () { row.remove(); if (!$('cerows').children.length) editRow(); })); $('cerows').append(row); return text;
  }
  function editList(c) {
    editId = c ? c.id : ''; $('ceh').textContent = c ? 'Change checklist' : 'New checklist'; $('cen').value = c ? c.name : ''; $('cet').value = c ? c.note : ''; $('cerows').textContent = ''; fail('ceerr'); note('csay', '');
    if (c) c.controls.forEach(editRow); else { editRow(); editRow(); editRow(); }
    $('cshow').hidden = true; $('cedit').hidden = false; $('cen').focus();
  }
  $('cemore').addEventListener('click', function () { editRow().focus(); });
  $('cecancel').addEventListener('click', function () { $('cedit').hidden = true; $('cshow').hidden = false; });
  $('cedit').addEventListener('submit', async function (e) {
    e.preventDefault(); fail('ceerr'); var rows = Array.from($('cerows').children).map(function (r) { var v = function (k) { return r.querySelector('.k-' + k).value; }; return { ref: v('ref'), text: v('text'), audit: v('audit'), every: v('every') }; }).filter(function (r) { return r.text.trim(); }), made = {};
    try {
      if (!$('cen').value.trim()) throw new Error('Give the checklist a name.'); if (!rows.length) throw new Error('Write at least one requirement.');
      for (var i = 0; i < rows.length; i++) {
        var a = rows[i].audit; if (a.indexOf('std:') !== 0) continue;
        // A standard audit becomes a saved one, so it can be run again and changed later.
        var t = a.slice(4), name = TYPES[t].name + ' for ' + $('cen').value.trim(), had = lib.saved.filter(function (s) { return s.name === name; })[0];
        if (!made[t]) made[t] = had ? had.id : (await call('saveaudit', { audit: { name: name, every: rows[i].every, options: standard(t) }, outputPath: $('output').value })).id;
        rows[i].audit = made[t];
      }
      var r = await call('savechecklist', { checklist: { id: editId, name: $('cen').value, note: $('cet').value, controls: rows }, outputPath: $('output').value });
      listed = r.id; $('cedit').hidden = true; $('cshow').hidden = false; await loadLibrary();
    } catch (x) { fail('ceerr', x.message); }
  });

  // Access reviews
  var rev = null, rsel = new Set(), rlimit = 200;
  var RSTATE = { Open: 'Info', Overdue: 'High', 'Ready to sign': 'Review', 'Signed off': 'OK' }, REVIEWABLE = ['Group', 'User', 'Admin', 'Privilege'];
  function drawReviews() {
    var body = $('wt').tBodies[0]; body.textContent = '';
    lib.reviews.forEach(function (r) { body.append(add(el('tr'), add(el('td'), el('b', r.title), el('span', r.domain + (r.demo ? ' (demo)' : '') + ', started ' + day(r.started), 'subt')), el('td', r.due), el('td', r.answered + ' of ' + r.total), add(el('td'), el('span', r.state, 'tag ' + RSTATE[r.state])), add(el('td', null, 'acts'), btn('Open', 'btn', function () { openReview(r.id); })))); });
    if (!lib.reviews.length) { var c = el('td', 'No reviews yet. Choose Start a review and pick the groups to check.', 'empty'); c.colSpan = 5; body.append(add(el('tr'), c)); }
  }
  function showReview(mode) { $('wlist').hidden = !!mode; $('wform').hidden = mode !== 'form'; $('wone').hidden = mode !== 'one'; note('wsay', ''); }
  var wpicked = [];
  function drawPicked() { pills('wgchips', wpicked, drawPicked); }
  combo('wgsearch', 'wghits', function () { return ['group']; }, function (h) { wpicked.push(h); drawPicked(); $('wgsearch').focus(); }, function (dn) { return wpicked.some(function (x) { return x.DN === dn; }); });
  function reviewFrom(v) { document.querySelector('[name=wfrom][value=' + v + ']').checked = true; $('wgroups').hidden = v !== 'groups'; $('wauditbox').hidden = v === 'groups'; fail('werr'); }
  document.querySelectorAll('[name=wfrom]').forEach(function (x) { x.addEventListener('change', function () { reviewFrom(x.value); }); });
  function reviewForm(id) {
    var some = lib.audits.filter(function (a) { return REVIEWABLE.indexOf(a.type) >= 0 && hasDomains(a.domain) && a.demo === demo; }); showReview('form'); $('waudit').textContent = '';
    some.forEach(function (a) { $('waudit').append(new Option(a.title + ', ' + day(a.started), a.id)); }); if (id) $('waudit').value = id;
    var d = new Date(Date.now() + 14 * 864e5); $('wdue').value = d.toISOString().slice(0, 10); $('wtitle').value = ''; wpicked.length = 0; drawPicked(); document.querySelector('[name=wfrom][value=audit]').disabled = !some.length; reviewFrom(id ? 'audit' : 'groups');
  }
  $('wnew').addEventListener('click', function () { reviewForm(); }); $('wcancel').addEventListener('click', function () { showReview(null); });
  $('wform').addEventListener('submit', async function (e) {
    e.preventDefault(); fail('werr');
    var body = { by: $('wby').value, fallback: $('wfall').value, due: $('wdue').value, title: $('wtitle').value, outputPath: $('output').value };
    async function start(id) { try { body.audit = id; var r = await call('startreview', body); await openReview(r.id); } catch (x) { showReview('form'); fail('werr', x.message); } }
    if (!body.fallback.trim()) { fail('werr', 'Say who decides when there is no manager or owner.'); $('wfall').focus(); return; }
    if (document.querySelector('[name=wfrom]:checked').value === 'audit') { start($('waudit').value); return; }
    if (!wpicked.length) { fail('werr', 'Pick at least one group to review.'); $('wgsearch').focus(); return; }
    var o = standard('Group'); o.names = wpicked.map(function (g) { return g.DN; }); o.title = body.title.trim() || wpicked.slice(0, 3).map(function (g) { return g.Name; }).join(', ');
    runAll([{ name: o.title, options: o }], 'reviews', function (s) { start(s.id); });
  });
  async function openReview(id, message) {
    var r; try { r = await call('review', { id: id }); } catch (e) { note('wsay', e.message, true); return; }
    var same = rev && rev.id === id; rev = { id: id, sum: r.summary, items: list(r.items) }; rsel.clear();
    if (!same) { rlimit = 200; $('wsearch').value = ''; $('wstate').value = ''; $('wwho').textContent = ''; $('wwho').append(new Option('Everyone', '')); Array.from(new Set(rev.items.map(function (i) { return i.Reviewer; }))).sort().forEach(function (n) { $('wwho').append(new Option(n, n)); }); }
    if (!$('v-reviews').classList.contains('on')) show('reviews'); showReview('one'); note('wsay', message); drawOne();
  }
  function drawOne() {
    var s = rev.sum, items = rev.items, who = {}, locked = !!s.signed; $('wname').textContent = s.title;
    $('winfo').textContent = s.domain + '. Decided by ' + (s.by === 'Owner' ? 'group owners' : 'managers') + '. Answers due ' + s.due + '.'; $('wduebox').hidden = locked; $('wduenew').value = s.due; $('whandbox').hidden = true;
    var kept = items.filter(function (i) { return i.Decision === 'Keep'; }).length, gone = items.filter(function (i) { return i.Decision === 'Remove'; }).length; $('wbarp').textContent = ''; [[kept, 'OK'], [gone, 'High'], [items.length - kept - gone, 'none']].forEach(function (k) { if (k[0]) { var i = el('i', null, k[1]); i.style.flex = k[0]; $('wbarp').append(i); } }); $('wbars').textContent = kept + ' keep, ' + gone + ' remove, ' + (items.length - kept - gone) + ' without an answer.';
    items.forEach(function (i) { var w = who[i.Reviewer] = who[i.Reviewer] || { name: i.Reviewer, mail: i.Email, all: 0, got: 0 }; w.all++; if (i.Decision) w.got++; });
    var steps = $('wsteps'); steps.textContent = ''; var people = Object.values(who);
    function step(title, text, ok) { var li = add(el('li', null, ok ? 'ok' : ''), el('h3', title), el('p', text)); steps.append(li); return li; }
    var one = step('Send the files', count(people.length, 'file') + ' made, one for each reviewer. Attach each one to an email. The tool does not send anything itself.', s.answered > 0), acts = el('div', null, 'lexp');
    if (!locked) { add(one, add(acts, btn('Open the folder', 'btn', function () { call('openreview', { id: rev.id }).catch(function (e) { note('wsay', e.message, true); }); }), btn('Copy a message', 'btn', async function () { var t = 'Hello,\n\nWe are checking who still needs access, and some of the people on the list are yours to decide on. Please open the attached file, choose Keep or Remove for each person, and send it back to me by ' + s.due + '.\n\nIf you are not sure about someone, check with them first. Thank you.'; try { await navigator.clipboard.writeText(t); note('wsay', 'Message copied. Paste it into your email.'); } catch (e) { note('wsay', t); } }))); }
    var ul = el('ul', null, 'who2'); people.sort(function (a, b) { return a.got / a.all - b.got / b.all; }).slice(0, 8).forEach(function (w) { ul.append(add(el('li'), add(el('span', w.name), w.mail ? el('small', w.mail) : null, w.got < w.all && !locked ? btn('Copy reminder', 'link', async function () { var t = 'Hello ' + w.name + ',\n\nA reminder that ' + count(w.all - w.got, 'answer is', 'answers are') + ' still open in ' + s.title + '. Please open the file I sent, choose Keep or Remove for each person, and send it back by ' + s.due + '.\n\nIf someone else should decide, tell me who and I will hand it over. Thank you.'; try { await navigator.clipboard.writeText(t); note('wsay', 'Reminder for ' + w.name + ' copied. Paste it into your email.'); } catch (e) { note('wsay', t); } }) : null), el('b', w.got + ' of ' + w.all))); }); if (people.length > 8) ul.append(el('li', 'and ' + (people.length - 8) + ' more')); one.append(ul);
    var two = step('Bring back the answers', s.answered + ' of ' + s.total + ' answered.' + (s.answered < s.total ? ' You can also answer in the list below.' : ''), s.answered === s.total);
    if (!locked) two.append(btn('Load answered files', 'btn' + (s.answered < s.total ? ' pri' : ''), function () { $('wfile').click(); }));
    var out = items.filter(function (i) { return i.Decision === 'Remove'; }), left = out.filter(function (i) { return !i.Removed; });
    var three = step('Remove the access', !out.length ? 'Nothing is marked Remove' + (s.answered < s.total ? ' yet.' : '.') : s.removed + ' of ' + out.length + ' gone, checked in AD.', s.answered === s.total && !left.length), b3 = el('div', null, 'lexp');
    if (!locked && left.length) { if (!def.readOnly) b3.append(btn('Remove ' + (left.length > 100 ? 'the first 100' : left.length), 'btn danger', function () { if (!hasDomains(s.domain)) { note('wsay', 'This review is for ' + s.domain + '. Connect to it under Domains first.', true); return; } plan(left.slice(0, 100).map(function (i) { return { Action: 'Remove', Name: i.Name, DN: i.DN, Group: i.Group, GroupDN: i.GroupDN }; }), check, function (t) { note('wsay', t, true); }); })); b3.append(btn('Check again', 'btn', check)); three.append(b3); }
    var four = step('Sign it off', locked ? 'Signed off by ' + s.signed.By + ' on ' + day(s.signed.On) + '.' + (s.signed.Note ? ' ' + s.signed.Note : '') : 'Locks the review and saves an evidence file.', locked);
    if (locked) four.append(btn('Open the folder', 'btn', function () { call('openreview', { id: rev.id }).catch(function (e) { note('wsay', e.message, true); }); }));
    else {
      var clean = s.answered === s.total && !left.length, why = el('input'); why.maxLength = 500; why.placeholder = clean ? 'Note (optional)' : 'Why sign off with things open?'; why.setAttribute('aria-label', why.placeholder);
      four.append(why, btn('Sign off', 'btn' + (clean ? ' pri' : ''), async function () { if (!clean && !why.value.trim()) { why.focus(); note('wsay', 'Some items are still open. Finish them, or say why you are signing off anyway.', true); return; } if (!hasDomains(s.domain)) { note('wsay', 'Connect to ' + s.domain + ' first, so removals can be checked.', true); return; } try { await call('signreview', { id: rev.id, note: why.value }); await openReview(rev.id, 'Signed off. The evidence file is in the review folder.'); } catch (e) { note('wsay', e.message, true); } }));
    }
    $('wbar').hidden = locked; drawItems();
  }
  async function check() { try { await call('checkremovals', { id: rev.id }); await openReview(rev.id); } catch (e) { note('wsay', e.message, true); } }
  function revShown() { var q = $('wsearch').value.trim().toLowerCase(), w = $('wwho').value, lv = $('wlevel').value, st = $('wstate').value; return rev.items.filter(function (i) { return (!lv || i.Level === lv) && (!w || i.Reviewer === w) && (!st || (st === 'open' ? !i.Decision : i.Decision === st)) && (!q || [i.Name, i.Account, i.Group, i.Reviewer, i.Why].join(' ').toLowerCase().indexOf(q) >= 0); }); }
  function drawItems() {
    var rows = revShown(), body = $('wi').tBodies[0], locked = !!rev.sum.signed; body.textContent = '';
    rows.slice(0, rlimit).forEach(function (i) {
      var tr = el('tr'), c = el('input'); c.type = 'checkbox'; c.disabled = locked || !!i.Removed; c.checked = rsel.has(i.Id); c.setAttribute('aria-label', 'Select ' + i.Name + ' in ' + i.Group); tr.className = c.checked ? 'sel' : '';
      c.addEventListener('change', function () { if (c.checked) rsel.add(i.Id); else rsel.delete(i.Id); tr.className = c.checked ? 'sel' : ''; revBar(); });
      body.append(add(tr, add(el('td'), c), add(el('td'), el('span', i.Level, 'tag ' + i.Level)), add(el('td', i.Name), el('span', i.Why || i.Kind, 'subt')), el('td', i.Group), add(el('td', i.Reviewer), i.Note ? el('span', i.Note, 'subt') : null), add(el('td'), i.Decision ? el('span', i.Removed ? 'Removed' : i.Decision, 'tag ' + (i.Decision === 'Keep' ? 'OK' : i.Removed ? 'Info' : 'High')) : document.createTextNode('No answer yet'), i.Decision ? el('span', [i.Comment, i.DecidedBy].filter(Boolean).join('. '), 'subt') : null)));
    });
    if (!rows.length) { var e = el('td', 'Nothing matches.', 'empty'); e.colSpan = 6; body.append(add(el('tr'), e)); }
    $('wmore').hidden = rows.length <= rlimit; $('wcount').textContent = count(rows.length, 'entry', 'entries'); $('wall').disabled = locked; $('wall').checked = rows.length > 0 && rows.every(function (i) { return i.Removed || rsel.has(i.Id); }); revBar();
  }
  function revBar() { var n = rsel.size; $('wsel').textContent = n ? n + ' selected' : 'Select people to answer for a reviewer'; $('wkeep').disabled = $('wrem').disabled = $('whand').disabled = !n; if (!n) $('whandbox').hidden = true; }
  async function decide(d) { try { await call('decide', { id: rev.id, items: Array.from(rsel), decision: d, comment: $('wcom').value }); $('wcom').value = ''; var y = window.scrollY; await openReview(rev.id); window.scrollTo(0, y); } catch (e) { note('wsay', e.message, true); } }
  $('wkeep').addEventListener('click', function () { decide('Keep'); }); $('wrem').addEventListener('click', function () { decide('Remove'); });
  $('whand').addEventListener('click', function () { $('whandbox').hidden = !$('whandbox').hidden; if (!$('whandbox').hidden) $('whsearch').focus(); });
  combo('whsearch', 'whhits', function () { return ['user']; }, async function (h) { try { var m = (await call('handover', { id: rev.id, items: Array.from(rsel), to: h.DN })).message, id = rev.id; rev = null; await openReview(id, m); } catch (e) { note('wsay', e.message, true); } });
  $('wduego').addEventListener('click', async function () { try { await call('duedate', { id: rev.id, due: $('wduenew').value }); await openReview(rev.id, 'Due date changed. Tell the reviewers, because the files they have still show the old date.'); } catch (e) { note('wsay', e.message, true); } });
  $('wall').addEventListener('change', function () { var on = this.checked; revShown().forEach(function (i) { if (i.Removed) return; if (on) rsel.add(i.Id); else rsel.delete(i.Id); }); drawItems(); });
  ['wsearch', 'wwho', 'wlevel', 'wstate'].forEach(function (id) { $(id).addEventListener('input', function () { rlimit = 200; drawItems(); }); }); $('wmore').addEventListener('click', function () { rlimit += 500; drawItems(); });
  $('wfile').addEventListener('change', async function () {
    var files = Array.from(this.files), said = [], bad = false; this.value = '';
    for (var i = 0; i < files.length; i++) { try { said.push((await call('takeanswers', { id: rev.id, name: files[i].name, data: await base64(files[i]) })).message); } catch (e) { bad = true; said.push(files[i].name + ': ' + e.message); } }
    await openReview(rev.id); note('wsay', said.join('\n'), bad);
  });

  // Fix access
  var fix = null, chosenRows = new Set(), fstate = { level: '', limit: 200 };
  var canFix = function (t) { return t !== 'GroupHealth' && t !== 'Domain'; };
  var perAccount = function () { return ['Service', 'Inactive', 'Disabled', 'Leaver'].indexOf(fix.type) >= 0; };
  async function openFix(id) {
    try { fix = await call('members', { id: id }); } catch (e) { show('saved'); return; }
    fix.members = list(fix.members); chosenRows.clear(); fstate = { level: '', limit: 200 }; $('xsearch').value = '';
    var order = ['High', 'Review', 'Info', 'OK']; fix.members.sort(function (a, b) { return order.indexOf(a.Level) - order.indexOf(b.Level) || a.Name.localeCompare(b.Name); });
    $('xkind').textContent = ''; $('xkind').append(new Option('Every type', '')); Array.from(new Set(fix.members.map(function (m) { return m.Kind; }))).sort().forEach(function (k) { $('xkind').append(new Option(k, k)); });
    $('xcol').textContent = perAccount() ? 'Groups' : 'Directly in'; $('fixnone').hidden = true; $('fixbody').hidden = false; fail('xerr');
    fixTab('audit'); show('fix');
    if (!hasDomains(fix.domain)) fail('xerr', 'This audit is from ' + fix.domain + '. Connect to it under Domains before changing anything.');
    drawFix();
  }
  $('fixgo').addEventListener('click', function () { show('saved'); });
  ['', 'High', 'Review', 'Info', 'OK'].forEach(function (l) { var b = btn(l || 'All', '', function () { fstate.level = l; fstate.limit = 200; drawFix(); }); b.dataset.level = l; $('xlevel').append(b); });
  function shown() {
    var q = $('xsearch').value.trim().toLowerCase(), k = $('xkind').value;
    return fix.members.filter(function (m) { return (!fstate.level || m.Level === fstate.level) && (!k || m.Kind === k) && (!q || [m.Name, m.Account, m.Group, m.Why, m.Kind].join(' ').toLowerCase().indexOf(q) >= 0); });
  }
  function drawFix() {
    var rows = shown(), body = $('xt').tBodies[0]; body.textContent = '';
    document.querySelectorAll('#xlevel button').forEach(function (b) { b.setAttribute('aria-pressed', String(b.dataset.level === fstate.level)); });
    rows.slice(0, fstate.limit).forEach(function (m) {
      var tr = el('tr'), c = el('input'), on = chosenRows.has(m); c.type = 'checkbox'; c.checked = on; c.setAttribute('aria-label', 'Select ' + m.Name + (m.Group ? ' in ' + m.Group : '')); tr.className = on ? 'sel' : '';
      tr.addEventListener('click', function (e) { if (e.target !== c) c.checked = !c.checked; if (c.checked) chosenRows.add(m); else chosenRows.delete(m); tr.className = c.checked ? 'sel' : ''; drawBar(); });
      var where = perAccount() ? el('td', m.GroupCount) : el('td', m.Group); if (!perAccount() && fix.type !== 'User' && m.Audited !== m.Group) where.append(el('span', 'gives access to ' + m.Audited, 'subt'));
      body.append(add(tr, add(el('td'), c), add(el('td'), el('span', m.Level, 'tag ' + m.Level)), add(el('td', m.Name), el('span', [m.Account !== m.Name ? m.Account : '', m.Kind].filter(Boolean).join(', '), 'subt')), where, el('td', m.Why || (m.Kind === 'Group' ? 'Nested group' : 'Nothing flagged'))));
    });
    if (!rows.length) { var c = el('td', 'Nothing matches. Clear the search or choose another level.', 'empty'); c.colSpan = 5; body.append(add(el('tr'), c)); }
    $('xmore').hidden = rows.length <= fstate.limit; $('xcount').textContent = count(rows.length, 'entry', 'entries'); $('xall').checked = rows.length > 0 && rows.every(function (m) { return chosenRows.has(m); }); drawBar();
  }
  function drawBar() {
    var n = chosenRows.size, box = $('xbtns'), some = Array.from(chosenRows), accounts = some.filter(function (m) { return m.Kind !== 'Group' && m.Kind !== 'External' && m.Kind !== 'Contact'; });
    $('xsel').textContent = n ? n + ' selected' : 'Select one or more to change'; box.textContent = '';
    function act(text, cls, items, action) { var b = btn(text, cls, function () { plan(items.map(function (m) { return { Action: action, Name: m.Name, DN: m.DN, Group: m.Group, GroupDN: m.GroupDN }; })); }); b.disabled = !items.length; box.append(b); }
    act('Disable account', 'btn', accounts, 'Disable');
    if (perAccount()) act('Remove from all groups', 'btn danger', some, 'RemoveAll'); else act('Remove from group', 'btn danger', some, 'Remove');
  }
  $('xall').addEventListener('change', function () { var on = this.checked; shown().forEach(function (m) { if (on) chosenRows.add(m); else chosenRows.delete(m); }); drawFix(); });
  $('xsearch').addEventListener('input', function () { fstate.limit = 200; drawFix(); }); $('xkind').addEventListener('input', function () { fstate.limit = 200; drawFix(); });
  $('xmore').addEventListener('click', function () { fstate.limit += 500; drawFix(); });

  function fixTab(t) { $('xtabs').querySelectorAll('button').forEach(function (b) { b.setAttribute('aria-selected', String(b.dataset.tab === t)); }); $('fixone').hidden = t !== 'one'; $('fixaudit').hidden = t !== 'audit'; }
  $('xtabs').addEventListener('click', function (e) { if (e.target.dataset.tab) { fixTab(e.target.dataset.tab); $('subtitle').textContent = e.target.dataset.tab === 'audit' && fix ? fix.title + ', read ' + fix.started : TITLES.fix[1]; } });

  // One user or group: its access and its details, straight from AD
  var one = null, okind = 'user', osel = new Set(), oadding = [], ovals = {};
  var FIELDS = { user: [['Title', 'Job title'], ['Department', 'Department'], ['Manager', 'Manager'], ['Description', 'Description']], group: [['Description', 'What it gives access to'], ['Owner', 'Owner']] };
  function oKind(k) { okind = k; $('okind').querySelectorAll('button').forEach(function (b) { b.setAttribute('aria-pressed', String(b.dataset.kind === k)); }); $('osearch').placeholder = k === 'user' ? 'Name, account, email or employee ID' : 'Part of the group name'; }
  oKind('user'); $('okind').addEventListener('click', function (e) { if (e.target.dataset.kind) { oKind(e.target.dataset.kind); $('osearch').focus(); } });
  combo('osearch', 'ohits', function () { return [okind]; }, function (h) { openOne(h.DN); });
  async function openOne(dn, message) {
    var had = one && one.dn === dn; try { one = await call('object', { dn: dn }); } catch (e) { note('omsg', e.message, true); return; }
    one.links = list(one.links); one.canSet = list(one.canSet); osel.clear(); oadding.length = 0; if (!had) $('ofilter').value = ''; note('omsg', message || ''); $('ocard').hidden = false; drawOneCard();
  }
  var reopen = function () { openOne(one.dn, $('dp').textContent); }, tellOne = function (t) { note('omsg', t, true); };
  function drawOneCard() {
    var g = one.kind === 'group'; $('oname').textContent = one.name;
    $('oinfo').textContent = g ? 'Group with ' + count(one.total, 'direct member') + (one.ownerName ? ', owned by ' + one.ownerName : ', no owner recorded') : [one.service ? 'Service account' : 'User account', one.lastLogon ? 'last sign-in ' + one.lastLogon : one.status === 'Unknown' ? 'last sign-in hidden from you' : 'never signed in'].join(', ');
    $('oacts').textContent = ''; if (!g) { $('oacts').append(el('span', one.status, 'tag big ' + (one.status === 'Enabled' ? 'OK' : one.status === 'Disabled' ? 'High' : 'Info'))); if (one.status !== 'Unknown') $('oacts').append(btn(one.status === 'Enabled' ? 'Disable account' : 'Enable account', 'btn', function () { plan([{ Action: one.status === 'Enabled' ? 'Disable' : 'Enable', Name: one.name, DN: one.dn }], reopen, tellOne); })); }
    $('olinkh').textContent = (g ? 'Members' : 'Groups they are in') + ' (' + one.total + ')'; $('oaddl').textContent = $('oadd').placeholder = g ? 'Add a user or group to this group' : 'Add this person to a group';
    drawAdding(); drawLinks(); drawFields();
  }
  function drawAdding() { pills('oaddchips', oadding, drawAdding); $('oaddgo').disabled = !oadding.length; $('oaddgo').textContent = oadding.length > 1 ? 'Add ' + oadding.length : 'Add'; }
  combo('oadd', 'oaddhits', function () { return one && one.kind === 'group' ? ['user', 'group'] : ['group']; }, function (h) { oadding.push(h); drawAdding(); $('oadd').focus(); }, function (dn) { return dn === one.dn || oadding.concat(one.links).some(function (x) { return x.DN === dn; }); });
  $('oaddgo').addEventListener('click', function () { var g = one.kind === 'group'; plan(oadding.map(function (x) { return g ? { Action: 'Join', Name: x.Name, DN: x.DN, Group: one.name, GroupDN: one.dn } : { Action: 'Join', Name: one.name, DN: one.dn, Group: x.Name, GroupDN: x.DN }; }), reopen, tellOne); });
  function links() { var q = $('ofilter').value.trim().toLowerCase(); return one.links.filter(function (x) { return !q || (x.Name + ' ' + x.Note).toLowerCase().indexOf(q) >= 0; }); }
  function drawLinks() {
    var rows = links(), body = $('ot').tBodies[0]; body.textContent = '';
    rows.forEach(function (x) { var c = el('input'), tr = el('tr', null, osel.has(x.DN) ? 'sel' : ''); c.type = 'checkbox'; c.checked = osel.has(x.DN); c.setAttribute('aria-label', 'Select ' + x.Name); c.addEventListener('change', function () { if (c.checked) osel.add(x.DN); else osel.delete(x.DN); tr.className = c.checked ? 'sel' : ''; barOne(); }); body.append(add(tr, add(el('td'), c), add(el('td', x.Name), x.Note ? el('span', x.Note, 'subt') : null), add(el('td'), x.Status && x.Status !== 'Enabled' ? el('span', x.Status, 'tag ' + (x.Status === 'Disabled' ? 'High' : 'Info')) : null))); });
    if (!rows.length) { var e = el('td', one.links.length ? 'Nothing matches.' : one.kind === 'group' ? 'This group is empty.' : 'Not in any group directly.', 'empty'); e.colSpan = 3; body.append(add(el('tr'), e)); }
    $('oall').checked = rows.length > 0 && rows.every(function (x) { return osel.has(x.DN); }); barOne();
  }
  function barOne() { $('osel').textContent = osel.size ? osel.size + ' selected' : one.total > one.links.length ? 'First ' + one.links.length + ' shown' : ''; $('oremove').disabled = !osel.size; $('oremove').textContent = one.kind === 'group' ? 'Remove from this group' : 'Take out of these groups'; }
  $('oall').addEventListener('change', function () { var on = this.checked; links().forEach(function (x) { if (on) osel.add(x.DN); else osel.delete(x.DN); }); drawLinks(); }); $('ofilter').addEventListener('input', drawLinks);
  $('oremove').addEventListener('click', function () { var g = one.kind === 'group'; plan(one.links.filter(function (x) { return osel.has(x.DN); }).map(function (x) { return g ? { Action: 'Remove', Name: x.Name, DN: x.DN, Group: one.name, GroupDN: one.dn } : { Action: 'Remove', Name: one.name, DN: one.dn, Group: x.Name, GroupDN: x.DN }; }), reopen, tellOne); });
  function drawFields() {
    ovals = Object.assign({}, one.values); $('ofields').textContent = ''; var none = true;
    FIELDS[one.kind].forEach(function (f) {
      var id = 'of-' + f[0], can = one.canSet.indexOf(f[0]) >= 0, person = f[0] === 'Manager' || f[0] === 'Owner', box = el('div', null, 'field'), l = el('label', f[1]); l.htmlFor = id; if (can) none = false; box.append(l);
      var i = el('input'); i.id = id; i.disabled = !can; i.maxLength = 1024;
      if (!person) { i.value = one.values[f[0]] || ''; i.addEventListener('input', function () { ovals[f[0]] = i.value; barFields(); }); box.append(i); }
      else {
        var now = add(el('p', null, 'person')), draw = function (name) { now.textContent = ''; add(now, el('b', name || 'Nobody recorded'), name && can ? btn('Clear', 'link', function () { ovals[f[0]] = ''; draw(''); barFields(); }) : null); }, wrap = el('div', null, 'combo'), ul = el('ul', null, 'hits'); draw(f[0] === 'Manager' ? one.managerName : one.ownerName);
        ul.id = id + '-hits'; ul.hidden = true; ul.setAttribute('role', 'listbox'); i.placeholder = 'Type a name to change it'; i.setAttribute('role', 'combobox'); i.setAttribute('aria-expanded', 'false'); i.setAttribute('aria-controls', ul.id); add(box, now, add(wrap, i, ul)); $('ofields').append(box);
        combo(id, ul.id, function () { return ['user']; }, function (h) { ovals[f[0]] = h.DN; draw(h.Name); barFields(); }, function (dn) { return dn === one.dn; }); return;
      }
      $('ofields').append(box);
    });
    $('onote').textContent = none ? 'You do not have permission to change these details.' : ''; barFields();
  }
  function edits() { return FIELDS[one.kind].map(function (f) { return f[0]; }).filter(function (k) { return String(ovals[k] || '').trim() !== String(one.values[k] || ''); }); }
  function barFields() { var n = edits().length; $('osave').disabled = !n; $('oreset').disabled = !n; }
  $('oreset').addEventListener('click', drawFields);
  $('oform').addEventListener('submit', function (e) { e.preventDefault(); plan(edits().map(function (k) { return { Action: 'Set', Name: one.name, DN: one.dn, Field: k, Value: String(ovals[k] || '').trim() }; }), reopen, tellOne); });

  // Every change goes through this dialog: check, confirm, apply, results.
  var ready = null, after = null, STATES = { Ready: ['Ready', 'Done'], NoRights: ['No permission', 'High'], Blocked: ['Not possible', 'High'], Skip: ['Nothing to do', 'Plain'] };
  var VERB = { Remove: function (p) { return 'Remove ' + p.Name + ' from ' + p.Group; }, Add: function (p) { return 'Put ' + p.Name + ' back in ' + p.Group; }, Disable: function (p) { return 'Disable ' + p.Name; }, Enable: function (p) { return 'Enable ' + p.Name; }, Join: function (p) { return 'Add ' + p.Name + ' to ' + p.Group; }, Set: function (p) { return 'Change the ' + p.Label + ' of ' + p.Name + ' from ' + (p.OldName || 'nothing') + ' to ' + (p.ValueName || 'nothing'); } };
  async function plan(items, done, tell) {
    fail('xerr'); after = done || null; var p;
    try { p = await call('plan', { items: items }); } catch (e) { if (tell) tell(e.message); else if (done) say2(e.message, true); else fail('xerr', e.message); return; }
    var all = list(p.items), n = all.filter(function (i) { return i.State === 'Ready'; }).length, denied = all.filter(function (i) { return i.State === 'NoRights'; }).length;
    ready = n ? p.id : null; $('dl').textContent = '';
    all.forEach(function (i) { var s = STATES[i.State]; $('dl').append(add(el('li'), add(el('div'), el('b', VERB[i.Action](i)), i.Message ? el('span', i.Message) : null, i.Warning ? el('span', i.Warning, 'warn') : null), el('span', s[0], 'tag ' + s[1]))); });
    $('dh').textContent = n ? 'Check before you change' : denied ? 'You do not have permission for this' : 'Nothing to change';
    $('dp').textContent = n ? (n === all.length ? count(n, 'change') + ' will be made as ' + p.user + '.' : n + ' of ' + count(all.length, 'change') + ' can be made as ' + p.user + '. The rest will be left alone.') : denied ? 'Nothing was changed. You are signed in as ' + p.user + ', which is not allowed to do this in Active Directory. Ask the people named below, or start the tool with an account that has the rights.' : 'Nothing was changed.';
    $('dform').hidden = !n; $('dreason').value = ''; $('dok').checked = false; $('dgo').hidden = !n; $('dgo').textContent = 'Make ' + count(n, 'change'); $('dcancel').textContent = n ? 'Cancel' : 'Close'; fail('derr'); allow(); $('dlg').showModal();
  }
  function allow() { $('dgo').disabled = !ready || !$('dok').checked || !$('dreason').value.trim(); }
  $('dok').addEventListener('change', allow); $('dreason').addEventListener('input', allow);
  $('dcancel').addEventListener('click', function () { $('dlg').close(); });
  $('dgo').addEventListener('click', async function () {
    var id = ready; ready = null; $('dgo').disabled = true; $('dgo').textContent = 'Working'; $('dcancel').disabled = true; var r;
    try { r = list((await call('apply', { id: id, reason: $('dreason').value, outputPath: $('output').value })).results); }
    catch (e) { fail('derr', e.message + ' Check History to see what was done.'); $('dcancel').disabled = false; $('dgo').hidden = true; $('dcancel').textContent = 'Close'; return; }
    var ok = r.filter(function (x) { return x.Result === 'Done'; }).length; $('dl').textContent = '';
    r.forEach(function (x) { $('dl').append(add(el('li'), add(el('div'), el('b', VERB[x.Action](x)), x.Message ? el('span', x.Message) : null), el('span', x.Result, 'tag ' + (x.Result === 'Done' ? 'Done' : 'High')))); });
    $('dh').textContent = ok === r.length ? 'Done' : 'Finished with problems'; $('dp').textContent = ok + ' of ' + count(r.length, 'change') + ' made and confirmed in Active Directory. You can put them back from History.';
    $('dform').hidden = true; $('dgo').hidden = true; $('dcancel').disabled = false; $('dcancel').textContent = 'Close';
    if (after) { after(); return; }
    // Take finished rows off the list, so it shows what is left.
    r.filter(function (x) { return x.Result === 'Done' && x.Action === 'Remove' && !perAccount(); }).forEach(function (x) { fix.members = fix.members.filter(function (m) { return !(m.GroupDN === x.GroupDN && m.DN === x.DN); }); });
    chosenRows.clear(); drawFix();
  });

  // History
  var past = [];
  function say2(text, bad) { $('hmsg').textContent = text; $('hmsg').className = 'note' + (bad ? ' bad' : ''); $('hmsg').hidden = !text; }
  async function loadHistory() {
    var h; try { h = await call('history', { outputPath: $('output').value }); } catch (e) { say2(e.message, true); past = []; drawHistory(); return; }
    past = list(h.records); say2(h.intact ? '' : 'Part of this history was edited or removed outside the tool. Do not rely on it as evidence.', true);
    $('hstate').textContent = past.length && h.intact ? 'No gaps or edits found' : ''; drawHistory();
  }
  function drawHistory() {
    var q = $('hsearch').value.trim().toLowerCase(), t = $('htype').value, body = $('ht').tBodies[0]; body.textContent = '';
    var some = past.filter(function (r) { var d = r.Detail || {}; return r.Type !== 'Change started' && (!t || r.Type === t) && (!q || [r.User, r.Summary, r.Result, d.Reason, d.Message, d.Kind].join(' ').toLowerCase().indexOf(q) >= 0); });
    some.forEach(function (r) {
      var d = r.Detail || {}, back = el('td'), undo = r.Type === 'Change' && r.Result === 'Done' && { Remove: 'Add', Disable: 'Enable', Join: 'Remove', Enable: 'Disable', Set: 'Set' }[d.Action];
      if (undo && !def.readOnly) back.append(btn('Put back', 'btn', function () {
        if (!hasDomains(r.Domain)) { say2('This change was made in ' + r.Domain + '. Connect to it under Domains first.', true); return; }
        plan([{ Action: undo, Name: d.Name, DN: d.DN, Group: d.Group, GroupDN: d.GroupDN, Field: d.Field, Value: d.Old }], loadHistory);
      }));
      add(body, add(el('tr'), add(el('td', r.Time), el('span', r.Domain + (r.Demo ? ' (demo)' : ''), 'subt')), add(el('td', r.User), el('span', r.Computer, 'subt')), add(el('td', r.Summary), el('span', d.Message || (r.Type === 'Audit' ? count(d.Accounts, 'result') + ', ' + d.High + ' high' : r.Type === 'Review' && d.NotRemoved ? d.NotRemoved + ' not removed' : ''), 'subt')), el('td', d.Reason || ''),
        add(el('td'), el('span', r.Result, 'tag ' + (r.Result === 'Done' || r.Result === 'Complete' ? 'Done' : 'High'))), back));
    });
    if (!some.length) { var c = el('td', past.length ? 'Nothing matches.' : 'Nothing here yet. Audits and changes will show up as you make them.', 'empty'); c.colSpan = 6; body.append(add(el('tr'), c)); }
  }
  $('hsearch').addEventListener('input', drawHistory); $('htype').addEventListener('input', drawHistory);
  $('hexport').addEventListener('click', async function () { try { say2('Saved as ' + (await call('exporthistory', { outputPath: $('output').value })).file); } catch (e) { say2(e.message, true); } });

  // Look up
  var look = { kind: 'user', picked: { user: [], group: [] }, data: null, tab: 0, sel: new Set(), limit: 200, sort: null };
  (function () {
    var hits = [], at = -1, timer, asked = 0, box = $('lsearch');
    var picked = function () { return look.picked[look.kind]; };
    function chips() {
      $('lchips').textContent = '';
      picked().forEach(function (p) { var b = btn(p.Name + (p.found ? '' : ' (not found)'), 'pick' + (p.found ? '' : ' bad'), function () { picked().splice(picked().indexOf(p), 1); chips(); }); b.title = 'Take off the list'; b.setAttribute('aria-label', 'Take ' + p.Name + ' off the list'); $('lchips').append(b); });
      if (picked().length > 1) $('lchips').append(btn('Clear all', 'link', function () { picked().length = 0; chips(); }));
      box.placeholder = look.kind === 'user' ? 'Name, account, email or employee ID' : 'Type a group name, or paste a list of groups';
      $('lgo').disabled = !picked().some(function (p) { return p.found; });
    }
    function setKind(k) { look.kind = k; $('lkind').querySelectorAll('button').forEach(function (b) { b.setAttribute('aria-pressed', String(b.dataset.kind === k)); }); shut(); fail('lerr'); chips(); }
    async function addAll(names) {
      names = names.map(function (n) { return n.trim().replace(/^"|"$/g, ''); }).filter(function (n) { return n && n[0] !== '#'; }); if (!names.length) return;
      if (!conn) { fail('lerr', 'Connect to a domain first.'); return; }
      var target = picked(); fail('lerr');
      try { list((await call('resolve', { names: names, kind: look.kind })).found).forEach(function (p) { if (!target.some(function (o) { return p.found ? o.DN === p.DN : o.Name === p.Name; })) target.push(p); }); } catch (e) { fail('lerr', e.message); }
      chips();
    }
    function shut() { hits = []; at = -1; $('lhits').hidden = true; box.setAttribute('aria-expanded', 'false'); box.removeAttribute('aria-activedescendant'); }
    function markHit() { Array.from($('lhits').children).forEach(function (li, i) { li.setAttribute('aria-selected', String(i === at)); if (i === at) { li.scrollIntoView({ block: 'nearest' }); box.setAttribute('aria-activedescendant', li.id); } }); }
    function take(name) { shut(); asked++; box.value = ''; box.focus(); return addAll([name]); }
    async function search() {
      var text = box.value.trim(), mine = ++asked, found; if (text.length < 2 || !conn) { shut(); return; }
      try { found = list((await call('search', { text: text, kind: look.kind })).found); } catch (e) { return; }
      if (mine !== asked) return;
      hits = found.filter(function (h) { return !picked().some(function (p) { return p.DN === h.DN; }); }); at = best(hits, text); $('lhits').textContent = '';
      hits.forEach(function (h, i) { var li = add(el('li', h.Name), h.Description ? el('span', h.Description) : null); li.id = 'lhit' + i; li.setAttribute('role', 'option'); li.addEventListener('mousedown', function (e) { e.preventDefault(); take(h.DN); }); $('lhits').append(li); });
      if (!hits.length) $('lhits').append(el('li', found.length ? 'Already added.' : 'Nothing matches.', 'none'));
      $('lhits').hidden = false; box.setAttribute('aria-expanded', 'true'); markHit();
    }
    box.addEventListener('input', function () { at = -1; asked++; clearTimeout(timer); timer = setTimeout(search, 220); }); box.addEventListener('blur', shut);
    box.addEventListener('paste', function (e) { var t = e.clipboardData.getData('text'); if (/[\r\n;]/.test(t.trim())) { e.preventDefault(); shut(); addAll(t.split(/[\r\n;]+/)); } });
    box.addEventListener('keydown', async function (e) {
      if ((e.key === 'ArrowDown' || e.key === 'ArrowUp') && hits.length) { e.preventDefault(); at = (at + (e.key === 'ArrowDown' ? 1 : at < 0 ? 0 : -1) + hits.length) % hits.length; markHit(); }
      else if (e.key === 'Escape') shut();
      else if (e.key === 'Enter') { e.preventDefault(); clearTimeout(timer); if (at >= 0) take(hits[at].DN); else if (box.value.trim()) take(box.value); else run(); }
    });
    $('lkind').addEventListener('click', function (e) { if (e.target.dataset.kind) setKind(e.target.dataset.kind); });
    $('lfile').addEventListener('click', function () { $('lfileinput').click(); });
    $('lfileinput').addEventListener('change', async function () { try { await addAll(await readNames(this, look.kind)); } catch (e) { fail('lerr', e.message); } });
    $('ltemplate').addEventListener('click', function () { nameTemplate(look.kind); });

    async function run() {
      var names = picked().filter(function (p) { return p.found; }).map(function (p) { return p.DN; }); if (!names.length) return;
      fail('lerr'); $('lgo').disabled = true; $('lbusy').hidden = false; $('lbusy').textContent = 'Reading';
      try {
        await call('lookup', { kind: look.kind, names: names, extra: $('lextra').value.split(/[,;\s]+/).filter(Boolean), prefixes: $('prefixes').value.split(',') });
        for (;;) {
          var s = await call('status');
          if (s.state === 'running') { $('lbusy').textContent = 'Reading ' + s.status.replace(/^CN=((?:\\.|[^,])+),.*$/, '$1').replace(/\\/g, ''); await new Promise(function (r) { setTimeout(r, 400); }); continue; }
          if (s.state === 'failed') throw new Error(s.message);
          if (s.state === 'done' && s.lookup) { look.data = s.lookup; look.tab = 0; begin(); $('lout').hidden = false; }
          break;
        }
      } catch (e) { fail('lerr', e.message); }
      $('lbusy').hidden = true; chips();
    }
    $('lgo').addEventListener('click', run);

    // Results
    var set = function () { return list(look.data.sets)[look.tab]; };
    function note(text, open) { $('lmsg').textContent = text || ''; $('lmsg').hidden = !text; if (open) add($('lmsg'), ' ', btn('Open it', 'link', function () { call('openexport').catch(function (e) { note(e.message); }); })); }
    function begin() {
      look.data.sets = list(look.data.sets); look.data.sets.forEach(function (s) { s.rows = list(s.rows); s.columns = list(s.columns); s.rows.forEach(function (r, i) { r._i = i; }); });
      $('lprob').textContent = ''; list(look.data.problems).forEach(function (p) { $('lprob').append(el('li', p)); });
      $('ltabs').textContent = ''; look.data.sets.forEach(function (s, i) { var b = btn(s.label + ' (' + s.rows.length + ')', '', function () { look.tab = i; start(); }); b.setAttribute('role', 'tab'); $('ltabs').append(b); }); start();
    }
    function start() {
      look.sel.clear(); look.limit = 200; look.sort = null; $('lfilter').value = ''; note('');
      Array.from($('ltabs').children).forEach(function (b, i) { b.setAttribute('aria-selected', String(i === look.tab)); });
      $('lcolbox').textContent = '';
      set().columns.forEach(function (c) { var i = el('input'); i.type = 'checkbox'; i.checked = c.on; i.addEventListener('change', function () { c.on = i.checked; draw(); }); $('lcolbox').append(add(el('label'), i, el('span', c.label))); });
      draw();
    }
    function shown() {
      var q = $('lfilter').value.trim().toLowerCase(), s = set(), cols = s.columns;
      var rows = s.rows.filter(function (r) { return !q || cols.some(function (c) { return String(r[c.id] === null || r[c.id] === undefined ? '' : r[c.id]).toLowerCase().indexOf(q) >= 0; }); });
      if (look.sort) { var k = look.sort.id, d = look.sort.dir; rows = rows.slice().sort(function (a, b) { return d * String(a[k] === null ? '' : a[k]).localeCompare(String(b[k] === null ? '' : b[k]), undefined, { numeric: true }); }); }
      return rows;
    }
    // Ticked rows if there are any, otherwise everything in view.
    var chosen = function () { var rows = shown(); return look.sel.size ? rows.filter(function (r) { return look.sel.has(r._i); }) : rows; };
    function draw() {
      var s = set(), cols = s.columns.filter(function (c) { return c.on; }), rows = shown(), head = $('lt').tHead.rows[0], body = $('lt').tBodies[0]; head.textContent = ''; body.textContent = '';
      var all = el('input'); all.type = 'checkbox'; all.setAttribute('aria-label', 'Select all shown'); all.checked = rows.length > 0 && rows.every(function (r) { return look.sel.has(r._i); });
      all.addEventListener('change', function () { rows.forEach(function (r) { if (all.checked) look.sel.add(r._i); else look.sel.delete(r._i); }); draw(); }); head.append(add(el('th'), all));
      cols.forEach(function (c) { var on = look.sort && look.sort.id === c.id, th = el('th'); th.setAttribute('aria-sort', on ? (look.sort.dir > 0 ? 'ascending' : 'descending') : 'none'); th.append(btn(c.label + (on ? (look.sort.dir > 0 ? ' \u25B2' : ' \u25BC') : ''), 'sort', function () { look.sort = { id: c.id, dir: on ? -look.sort.dir : 1 }; draw(); })); head.append(th); });
      rows.slice(0, look.limit).forEach(function (r) {
        var tr = el('tr'), c = el('input'); c.type = 'checkbox'; c.checked = look.sel.has(r._i); c.setAttribute('aria-label', 'Select ' + (r.Name || r.Group)); tr.className = c.checked ? 'sel' : '';
        c.addEventListener('change', function () { if (c.checked) look.sel.add(r._i); else look.sel.delete(r._i); tr.className = c.checked ? 'sel' : ''; foot(); }); tr.append(add(el('td'), c));
        cols.forEach(function (k) { tr.append(k.id === 'Status' && r.Status ? add(el('td'), el('span', r.Status, 'tag ' + (r.Status === 'Enabled' ? 'OK' : r.Status === 'Disabled' ? 'High' : 'Info'))) : el('td', r[k.id], ['Description', 'Path', 'Team', 'Services'].indexOf(k.id) >= 0 && String(r[k.id] || '').length > 34 ? 'long' : '')); }); body.append(tr);
      });
      if (!rows.length) { var e = el('td', s.rows.length ? 'Nothing matches that search.' : 'Nothing here for these names.', 'empty'); e.colSpan = cols.length + 1; body.append(add(el('tr'), e)); }
      $('lmore').hidden = rows.length <= look.limit; foot();
    }
    function foot() {
      var s = set(), has = function (id) { return s.columns.some(function (c) { return c.id === id; }); }, people = has('Account');
      $('lcopya').hidden = !people; $('lcopye').hidden = !has('Email'); $('lnext').hidden = !(people || s.id === 'summary' || s.id === 'nested');
      $('lnext').textContent = s.id === 'groups' ? 'Look up these groups' : people ? 'Look up these people' : 'Look up these groups';
      $('lnext').hidden = $('lnext').hidden || s.id === 'people';
      $('lcount').textContent = count(shown().length, 'row') + (look.sel.size ? ', ' + look.sel.size + ' ticked. Copy and export use the ticked rows.' : '. Copy and export use all of them. Tick rows to use only some.');
    }
    $('lfilter').addEventListener('input', function () { look.limit = 200; draw(); }); $('lmore').addEventListener('click', function () { look.limit += 500; draw(); });
    async function copy(id, word) {
      var v = Array.from(new Set(chosen().map(function (r) { return r[id]; }).filter(Boolean))); if (!v.length) { note('There are no ' + word + ' to copy.'); return; }
      try { await navigator.clipboard.writeText(v.join('; ')); note('Copied ' + v.length + ' ' + word + ', separated by semicolons.'); } catch (e) { note(v.join('; ')); }
    }
    $('lcopya').addEventListener('click', function () { copy('Account', 'accounts'); }); $('lcopye').addEventListener('click', function () { copy('Email', 'emails'); });
    $('lnext').addEventListener('click', async function () {
      var s = set(), groupsNext = $('lnext').textContent.indexOf('groups') > 0, ids = Array.from(new Set(chosen().map(function (r) { return s.id === 'groups' ? r.GroupDN : s.id === 'nested' ? r.NestedGroup : r.DN; }).filter(Boolean)));
      if (ids.length > 500) { note('Tick 500 rows or fewer first.'); return; }
      setKind(groupsNext ? 'group' : 'user'); picked().length = 0; await addAll(ids); run(); window.scrollTo(0, 0);
    });
    async function save(format) {
      // Excel gets every list as its own sheet when nothing is ticked. CSV holds the one on screen.
      var cur = set(), pack = function (s, rows) { return { id: s.id, columns: s.columns.filter(function (c) { return c.on; }).map(function (c) { return c.id; }), rows: rows.map(function (r) { return r._i; }) }; };
      var sets = [pack(cur, chosen())]; if (format === 'xlsx' && !look.sel.size && !$('lfilter').value.trim()) look.data.sets.forEach(function (s) { if (s !== cur && s.rows.length) sets.push(pack(s, s.rows)); });
      try { var f = await call('exportlookup', { sets: sets, format: format, outputPath: $('output').value }); note('Saved as ' + f.file + '.', true); } catch (e) { note(e.message); }
    }
    $('lxlsx').addEventListener('click', function () { save('xlsx'); }); $('lcsv').addEventListener('click', function () { save('csv'); });
    document.addEventListener('click', function (e) { if (!$('lcols').contains(e.target)) $('lcols').open = false; });
    look.reset = function () { look.picked.user.length = look.picked.group.length = 0; look.data = null; $('lout').hidden = true; chips(); };
    chips();
  })();

  function facts() { return [['Signed in as', boot.user], ['Computer', boot.computer], ['Looking at', conn ? conn.domain : 'Not connected'], ['Reading from', conn ? conn.server : ''], ['Your rights', !conn ? '' : conn.hidden ? 'Some account details are hidden from you' : 'You can read account details'], ['Started as administrator', conn && conn.limited ? 'No, although you are one' : ''], ['Changes', def.readOnly ? 'Off, started in read-only mode' : 'On, with your own rights'], [boot.name, 'Version ' + boot.version], ['PowerShell', boot.shell]].filter(function (x) { return x[1]; }); }
  function aboutTab(t) { $('atabs').querySelectorAll('button').forEach(function (b) { b.setAttribute('aria-selected', String(b.dataset.tab === t)); }); ['me', 'help', 'idea'].forEach(function (n) { $('a-' + n).hidden = n !== t; }); if (t === 'idea') drawIdea(); window.scrollTo(0, 0); }
  $('atabs').addEventListener('click', function (e) { if (e.target.dataset.tab) aboutTab(e.target.dataset.tab); });
  $('v-about').addEventListener('click', function (e) { var b = e.target.closest('[data-go]'); if (!b) return; if (b.dataset.kind) document.querySelector('[name=ikind][value=' + b.dataset.kind + ']').checked = true; aboutTab(b.dataset.go); $('ititle').focus(); });

  // Questions
  $('qsearch').addEventListener('input', function () {
    var words = this.value.toLowerCase().split(/\s+/).filter(Boolean), any = false;
    $('qlist').querySelectorAll('.qgroup').forEach(function (g) {
      var some = false; g.querySelectorAll('.faq').forEach(function (q) { var t = q.textContent.toLowerCase(), hit = words.every(function (w) { return t.indexOf(w) >= 0; }); q.hidden = !hit; q.open = hit && words.length > 0; if (hit) some = true; });
      g.hidden = !some; if (some) any = true;
    });
    $('qnone').hidden = any;
  });

  // A suggestion. The tool only writes the message; the person sends it from GitHub or my website.
  var HINTS = { Idea: ['Export the access map as a picture', 'What would you add or change, and when would you use it?'], Problem: ['Look up shows nothing for one group', 'What did you do, what did you expect, and what happened instead?'], Question: ['How are nested groups counted?', 'What are you trying to do?'], Help: ['I can test it in a large domain', 'How would you like to help, and what do you work with?'] };
  function ideaKind() { return document.querySelector('[name=ikind]:checked').value; }
  function idea() { var t = $('ititle').value.trim(), more = $('itext').value.trim(); return boot.name + ', ' + { Idea: 'idea', Problem: 'problem', Question: 'question', Help: 'offer to help' }[ideaKind()] + (t ? ': ' + t : '') + (more ? '\n\n' + more : '') + ($('iver').checked ? '\n\n' + boot.name + ' ' + boot.version + ', PowerShell ' + boot.shell : ''); }
  function drawIdea() { var h = HINTS[ideaKind()]; $('ititle').placeholder = h[0]; $('itext').placeholder = h[1]; $('iview').textContent = idea(); }
  function copyIdea(then) {
    fail('ierr'); $('isay').textContent = ''; if (!$('ititle').value.trim()) { fail('ierr', 'Write one line about it first.'); $('ititle').focus(); return false; }
    navigator.clipboard.writeText(idea()).then(function () { $('isay').textContent = then; }, function () { $('isay').textContent = 'It could not be copied. Select the text under Your message and copy it yourself.'; }); return true;
  }
  $('iform').addEventListener('input', function () { drawIdea(); fail('ierr'); $('isay').textContent = ''; }); $('iform').addEventListener('submit', function (e) { e.preventDefault(); });
  $('icopy').addEventListener('click', function () { copyIdea('Copied.'); });
  $('isend').addEventListener('click', function (e) { if (!copyIdea('Copied. Pick a type on GitHub, then paste it there.')) e.preventDefault(); });
  $('isite').addEventListener('click', function (e) { if (!copyIdea('Copied. Paste it into the contact form on my website and send it.')) e.preventDefault(); });

  function drawFacts() { $('places').textContent = ''; [['On this computer', boot.folder], ['Audits are saved in', $('output').value], ['Source code', 'Open on GitHub: Fyzur/fyzaudit']].forEach(function (x) { add($('places'), el('dt', x[0]), el('dd', x[1])); }); $('facts').textContent = ''; $('asay').textContent = ''; facts().forEach(function (x) { add($('facts'), el('dt', x[0]), el('dd', x[1])); }); }
  $('afolder').addEventListener('click', function () { call('openaudits', { outputPath: $('output').value }).catch(function (e) { $('asay').textContent = e.message; }); });
  $('acopy').addEventListener('click', async function () { var t = facts().map(function (x) { return x[0] + ': ' + x[1]; }).join('\n'); try { await navigator.clipboard.writeText(t); $('asay').textContent = 'Copied. It holds names and versions, no passwords.'; } catch (e) { $('asay').textContent = t; } });

  // The choice is kept for next time where the browser allows it.
  function theme(t) { document.documentElement.dataset.theme = t; $('theme').textContent = t === 'dark' ? 'Light theme' : 'Dark theme'; }
  var kept = ''; try { kept = localStorage.getItem('theme') || ''; } catch (e) { }
  theme(kept || (window.matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light'));
  $('theme').addEventListener('click', function () { var t = document.documentElement.dataset.theme === 'dark' ? 'light' : 'dark'; theme(t); try { localStorage.setItem('theme', t); } catch (e) { } });
  $('quit').addEventListener('click', async function () { closed = true; try { await call('quit'); } catch (e) { } $('gone').hidden = false; window.close(); });

  setType('Service'); drawTiles();
  // Start with the domains used last time, unless some were given on the command line.
  (async function () {
    if (!demo && !doms.real.length) { try { doms.real = list((await call('library', { outputPath: $('output').value })).domains); } catch (e) { } }
    show('home'); connect();
  })();
})();
