const $ = selector => document.querySelector(selector);
const login = $('#login');
const dashboard = $('#dashboard');
const list = $('#list');
const search = $('#query');
const more = $('#more');
const stats = $('#stats');
const site = 'https://myownisle.com/';
const drafts = new Map();
let view = 'comments';
let state = 'pending';
let before;
let sessionId = 0;
let expiresAt;
let timer;
let toastTimer;
let requestId = 0;
let saving = false;

function node(tag, value = '', css = '') {
  const el = document.createElement(tag);
  el.className = css;
  el.textContent = value;
  return el;
}

function icon(name) {
  const ns = 'http://www.w3.org/2000/svg';
  const svg = document.createElementNS(ns, 'svg');
  const use = document.createElementNS(ns, 'use');
  svg.setAttribute('aria-hidden', 'true');
  use.setAttribute('href', '#' + name);
  svg.append(use);
  return svg;
}

function action(title, symbol, handler, css = '') {
  const button = node('button', title, css);
  button.type = 'button';
  if (symbol) button.prepend(icon(symbol));
  button.onclick = handler;
  return button;
}

function message(value = '') {
  clearTimeout(toastTimer);
  $('#msg').textContent = value;
  if (value) toastTimer = setTimeout(() => message(), 3500);
}

function lock(reason = '') {
  sessionId++;
  requestId++;
  clearTimeout(timer);
  expiresAt = 0;
  dashboard.hidden = true;
  list.replaceChildren();
  stats.replaceChildren();
  drafts.clear();
  message();
  search.value = '';
  view = 'comments';
  state = 'pending';
  before = null;
  saving = false;
  $('#pending-count').textContent = '';
  $('#boot').hidden = true;
  login.hidden = false;
  $('#notice').textContent = reason;
  $('#password').type = 'password';
  $('#reveal').setAttribute('aria-pressed', 'false');
  $('#reveal').setAttribute('aria-label', '显示密码');
}

async function api(path, body) {
  const current = sessionId;
  let response;
  try {
    response = await fetch('/admin/api/' + path, {
      cache: 'no-store', signal: AbortSignal.timeout(20000),
      ...(body && { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) })
    });
  } catch {
    throw new Error(body ? '未能确认提交结果，请刷新核对后再试。' : '连接失败，请检查网络后重试。');
  }
  if (response.status === 401) {
    if (path === 'session') return null;
    if (path === 'login') throw new Error('密码不正确，请重新输入。');
    if (sessionId === current) lock('登录已过期，请重新登录。');
    throw new Error('请重新登录。');
  }
  if (response.status === 429) throw new Error('操作过于频繁，请稍后再试。');
  if (response.status === 409) throw new Error('原留言可能已隐藏，请刷新列表后检查。');
  if (response.status === 503) throw new Error('后台尚未配置完成，请检查登录配置。');
  if (!response.ok) throw new Error('请求失败（' + response.status + '），请稍后重试。');
  return response.json();
}

function openDashboard(session) {
  $('#boot').hidden = true;
  login.hidden = true;
  dashboard.hidden = false;
  expiresAt = session.expiresAt * 1000;
  clearTimeout(timer);
  timer = setTimeout(() => lock('登录已过期，请重新登录。'), expiresAt - Date.now());
  show('comments', 'pending');
}

$('#reveal').onclick = event => {
  const show = $('#password').type === 'password';
  $('#password').type = show ? 'text' : 'password';
  event.currentTarget.setAttribute('aria-pressed', String(show));
  event.currentTarget.setAttribute('aria-label', show ? '隐藏密码' : '显示密码');
};

const form = login.querySelector('form');
form.onsubmit = async event => {
  event.preventDefault();
  const button = form.querySelector('[type=submit]');
  button.disabled = true;
  $('#notice').textContent = '正在登录…';
  try {
    openDashboard(await api('login', { password: $('#password').value }));
  } catch (error) {
    lock(error.message);
    $('#password').focus();
  } finally {
    form.reset();
    button.disabled = false;
  }
};

$('#logout').onclick = async () => {
  $('#logout').disabled = true;
  try {
    await api('logout', {});
    lock('已退出登录。');
  } catch (error) { message(error.message); }
  finally { $('#logout').disabled = false; }
};

