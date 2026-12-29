'use strict';
(function () {
  var data = JSON.parse(document.getElementById('data').textContent);
  var $ = function (id) { return document.getElementById(id); };
  var list = function (v) { return v === null || v === undefined ? [] : Array.isArray(v) ? v : [v]; };
  // Text from AD is only ever added as text, never as HTML.
  function el(tag, text, cls) {
    var e = document.createElement(tag);
    if (text !== undefined && text !== null) e.textContent = text;
    if (cls) e.className = cls;
    return e;
  }
  function btn(text, cls, click) { var b = el('button', text, cls); b.type = 'button'; b.addEventListener('click', click); return b; }
  function add(parent) { for (var i = 1; i < arguments.length; i++) if (arguments[i]) parent.append(arguments[i]); return parent; }
  function count(n, one, many) { return n + ' ' + (n === 1 ? one : many || one + 's'); }

  var LEVELS = ['High', 'Review', 'Info', 'OK'];
  var LABELS = { High: 'look at first', Review: 'to review', Info: 'for information', OK: 'with nothing flagged' };
  var PROPS = [['EmployeeID', 'Employee ID'], ['Title', 'Job title'], ['Department', 'Department'], ['Manager', 'Manager'], ['Email', 'Email'], ['LastLogon', 'Last sign-in'], ['PasswordSet', 'Password last set'], ['Created', 'Account created']];
  var KINDS = {
    Group: { one: 'account has', many: 'accounts have', tail: ' access through ', map: true },
    Admin: { one: 'account has', many: 'accounts have', tail: ' admin rights', map: true, pop: 'Everyone with admin rights', side: 'Admin groups' },
    User: { one: 'account', many: 'accounts', side: 'Group memberships', col: 'Group' },
    Service: { one: 'service account', many: 'service accounts', tail: ' found', who: 'Service accounts', pop: 'Every service account', col: 'Runs', side: 'At a glance' },
    Inactive: { one: 'inactive account', many: 'inactive accounts', tail: ' found', who: 'Accounts', pop: 'Every inactive account', col: 'Groups', side: 'At a glance' },
    Disabled: { one: 'disabled account', many: 'disabled accounts', tail: ' still in groups', who: 'Accounts', pop: 'Every disabled account with access', col: 'Groups', side: 'At a glance' },
    Leaver: { one: 'leaver', many: 'leavers', tail: ' checked', who: 'Leavers', pop: 'Everyone on the list', col: 'Left on', side: 'At a glance' },
    Privilege: { one: 'account has', many: 'accounts have', tail: ' rights worth checking', who: 'Accounts', pop: 'Every account to look at', col: 'Groups', side: 'At a glance' },
    Domain: { one: 'setting', many: 'settings', tail: ' checked', who: 'Settings', pop: 'Every setting', col: 'Now', side: 'At a glance' },
    GroupHealth: { one: 'group', many: 'groups', tail: ' checked', who: 'Groups', pop: 'Every group', col: 'Type', side: 'At a glance' }
  };
  var FINDINGS = data.names || {}, changes = data.changes, controls = list(data.controls);
  var run = data.run, K = KINDS[run.Type], member = run.Type === 'Group' || run.Type === 'Admin' || run.Type === 'User', groups = list(data.groups), rows = list(data.rows), checks = list(data.checks), nested = list(data.nested), warnings = list(data.warnings);
  var rank = function (l) { return LEVELS.indexOf(l); };
  var byLevel = function (a, b) { return rank(a.Level) - rank(b.Level) || a.Name.localeCompare(b.Name); };

  // One person can hold access through several groups. The table lists each one; counts are per person.
  var people = new Map();
  rows.forEach(function (r) {
    r.Flags = list(r.Flags); r.Paths = list(r.Paths); r.key = r.DN.toLowerCase();
    r.text = [r.Name, r.Account, r.EmployeeID, r.Kind, r.Status, r.Title, r.Department, r.Manager, r.Group].concat(Object.values(r.Extra || {}), r.Flags.map(function (f) { return f.Reason + ' ' + (f.Control || ''); })).join(' ').toLowerCase();
    var p = people.get(r.key);
    if (!p) people.set(r.key, p = { key: r.key, Name: r.Name, Level: r.Level, row: r, access: [] });
    p.access.push(r);
    if (rank(r.Level) < rank(p.Level)) { p.Level = r.Level; p.row = r; }
  });
  rows.sort(byLevel);
  var everyone = Array.from(people.values()).sort(byLevel);
  var at = function (items, l) { return items.filter(function (r) { return r.Level === l; }).length; };
  function bar(items) {
    var b = el('div', null, 'bar'); b.setAttribute('aria-hidden', 'true');
    LEVELS.forEach(function (l) { var n = at(items, l); if (n) { var i = el('i', null, l); i.style.flex = n; b.append(i); } });
    return b;
  }

  var state = { group: '', level: '', code: '', via: '', control: '', limit: 200, sel: '' };
  function show(view) {
    document.querySelectorAll('.view').forEach(function (v) { v.classList.toggle('on', v.id === 'v-' + view); });
    document.querySelectorAll('nav button').forEach(function (b) { if (b.dataset.view === view) b.setAttribute('aria-current', 'page'); else b.removeAttribute('aria-current'); });
    window.scrollTo(0, 0);
  }
  document.querySelectorAll('nav button').forEach(function (b) { b.addEventListener('click', function () { show(b.dataset.view); }); });
  function openPeople(filter) {
    Object.assign(state, { group: '', level: '', code: '', via: '', control: '', limit: 200 }, filter); $('fsearch').value = '';
    draw(); show('people');
  }

  // Header
  if (run.Title) { $('title').textContent = run.Title; document.title = run.Title; }
  $('brand').textContent = run.Product;
  var bad = run.Result !== 'Complete', high = at(everyone, 'High');
  $('sub').textContent = run.TypeName + ' of ' + run.Domain + ', read ' + run.Started + ' by ' + run.RunBy;
  $('demo').hidden = !run.Demo;
  $('stamp').textContent = bad ? 'Data incomplete' : 'Data complete'; $('stamp').classList.toggle('bad', bad);
  $('npeople').textContent = everyone.length;
  var failing = checks.filter(function (c) { return c.Result !== 'Match'; }).length;
  $('ncheck').textContent = failing || '';

  // Overview
  $('navwho').textContent = K.who || (run.Type === 'User' ? 'Memberships' : 'People'); $('col3').textContent = K.col || 'Access to'; $('sideh').textContent = K.side || 'Groups audited';
  if (K.pop) $('poph').textContent = K.pop;
  if (run.Type === 'User') { $('poph').textContent = 'Accounts audited'; $('npeople').textContent = rows.length; }
  if (!member) { $('popp').textContent = 'Select one to see its details and what to do.'; $('fgroupbox').hidden = true; }
  if (!K.map) document.querySelector('[data-view=map]').hidden = true;
  if (run.Type !== 'Group' && run.Type !== 'Admin') $('checknote').textContent = run.Type === 'User' ? 'Each account\'s groups are read one step at a time, then compared with the full list from the domain controller.' : 'One search returned everything that matches. The exact filter is under Evidence.';
  var good = groups.filter(function (g) { return g.Result !== 'Failed'; });
  $('lead').textContent = (run.Type === 'User'
    ? (everyone.length === 1 ? everyone[0].Name + ' is in ' + count(rows.length, 'group') + '.' : count(everyone.length, 'account') + ' with ' + count(rows.length, 'group membership') + '.')
    : count(everyone.length, K.one, K.many) + (everyone.length !== 1 && K.manyTail || K.tail) + (run.Type === 'Group' ? count(good.length, 'group') : '') + '.') + ' ' +
    (run.Type === 'User' ? '' : high ? count(high, 'needs', 'need') + ' attention first.' : 'None need urgent attention.');
  // An audit that looked for only some things must not show a zero for the rest.
  var only = list(run.Findings).filter(Boolean), asked = function (code) { return !only.length || only.indexOf(code) >= 0; };
  if (only.length) {
    $('lead').textContent = count(everyone.length, K.one, K.many).replace(/ (has|have)$/, '') + ' found. ' + (high ? count(high, 'needs', 'need') + ' attention first.' : 'None need urgent attention.');
    $('poph').textContent = 'What was found';
  }
  $('leadnote').textContent = (only.length ? 'This audit looked only for: ' + only.map(function (c) { return (FINDINGS[c] || c).toLowerCase(); }).join('; ') + '. ' : '') + (bad ? 'Some items could not be read. Resolve them under Data check before anyone signs off.' : (run.Type === 'Group' || run.Type === 'Admin' ? 'Every member AD lists for these groups, and the groups inside them, was read.' : run.Type === 'Leaver' ? 'Leaving dates come from HR. The disabled date is when the account settings last changed, so treat it as a guide.' : 'Everything that was asked for could be read.'));
  LEVELS.forEach(function (l) {
    var items = everyone.filter(function (p) { return p.Level === l; }); if (!items.length) return;
    var band = el('div', null, 'band'), h = el('h4'), cells = el('div', null, 'cells' + (everyone.length > 60 ? ' small' : ''));
    add(h, el('b', items.length), document.createTextNode(LABELS[l]));
    items.slice(0, 500).forEach(function (p) {
      var label = run.Type === 'Domain' && run.Domain.indexOf(', ') > 0 ? p.Name + ', ' + p.row.Domain.split('.')[0] : p.Name, c = btn(everyone.length > 60 ? '' : label, 'cell ' + l, function () { openPeople({}); select(p.key, true); });
      c.title = label; c.setAttribute('aria-label', label + ', ' + l); cells.append(c);
    });
    if (items.length > 500) cells.append(btn('Show all ' + items.length, 'link', function () { openPeople({ level: l }); }));
    $('pop').append(add(band, h, cells));
  });
  var found = {};
  rows.forEach(function (r) {
    r.Flags.forEach(function (f) {
      var x = found[f.Code] || (found[f.Code] = { code: f.Code, level: f.Level, who: new Map() });
      if (rank(f.Level) < rank(x.level)) x.level = f.Level; x.who.set(r.key, r.Name);
    });
  });
  var order = Object.keys(FINDINGS);
  Object.values(found).sort(function (a, b) { return rank(a.level) - rank(b.level) || order.indexOf(a.code) - order.indexOf(b.code); }).forEach(function (x) {
    var names = Array.from(x.who.values()), b = btn(null, '', function () { openPeople({ code: x.code }); });
    add(b, el('b', names.length, x.level), el('strong', FINDINGS[x.code] || x.code), el('span', x.level, 'tag ' + x.level),
      el('small', names.slice(0, 3).join('; ') + (names.length > 3 ? '; and ' + (names.length - 3) + ' more' : '')));
    $('findings').append(add(el('li'), b));
  });
  if (!$('findings').children.length) $('findings').append(el('li', 'No account was flagged.', 'empty'));
  function stat(n, text, filter) {
    if (only.length && !(filter && filter.code && asked(filter.code))) return;
    var b = filter && n ? btn(null, 'stat', function () { openPeople(filter); }) : el('div', null, 'stat'); $('groupcards').append(add(b, el('b', n), el('span', text)));
  }
  if (!member) {
    var has = function (code) { return everyone.filter(function (p) { return p.row.Flags.some(function (f) { return f.Code === code; }); }).length; };
    var kind = function (k) { return everyone.filter(function (p) { return p.row.Kind === k; }).length; };
    if (run.Type === 'Service') {
      stat(has('Privileged'), 'have admin rights', { code: 'Privileged' }); stat(has('NoOwner'), 'have no owner recorded', { code: 'NoOwner' });
      stat(has('OldPassword'), 'have a password older than ' + run.PasswordDays + ' days', { code: 'OldPassword' }); stat(has('Disabled'), 'are disabled', { code: 'Disabled' });
      stat(has('Stale') + has('NeverSignedIn'), 'have not signed in recently'); stat(kind('Managed service'), 'are managed and change their own password');
    } else if (run.Type === 'GroupHealth') {
      stat(has('EmptyGroup'), 'are empty', { code: 'EmptyGroup' }); stat(has('NoGroupOwner'), 'have no owner recorded', { code: 'NoGroupOwner' }); stat(has('NoDescription'), 'have no description', { code: 'NoDescription' });
    } else if (run.Type === 'Leaver') {
      stat(has('LeaverActive'), 'can still sign in', { code: 'LeaverActive' }); stat(has('LeaverSignedIn'), 'signed in after leaving', { code: 'LeaverSignedIn' }); stat(has('LeaverLate'), 'were disabled late', { code: 'LeaverLate' }); stat(has('LeaverGroups'), 'are still in groups', { code: 'LeaverGroups' }); stat(kind('Not in AD'), 'have no AD account');
    } else if (run.Type === 'Privilege') {
      stat(has('DirectRight'), 'have rights outside the admin groups', { code: 'DirectRight' }); stat(has('EverydayAdmin'), 'use an everyday account as admin', { code: 'EverydayAdmin' }); if (list(run.Pairs).length || !asked('ToxicPair')) stat(has('ToxicPair'), 'hold two groups that should not mix', { code: 'ToxicPair' }); else stat('-', 'Conflicting groups were not checked, because no pairs were given'); stat(has('Outlier'), 'have far more access than teammates', { code: 'Outlier' });
    } else if (run.Type === 'Domain') {
      stat(has('PasswordSetting'), 'password settings to fix', { code: 'PasswordSetting' }); stat(everyone.filter(function (p) { return p.row.Flags.some(function (f) { return f.Code === 'DomainSetting' && f.Level !== 'Info'; }); }).length, 'other settings to fix', { code: 'DomainSetting' }); stat(at(everyone, 'OK'), 'are fine', { level: 'OK' });
    } else {
      stat(has('Privileged'), 'have admin rights', { code: 'Privileged' }); stat(kind('User'), 'are people'); stat(kind('Service'), 'are service accounts'); stat(kind('Computer'), 'are computers');
      if (run.Type === 'Inactive') stat(has('NeverSignedIn'), 'have never signed in', { code: 'NeverSignedIn' });
    }
  }
  if (run.Type === 'User') groups.forEach(function (g) {
    $('groupcards').append(add(el('div', null, 'gc'), add(el('div', null, 'row'), el('strong', g.Name), g.Admin ? el('span', 'Admin', 'tag High') : null), el('p', (everyone.length > 1 ? g.Member + ', ' : '') + g.Access.toLowerCase() + (g.Description ? '. ' + g.Description : ''))));
  });
  else groups.forEach(function (g) {
    var c = el('div', null, 'gc'), mine = rows.filter(function (r) { return r.Group === g.Name; });
    add(c, add(el('div', null, 'row'), el('strong', g.Name), el('span', g.Result, 'tag ' + g.Result)));
    if (g.Detail || g.Description) c.append(el('p', g.Detail || g.Description));
    if (g.Result !== 'Failed') {
      add(c, bar(mine), el('p', count(g.People, 'account') + ', ' + g.Nested + ' only through nested groups. Owner: ' + (g.Owner || 'none recorded')),
        add(el('div', null, 'links'), btn('List people', 'link', function () { openPeople({ group: g.Name }); }), btn('Open map', 'link', function () { $('mgroup').value = g.Name; drawMap(); show('map'); })));
    }
    $('groupcards').append(c);
  });

  // What changed since the last time the same audit ran
  if (changes) {
    var ch = list(changes.Items), num = function (k) { return ch.filter(function (c) { return c.Change === k; }).length; }, CH = { New: 'High', Worse: 'High', Gone: 'Info', Better: 'OK' };
    $('navchange').hidden = false; $('nchange').textContent = ch.length || '';
    $('chlead').textContent = ch.length ? count(ch.length, 'change') + ' since ' + String(changes.Since).slice(0, 10) + '.' : 'Nothing changed since ' + String(changes.Since).slice(0, 10) + '.';
    $('chnote').textContent = (ch.length ? num('New') + ' new, ' + num('Gone') + ' gone, ' + num('Worse') + ' worse, ' + num('Better') + ' better. ' : '') + 'Compared with ' + changes.Folder + '.';
    ch.slice(0, 1000).forEach(function (c) { var known = people.get(String(c.DN).toLowerCase()); $('changes').tBodies[0].append(add(el('tr'), add(el('td'), el('span', c.Change, 'tag ' + CH[c.Change])), add(el('td'), known ? btn(c.Name, 'link', function () { openPeople({}); select(known.key, true); }) : document.createTextNode(c.Name)), el('td', c.Group), el('td', c.Detail))); });
    if (!ch.length) { var nc = el('td', 'The same accounts, at the same level.', 'empty'); nc.colSpan = 4; $('changes').tBodies[0].append(add(el('tr'), nc)); }
  }
  // Findings by control
  if (controls.length) {
    $('controlbox').hidden = false; $('controlh').textContent = run.FrameworkName + ' controls';
    controls.forEach(function (c) {
      var who = everyone.filter(function (p) { return p.access.some(function (r) { return r.Flags.some(function (f) { return f.Control && (' ' + f.Control + ' ').indexOf(' ' + c.Ref + ' ') >= 0 && f.Level !== 'Info'; }); }); });
      if (!who.length) return;
      $('controls').append(add(btn(null, 'stat ctl', function () { openPeople({ control: c.Ref }); }), el('b', who.length), add(el('span', c.Ref), el('small', c.Text))));
    });
    if (!$('controls').children.length) $('controls').append(el('p', 'No open findings for these controls.', 'empty'));
  }

  // People
  $('fgroup').append(new Option('All groups', ''));
  good.filter(function (g, i) { return good.findIndex(function (o) { return o.Name === g.Name; }) === i; }).forEach(function (g) { {$('fgroup').append(new Option(g.Name, g.Name)); $('mgroup').append(new Option(g.Name, g.Name)); } });
  [''].concat(LEVELS).forEach(function (l) {
    var b = btn(l || 'All', '', function () { state.level = l; state.limit = 200; draw(); }); b.dataset.level = l; $('flevel').append(b);
  });
  var inGroup = function (r, name) { return r.Paths.some(function (p) { return p.split(' > ').pop() === name; }); };
  var lastLogon = list(run.Properties).indexOf('LastLogon') >= 0 && run.Type !== 'GroupHealth' && run.Type !== 'Domain';
  document.querySelector('.last').hidden = !lastLogon;
  function draw() {
    var q = $('fsearch').value.trim().toLowerCase();
    $('fgroup').value = state.group;
    document.querySelectorAll('#flevel button').forEach(function (b) { b.setAttribute('aria-pressed', String(b.dataset.level === state.level)); });
    $('chip').hidden = !(state.code || state.via || state.control);
    $('chip').textContent = (state.code ? FINDINGS[state.code] || state.code : state.control ? 'Control ' + state.control : 'Directly in ' + state.via) + ' (clear)';
    var hits = rows.filter(function (r) {
      return (!state.group || r.Group === state.group) && (!state.level || r.Level === state.level) && (!q || r.text.indexOf(q) >= 0) &&
        (!state.code || r.Flags.some(function (f) { return f.Code === state.code; })) && (!state.via || inGroup(r, state.via)) &&
        (!state.control || r.Flags.some(function (f) { return (' ' + f.Control + ' ').indexOf(' ' + state.control + ' ') >= 0; }));
    });
    var body = $('people').tBodies[0]; body.textContent = '';
    hits.slice(0, state.limit).forEach(function (r) {
      var tr = el('tr'), why = el('td'); tr.dataset.key = r.key;
      r.Flags.forEach(function (f) { why.append(el('div', run.Type === 'Domain' ? f.Reason : FINDINGS[f.Code] || f.Code)); });
      var who = add(el('td'), btn(r.Name, 'who', function () { }), el('span', [r.Account, r.Title].filter(Boolean).join(', ') || (run.Type === 'Domain' ? r.Domain : r.Kind), 'subt'));
      add(tr, add(el('td'), el('span', r.Level, 'tag ' + r.Level)), who, member ? add(el('td', r.Group), el('span', r.Access, 'subt')) : run.Type === 'Service' ? add(el('td', r.Services || 'Not known'), r.PasswordSet ? el('span', 'Password set ' + r.PasswordSet, 'subt') : null) : run.Type === 'Leaver' ? add(el('td', r.LeftOn || 'No date'), el('span', r.DisabledOn ? 'Disabled ' + r.DisabledOn : r.Status, 'subt')) : el('td', run.Type === 'GroupHealth' ? r.Access : run.Type === 'Domain' ? r.Status : r.GroupCount), why, lastLogon ? el('td', r.LastLogon || (r.Kind === 'Group' || r.Kind === 'Not in AD' ? '' : r.Status === 'Unknown' ? 'Unknown' : 'Never')) : null);
      tr.addEventListener('click', function () { select(r.key, true); });
      body.append(tr);
    });
    if (!hits.length) { var c = el('td', 'Nobody matches. Clear the search or choose another level.', 'empty'); c.colSpan = 5; body.append(add(el('tr'), c)); }
    $('count').textContent = count(hits.length, 'entry', 'entries'); $('more').hidden = hits.length <= state.limit;
    if (hits.length && !hits.some(function (r) { return r.key === state.sel; })) select(hits[0].key, false); else mark();
  }
  function mark() { document.querySelectorAll('#people tbody tr').forEach(function (t) { t.classList.toggle('sel', t.dataset.key === state.sel); }); }
  function select(key, open) {
    state.sel = key; mark();
    var p = people.get(key), r = p.row, d = $('detail'); d.textContent = '';
    add(d, add(el('div', null, 'dhead'), add(el('div'), el('h3', r.Name), el('p', [r.Title, r.Department].filter(Boolean).join(', ') || r.Kind, 'hint')), el('span', p.Level, 'tag ' + p.Level)));
    if (r.Flags.length) {
      var ul = el('ul', null, 'why'); r.Flags.forEach(function (f) { ul.append(add(el('li', f.Reason, f.Level), f.Advice ? el('small', f.Advice) : null, f.Control ? el('small', run.FrameworkName + ': ' + f.Control) : null)); }); add(d, el('h4', 'Why it is flagged'), ul);
    }
    if (member || p.access.some(function (a) { return a.Paths.length; })) d.append(el('h4', 'How the access is granted'));
    p.access.slice(0, 30).forEach(function (a) {
      a.Paths.forEach(function (path) {
        var steps = path.split(' > ').reverse(), ol = el('ol', null, 'chain'); ol.style.cssText = 'list-style:none;margin:0 0 14px;padding:0';
        ol.append(el('li', r.Name));
        steps.forEach(function (s, i) { ol.append(add(el('li', s), el('span', i === steps.length - 1 ? (run.Type === 'User' || run.Type === 'Privilege' ? 'Gives access' : 'Audited group') : 'Nested group'))); });
        d.append(ol);
      });
    });
    var dl = el('dl');
    [['Account', r.Account], ['Employee ID', r.EmployeeID], ['Type', r.Kind], [run.Type === 'Domain' ? 'Now' : 'Status', r.Status], ['Runs', r.Services], ['Admin through', r.AdminThrough], ['Groups', member || run.Type === 'GroupHealth' || run.Type === 'Domain' ? '' : r.GroupCount], ['Left on', r.LeftOn], ['Disabled on', r.DisabledOn], ['Domain', r.Domain], ['Description', r.Description], [r.Kind === 'User' ? 'Manager' : 'Owner', r.Manager], ['Email', r.Email], ['Last sign-in', r.LastLogon], ['Password set', r.PasswordSet], ['Created', r.Created]].concat(list(run.ExtraProperties).map(function (n) { return [n, (r.Extra || {})[n]]; }), [['AD location', /^(HR:|[^,=]+: )/.test(r.DN) ? '' : r.DN]])
      .forEach(function (x) { if (x[1]) add(dl, el('dt', x[0]), el('dd', x[1])); });
    add(d, el('h4', run.Type === 'Domain' ? 'Details' : 'Account'), dl);
    var close = btn('Close', 'link close', function () { d.classList.remove('open'); }); close.style.marginTop = '18px'; d.append(close);
    d.scrollTop = 0; if (open) d.classList.add('open');
  }
  $('fsearch').addEventListener('input', function () { state.limit = 200; draw(); });
  $('fgroup').addEventListener('input', function () { state.group = this.value; state.limit = 200; draw(); });
  $('chip').addEventListener('click', function () { state.code = state.via = state.control = ''; draw(); });
  $('more').addEventListener('click', function () { state.limit += 500; draw(); });
  document.addEventListener('keydown', function (e) { if (e.key === 'Escape') $('detail').classList.remove('open'); });

  // Access map
  function drawMap() {
    var root = $('mgroup').value, map = $('map'); map.textContent = ''; if (!root) { map.append(el('p', 'No group could be read, so there is nothing to map.')); return; }
    var mine = rows.filter(function (r) { return r.Group === root; }), nodes = {}, edges = {};
    var paths = [root].concat(nested.filter(function (n) { return n.ReviewedGroup === root; }).map(function (n) { return n.Path; }));
    mine.forEach(function (r) { paths = paths.concat(r.Paths); });
    new Set(paths).forEach(function (p) {
      p.split(' > ').forEach(function (name, i, all) {
        if (!nodes[name] || nodes[name].col < i) nodes[name] = { name: name, col: i };
        if (i) edges[all[i - 1] + '\n' + name] = [all[i - 1], name];
      });
    });
    var W = 230, H = 84, GX = 90, GY = 20, cols = [];
    Object.values(nodes).forEach(function (n) { (cols[n.col] = cols[n.col] || []).push(n); });
    var tall = Math.max.apply(null, cols.map(function (c) { return c.length; }));
    cols.forEach(function (c, x) {
      c.forEach(function (n) { var up = Object.values(edges).filter(function (e) { return e[1] === n.name && nodes[e[0]].y !== undefined; }).map(function (e) { return nodes[e[0]].y; }); n.sort = up.length ? up.reduce(function (a, b) { return a + b; }) / up.length : 0; });
      c.sort(function (a, b) { return a.sort - b.sort; });
      c.forEach(function (n, y) { n.x = x * (W + GX); n.y = (y + (tall - c.length) / 2) * (H + GY); });
    });
    var w = cols.length * (W + GX) - GX, h = tall * (H + GY) - GY, ns = 'http://www.w3.org/2000/svg', svg = document.createElementNS(ns, 'svg');
    map.style.width = w + 'px'; map.style.height = h + 'px'; svg.setAttribute('width', w); svg.setAttribute('height', h); svg.setAttribute('aria-hidden', 'true');
    Object.values(edges).forEach(function (e) {
      var a = nodes[e[0]], b = nodes[e[1]], x1 = a.x + W, y1 = a.y + H / 2, x2 = b.x, y2 = b.y + H / 2, m = (x1 + x2) / 2, p = document.createElementNS(ns, 'path');
      p.setAttribute('d', 'M' + x1 + ' ' + y1 + 'C' + m + ' ' + y1 + ' ' + m + ' ' + y2 + ' ' + x2 + ' ' + y2); svg.append(p);
    });
    map.append(svg);
    Object.values(nodes).forEach(function (n) {
      var inside = mine.filter(function (r) { return inGroup(r, n.name); });
      var b = btn(null, 'node' + (n.name === root ? ' root' : ''), function () { openPeople({ group: root, via: n.name }); });
      b.style.left = n.x + 'px'; b.style.top = n.y + 'px'; b.title = n.name;
      map.append(add(b, el('strong', n.name), el('span', inside.length ? count(inside.length, 'direct account') : 'No direct accounts'), bar(inside)));
    });
  }
  $('mgroup').addEventListener('input', drawMap);
  LEVELS.forEach(function (l) { $('legend').append(add(el('span'), el('i', null, l), document.createTextNode(l))); });

  // Data check and evidence
  $('checklead').textContent = failing ? failing + ' of ' + count(checks.length, 'item') + ' could not be fully read.' : (bad ? 'The audited items match, but some admin groups could not be read.' : run.Type === 'Group' || run.Type === 'Admin' ? 'All ' + count(checks.length, 'group') + ' match Active Directory.' : 'Everything was read.');
  warnings.forEach(function (w) { $('warnings').append(el('li', w)); });
  checks.forEach(function (c) {
    var tr = el('tr'), first = el('td', c.Group); if (c.Detail) first.append(el('span', c.Detail, 'subt'));
    add(tr, first, el('td', c.ReviewedGroup === c.Group ? 'Audited directly' : c.ReviewedGroup));
    [c.ListedInAD, c.Returned, c.ViaPrimaryGroup, c.NotReadable].forEach(function (v) { tr.append(el('td', v, 'n')); });
    $('checks').tBodies[0].append(add(tr, add(el('td'), el('span', c.Result, 'tag ' + c.Result))));
  });
  [['Run by', run.RunBy], ['Computer', run.Computer], ['Domain', run.Domain], ['Domain controller', run.DomainController], ['Started', run.Started], ['Finished', run.Finished],
    ['Highest USN', run.HighestUsn], ['Tool', run.Tool], ['PowerShell', run.PowerShell], ['Stale after', run.StaleDays + ' days without sign-in'], ['Details left out', PROPS.filter(function (p) { return list(run.Properties).indexOf(p[0]) < 0; }).map(function (p) { return p[1]; }).join(', ') || 'None'], ['Extra attributes', list(run.ExtraProperties).join(', ') || 'None'],
    ['Password is old after', run.PasswordDays + ' days'], ['Service names begin with', list(run.ServicePrefix).join(', ')], ['Looked in', run.SearchBase || 'Everything in ' + run.Domain], ['Requested', list(run.Requested).join('; ') || (run.Type === 'Leaver' ? run.Leavers + ' leavers' : run.TypeName)], ['Framework', run.FrameworkName || 'None'], ['Groups that should not mix', list(run.Pairs).join('; ') || 'None given']]
    .forEach(function (x) { $('run').append(add(el('div'), el('dt', x[0]), el('dd', x[1] || 'Not recorded'))); });
  list(data.queries).forEach(function (q) { $('queries').tBodies[0].append(add(el('tr'), el('td', q.Purpose), add(el('td'), el('code', q.Filter)), el('td', q.Returned, 'n'))); });

  function theme(t) { document.documentElement.dataset.theme = t; $('theme').textContent = t === 'dark' ? 'Light theme' : 'Dark theme'; }
  theme(location.hash === '#dark' ? 'dark' : location.hash === '#light' ? 'light' : window.matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light');
  $('theme').addEventListener('click', function () { theme(document.documentElement.dataset.theme === 'dark' ? 'light' : 'dark'); });
  // Paper always gets the full list, whatever is filtered on screen.
  var before;
  window.addEventListener('beforeprint', function () { 
    if (before) return;
    before = { theme: document.documentElement.dataset.theme, state: Object.assign({}, state), search: $('fsearch').value };
    theme('light'); Object.assign(state, { group: '', level: '', code: '', via: '', control: '', limit: Infinity }); $('fsearch').value = ''; draw();
  });
  window.addEventListener('afterprint', function () { 
    if (!before) return;
    theme(before.theme); Object.assign(state, before.state); $('fsearch').value = before.search; before = null; draw();
  });
  $('print').addEventListener('click', function () { window.print(); });
  if (K.map) drawMap(); draw(); show('overview');
})();
