const main = document.querySelector('main');
const filter = document.querySelector('#filter');
const more = document.querySelector('#more');
const msg = document.querySelector('#msg');
const login = document.querySelector('#login');
const form = login.querySelector('form');
const notice = document.querySelector('#notice');
const dashboard = document.querySelector('#dashboard');
const stats = document.querySelector('#stats');
const logout = document.querySelector('#logout');
let expiryTimer;
let expiresAt;

function lock(message = '') {
  clearTimeout(expiryTimer);
  expiresAt = 0;
  dashboard.hidden = true;
  main.replaceChildren();
  stats.replaceChildren();
  msg.textContent = '';
  login.hidden = false;
  notice.textContent = message;
}

function openDashboard(session) {
  expiresAt = session.expiresAt * 1000;
  login.hidden = true;
  dashboard.hidden = false;
  clearTimeout(expiryTimer);
  expiryTimer = setTimeout(() => lock('登录已过期，请重新登录。'), expiresAt - Date.now());
  refresh();
}

form.onsubmit = async event => {
  event.preventDefault();
  const button = form.querySelector('button');
  button.disabled = true;
  notice.textContent = '正在登录…';
  try {
    openDashboard(await api('login', { password: form.elements.password.value }));
  } catch (error) {
    lock(error.message);
    form.elements.password.focus();
  } finally {
    form.reset();
    button.disabled = false;
  }
};

logout.onclick = async () => {
  logout.disabled = true;
  try {
    await api('logout', {});
    lock('已退出登录。');
    filter.value = 'pending';
  } catch { msg.textContent = '退出失败，请检查网络后重试。'; }
  finally { logout.disabled = false; }
};

function element(tag, value) {
  const el = document.createElement(tag);
  el.textContent = value;
  return el;
}

async function api(path, body) {
  const response = await fetch('/admin/api/' + path, body && {
    method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body)
  });
  if (response.status === 401) {
    if (path === 'session') return null;
    if (path === 'login') throw new Error('密码不正确，请重新输入。');
    lock('登录已过期，请重新登录。');
    throw new Error('请重新登录。');
  }
  if (response.status === 429) throw new Error('登录尝试过多，请一分钟后再试。');
  if (response.status === 503) throw new Error('后台尚未配置完成，请检查密码长度和登录限流配置。');
  if (!response.ok) throw new Error('请求失败 ' + response.status + '，请检查登录状态或评论是否公开。');
  return response.json();
}

function render(item) {
  const row = element('article', '');
  const date = new Date(item.created_at * 1000).toLocaleString();
  row.append(element('strong', item.nickname), element('small', ' · ' + item.page_key + ' · ' + date));
  if (item.reply_to) row.append(element('blockquote', item.reply_to + '：' + item.original));
  row.append(element('p', item.body));
  function action(label, getBody) {
    const button = element('button', label);
    button.onclick = async () => {
      button.disabled = true;
      try {
        await api('comments', { id: item.id, ...getBody() });
        await load();
      } catch (error) { msg.textContent = error.message; }
      finally { button.disabled = false; }
    };
    row.append(button);
  }
  if (item.status !== 'approved') action('通过', () => ({ status: 'approved' }));
  if (item.status !== 'hidden') action('隐藏', () => ({ status: 'hidden' }));
  if (item.status === 'approved') {
    const input = element('textarea', '');
    input.placeholder = '以博主身份回复';
    input.maxLength = 2000;
    row.append(input);
    action('发布回复', () => ({ page: item.page_key, body: input.value.trim() }));
  }
  return row;
}

let last;
async function load(before) {
  msg.textContent = '';
  more.hidden = true;
  const state = filter.value;
  try {
    const rows = await api('comments?status=' + state + '&before=' + (before || ''));
    if (dashboard.hidden || state !== filter.value) return;
    if (!before) main.replaceChildren();
    main.append(...rows.map(render));
    last = rows.at(-1)?.id;
    more.hidden = rows.length < 30;
    if (!main.childElementCount) msg.textContent = '暂无留言';
  } catch (error) { msg.textContent = error.message; }
}

function table(container, headers, rows) {
  const el = element('table', '');
  const head = el.createTHead().insertRow();
  headers.forEach(label => head.append(element('th', label)));
  const body = el.createTBody();
  for (const values of rows) {
    const row = body.insertRow();
    values.forEach(value => row.append(element('td', value)));
  }
  container.append(el);
}
async function refresh() {
  load();
  try {
    const { daily, posts } = await api('stats');
    if (dashboard.hidden) return;
    stats.replaceChildren();
    table(stats, ['日期（北京时间）', '全站浏览', '独立访客'],
      daily.map(row => [row.day, row.views, row.visitors]));
    table(stats, ['文章', '浏览', '有效阅读', '读到底', '累计点赞'],
      posts.map(row => [row.page_key, row.views, row.reads, row.finishes, row.likes]));
  } catch (error) { stats.textContent = error.message; }
}
filter.onchange = () => load();
more.onclick = () => load(last);
document.querySelector('#refresh').onclick = refresh;
window.addEventListener('pageshow', async () => {
  try {
    const session = await api('session');
    if (session) openDashboard(session);
    else lock();
  } catch (error) {
    lock(error.message);
  }
});
window.addEventListener('pagehide', () => lock());
document.addEventListener('visibilitychange', () => {
  if (!document.hidden && expiresAt && expiresAt <= Date.now()) lock('登录已过期，请重新登录。');
});