function pageLink(key) {
  const guest = key === 'guestbook';
  const path = guest ? '/about/' : key;
  let label = guest ? '留言板' : path;
  if (!guest) {
    try { label = decodeURIComponent(path.replace(/^\/posts\//, '').replace(/\/$/, '')) || '首页'; } catch {}
  }
  const link = node('a', label, 'source');
  const url = new URL(path, site);
  if (url.origin === new URL(site).origin) {
    if (guest) url.hash = 'comments';
    link.href = url;
    link.target = '_blank';
    link.rel = 'noopener noreferrer';
    link.title = '打开 ' + label;
    link.append(icon('open'));
  }
  return link;
}

const dateFormat = new Intl.DateTimeFormat('zh-CN', {
  timeZone: 'Asia/Shanghai', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', hourCycle: 'h23'
});

function render(item) {
  const row = node('article');
  row.dataset.id = item.id;
  row.dataset.search = [item.nickname, item.body, item.reply_to, item.original, item.page_key]
    .filter(Boolean).join(' ').toLowerCase();
  const avatar = node('span', Array.from(item.nickname)[0], 'avatar');
  avatar.setAttribute('aria-hidden', 'true');
  const hue = Array.from(item.nickname).reduce((n, ch) => n * 31 + ch.codePointAt(0), 0);
  avatar.dataset.color = Math.abs(hue % 6);
  const content = node('div', '', 'content');
  const head = node('div', '', 'byline');
  const date = new Date(item.created_at * 1000);
  const time = node('time', dateFormat.format(date));
  time.dateTime = date.toISOString();
  time.title = date.toLocaleString('zh-CN', { timeZone: 'Asia/Shanghai' }) + ' 北京时间';
  head.append(node('strong', item.nickname), time);
  if (item.floor) head.append(node('span', item.floor + ' 楼', 'floor'));
  content.append(head);
  if (item.reply_to) {
    const quote = node('blockquote');
    quote.append(node('b', item.reply_to + '：'), item.original);
    content.append(quote);
  }
  content.append(node('p', item.body));
  const foot = node('div', '', 'foot');
  const buttons = node('div', '', 'actions');
  const change = status => save(row, item, { status });
  if (item.status !== 'hidden') {
    buttons.append(action('隐藏', 'hide', () => change('hidden'), 'subtle'));
    const reply = action('回复', 'reply', () => compose(row, item, reply), 'outline');
    reply.setAttribute('aria-expanded', 'false');
    buttons.append(reply);
  }
  if (item.status !== 'approved') {
    buttons.append(action(item.status === 'hidden' ? '恢复公开' : '通过', 'check', () => change('approved'), 'primary'));
  }
  const source = pageLink(item.page_key);
  row.dataset.search += ' ' + source.textContent.toLowerCase();
  foot.append(source, buttons);
  content.append(foot);
  row.append(avatar, content);
  return row;
}

function compose(row, item, button) {
  const existing = row.querySelector('form');
  if (existing) {
    existing.remove();
    button.setAttribute('aria-expanded', 'false');
    button.focus({ preventScroll: true });
    return;
  }
  const editor = node('form', '', 'editor');
  const input = node('textarea');
  input.placeholder = '回复 @' + item.nickname;
  input.setAttribute('aria-label', input.placeholder);
  input.maxLength = 2000;
  input.value = drafts.get(item.id) || '';
  const controls = node('div', '', 'actions');
  const count = node('span');
  const send = action(item.status === 'pending' ? '通过并回复' : '发布回复', 'send', null, 'primary');
  send.type = 'submit';
  input.oninput = () => {
    if (input.value) drafts.set(item.id, input.value);
    else drafts.delete(item.id);
    count.textContent = input.value.length + ' / 2000';
    send.disabled = !input.value.trim();
  };
  input.oninput();
  input.onkeydown = event => {
    if (event.isComposing) return;
    if (event.key === 'Escape') button.click();
    if (event.key === 'Enter' && (event.ctrlKey || event.metaKey)) editor.requestSubmit();
  };
  controls.append(count, action('收起', '', () => button.click()), send);
  editor.append(input, controls);
  editor.onsubmit = event => {
    event.preventDefault();
    if (input.value.trim()) save(row, item, { page: item.page_key, body: input.value.trim() });
  };
  row.querySelector('.content').append(editor);
  button.setAttribute('aria-expanded', 'true');
  input.focus({ preventScroll: true });
  input.scrollIntoView({ block: 'nearest' });
}

function applyFilter() {
  const term = search.value.trim().toLowerCase();
  let count = 0;
  for (const row of list.children) {
    row.hidden = !row.dataset.search.includes(term);
    if (!row.hidden) count++;
  }
  if (state === 'pending') $('#pending-count').textContent = list.childElementCount + (before ? '+' : '');
  list.hidden = !count;
  $('#empty').hidden = !!count;
  $('#empty h2').textContent = term ? '已加载的留言中没有匹配结果' :
    { pending: '待审核的留言已处理完', approved: '还没有通过审核的留言', hidden: '还没有隐藏的留言' }[state];
  $('#clear').hidden = !term;
  more.hidden = !before;
}

function busy(value) {
  $('#loading').hidden = !value;
  more.disabled = value;
  $('#refresh').disabled = value;
  $('#refresh').classList.toggle('spinning', value);
}

async function load(append = false) {
  const current = ++requestId;
  $('#problem').hidden = true;
  busy(true);
  try {
    if (view === 'stats') {
      const data = await api('stats');
      if (current === requestId) renderStats(data);
      return;
    }
    const rows = await api('comments?status=' + state + '&before=' + (append ? before : ''));
    if (current !== requestId) return;
    const entries = rows.map(render);
    if (!append) list.replaceChildren();
    list.append(...entries);
    before = rows.length === 30 ? rows.at(-1).id : null;
    applyFilter();
  } catch (error) {
    if (current !== requestId) return;
    $('#problem span').textContent = error.message;
    $('#problem').hidden = false;
    $('#retry').onclick = () => load(append);
  } finally {
    if (current === requestId) busy(false);
  }
}

function show(section, filter) {
  if (saving) return;
  view = section;
  state = filter;
  search.value = '';
  before = null;
  $('#title').textContent = view === 'comments' ? '留言与回复' : '访问统计';
  $('#comments').hidden = view !== 'comments';
  stats.hidden = view !== 'stats';
  for (const button of document.querySelectorAll('[data-view]')) {
    button.setAttribute('aria-pressed', String(button.dataset.view === view));
  }
  for (const button of document.querySelectorAll('[data-state]')) {
    button.setAttribute('aria-pressed', String(button.dataset.state === state));
  }
  list.replaceChildren();
  stats.replaceChildren();
  $('#empty').hidden = more.hidden = true;
  load();
}

async function save(row, item, change) {
  if (saving || !$('#loading').hidden) return;
  const current = sessionId;
  saving = true;
  const focusInside = row.contains(document.activeElement);
  const buttons = dashboard.querySelectorAll('button:enabled');
  buttons.forEach(button => { button.disabled = true; });
  row.setAttribute('aria-busy', 'true');
  const box = row.querySelector('textarea');
  if (box) box.readOnly = true;
  let refill = false;
  let focusAfter;
  try {
    row.querySelector('.error')?.remove();
    // 先公开原留言才能发表回复。第二步失败时，仅重试回复，保留输入内容。
    if (change.body && item.status === 'pending') {
      await api('comments', { id: item.id, status: 'approved' });
      if (current !== sessionId) return;
      item.status = 'approved';
      row.querySelector('.foot .primary').remove();
      row.querySelector('[type=submit]').lastChild.textContent = '发布回复';
      row.querySelector('.content').append(node('div', '原留言已通过，正在发布回复…', 'row-result'));
    }
    await api('comments', { id: item.id, ...change });
    if (current !== sessionId) return;
    drafts.delete(item.id);
    row.querySelector('.row-result')?.remove();
    if (change.body && state === 'approved') {
      row.querySelector('form').remove();
      const reply = row.querySelector('[aria-expanded]');
      reply.setAttribute('aria-expanded', 'false');
      if (focusInside) focusAfter = reply;
      row.querySelector('.content').append(node('div', '已发布回复：' + change.body, 'row-result'));
      message('已回复 ' + item.nickname);
    } else {
      const next = row.nextElementSibling;
      row.remove();
      applyFilter();
      if (focusInside) {
        const nearby = next?.closest('article:not([hidden])') || list.querySelector('article:not([hidden])');
        focusAfter = nearby?.querySelector('.actions .primary, [aria-expanded]') || $('#filter [aria-pressed=true]');
      }
      message(change.body ? '已通过并回复 ' + item.nickname : change.status === 'hidden' ? '已隐藏，可在「已隐藏」中恢复' :
        item.status === 'hidden' ? '已恢复公开' : '已通过审核');
      refill = !list.childElementCount && before;
    }
  } catch (error) {
    if (current !== sessionId) return;
    const result = row.querySelector('.row-result');
    if (result && state === 'pending') result.textContent = '原留言已通过，回复尚未确认。';
    const errorText = node('div', error.message, 'error');
    errorText.setAttribute('role', 'alert');
    row.querySelector('.content').append(errorText);
  } finally {
    if (current === sessionId) {
      saving = false;
      buttons.forEach(button => { button.disabled = false; });
      row.removeAttribute('aria-busy');
      if (box) box.readOnly = false;
      focusAfter?.focus({ preventScroll: true });
      if (refill) load(true);
    }
  }
}

const number = n => n.toLocaleString('zh-CN');

function table(headers, rows) {
  const wrap = node('div', '', 'table-wrap');
  const table = node('table');
  const head = table.createTHead().insertRow();
  headers.forEach(label => head.append(node('th', label)));
  const body = table.createTBody();
  for (const values of rows) {
    const row = body.insertRow();
    for (const value of values) {
      const cell = row.insertCell();
      cell.append(value instanceof Node ? value : typeof value === 'number' ? number(value) : value);
    }
  }
  wrap.append(table);
  return wrap;
}

function renderStats({ daily, posts }) {
  const summary = node('section', '', 'report');
  summary.append(node('h2', '近 30 天浏览量'));
  const total = daily.reduce((sum, row) => sum + row.views, 0);
  const peak = Math.max(1, ...daily.map(row => row.views));
  const info = node('div', '', 'numbers');
  info.append(node('strong', number(total)), '次');
  if (daily.length) info.append(node('span', '今日浏览 ' + number(daily[0].views) + ' 次，独立访客 ' + number(daily[0].visitors) + ' 人'));
  const chart = node('div', '', 'chart');
  for (const day of daily.slice().reverse()) {
    const bar = node('div');
    bar.title = day.day + '　浏览 ' + day.views + '　访客 ' + day.visitors;
    bar.style.height = (day.views / peak * 100) + '%';
    chart.append(bar);
  }
  const dates = node('div', '', 'dates');
  if (daily.length) dates.append(daily.at(-1).day, node('span', daily[0].day));
  const detail = node('details');
  detail.append(node('summary', '每日明细（北京时间）'),
    table(['日期', '浏览量', '独立访客'], daily.map(row => [row.day, row.views, row.visitors])));
  summary.append(info, chart, dates, detail);
  const articles = node('section', '', 'report');
  articles.append(node('h2', '近 30 天文章阅读'));
  if (posts.length) {
    articles.append(table(['文章', '浏览', '有效阅读', '读到底', '累计点赞'],
      posts.map(row => [pageLink(row.page_key), row.views, row.reads, row.finishes, row.likes])));
  } else articles.append(node('p', '近 30 天暂无文章浏览记录。'));
  stats.replaceChildren(summary, articles);
}

for (const button of document.querySelectorAll('[data-view]')) {
  button.onclick = () => { if (view !== button.dataset.view) show(button.dataset.view, state); };
}
for (const button of document.querySelectorAll('[data-state]')) {
  button.onclick = () => { if (state !== button.dataset.state) show('comments', button.dataset.state); };
}
search.oninput = applyFilter;
$('#clear').onclick = () => { search.value = ''; applyFilter(); search.focus(); };
more.onclick = () => load(true);
$('#refresh').onclick = () => load();

window.addEventListener('pageshow', async () => {
  const current = sessionId;
  try {
    const session = await api('session');
    if (sessionId !== current) return;
    if (session) openDashboard(session);
    else lock();
  } catch (error) { lock(error.message); }
});
window.addEventListener('pagehide', () => lock());
document.addEventListener('visibilitychange', () => {
  if (!document.hidden && expiresAt && expiresAt <= Date.now()) lock('登录已过期，请重新登录。');
});
