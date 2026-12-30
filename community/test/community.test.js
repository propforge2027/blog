import test from 'node:test';
import assert from 'node:assert/strict';
import worker from '../src/index.js';
import { localEnv } from './local.js';

function setup(env = localEnv(), background = []) {
  const origin = 'http://127.0.0.1:8787';
  let cookie;
  return async (path, data, code = 200, referer, host = origin) => {
    if (path.startsWith('/admin/') && !cookie && host === origin && !referer && code === 200) {
      const login = await worker.fetch(new Request(origin + '/admin/api/login', {
        method: 'POST', headers: { Origin: origin, 'Content-Type': 'application/json' },
        body: JSON.stringify({ password: env.ADMIN_PASSWORD })
      }), env);
      assert.equal(login.status, 200);
      cookie = login.headers.get('Set-Cookie').split(';')[0];
    }
    const headers = { 'Origin': referer || (path.startsWith('/admin') ? origin : env.SITE_ORIGIN),
      'User-Agent': 'Mozilla/5.0 (Windows NT 10.0) Chrome/155.0 Edg/155.0' };
    if (cookie && path.startsWith('/admin/')) headers.Cookie = cookie;
    const req = new Request(host + path, data ?
      { method: 'POST', headers: { ...headers, 'Content-Type': 'application/json' }, body: JSON.stringify(data) } : { headers });
    const response = await worker.fetch(req, env, { waitUntil: job => background.push(job) });
    assert.equal(response.status, code, path + ' ' + code);
    return response.ok && response.json();
  };
}
const article = '/posts/2026/';
const comment = { page: article, name: '岛民', email: 'guest@example.org', body: '<b>你好</b>' };

function mockMail(t) {
  const env = { ...localEnv(), MAIL_FROM: 'comments@notify.example.org', ADMIN_EMAIL: 'admin@example.org' };
  const jobs = [];
  const api = setup(env, jobs);
  const sent = [];
  t.mock.method(globalThis, 'fetch', async (url, options) => {
    sent.push({ url, key: options.headers['Idempotency-Key'], ...JSON.parse(options.body) });
    return Response.json({ id: 'test' });
  });
  const flush = async () => Promise.all(jobs.splice(0));
  const admin = data => api('/admin/api/comments', data);
  return { env, api, sent, flush, admin };
}

test('访客直接回复通过审核后才通知订阅人，也保留博主直接回复通知', async t => {
  const { env, api, sent, flush, admin } = mockMail(t);
  assert.equal((await api('/api/comments?page=guestbook')).mail, false);
  env.RESEND_API_KEY = 'test-only';
  assert.equal((await api('/api/comments?page=guestbook')).mail, true);
  const root = await api('/api/comments', { ...comment, page: 'guestbook', notify: true });
  await flush();
  assert.equal(root.status, 'pending');
  assert.equal(sent.length, 1);
  assert.equal(sent[0].url, 'https://api.resend.com/emails');
  assert.deepEqual(sent[0].to, [env.ADMIN_EMAIL]);
  assert.ok(sent[0].text.includes('http://127.0.0.1:8787/admin/'));
  assert.ok(!sent[0].text.includes(comment.email) && !sent[0].text.includes(comment.body));
  assert.match(sent[0].html, /博客有新留言待审核/);
  assert.match(sent[0].html, /Review comment/);
  assert.match(sent[0].html, /href="http:\/\/127\.0\.0\.1:8787\/admin\/"/);
  assert.ok(!sent[0].html.includes(comment.email) && !sent[0].html.includes(comment.body));
  assert.ok(!sent[0].html.includes('&lt;b&gt;你好&lt;/b&gt;'));
  assert.match(sent[0].text, /A new comment is awaiting review/);
  await admin({ id: root.id, status: 'approved' });
  const visitorReply = await api('/api/comments', { ...comment, page: 'guestbook', email: 'second@example.org', parent: root.id });
  await flush();
  assert.deepEqual(sent.map(mail => mail.to), [[env.ADMIN_EMAIL], [env.ADMIN_EMAIL]]);
  await admin({ id: visitorReply.id, status: 'approved' });
  await flush();
  assert.deepEqual(sent[2].to, [comment.email]);
  assert.equal(sent[2].subject, '你的留言有了新回复');
  assert.ok(sent[2].text.includes('/about/#comments'));
  assert.match(sent[2].html, /Someone replied to your comment/);
  assert.ok(sent[2].html.includes('&lt;b&gt;你好&lt;/b&gt;'));
  assert.ok(!sent[2].html.includes(comment.body));
  assert.ok(sent[2].text.includes(comment.body));
  assert.match(sent[2].text, /View reply/);
  assert.ok(!JSON.stringify(sent[2]).includes('second@example.org'));
  await admin({ id: visitorReply.id, page: 'guestbook', body: '谢谢你的留言。' });
  await flush();
  assert.equal(sent.length, 3); // 被博主回复的访客未勾选通知
  await admin({ id: root.id, page: 'guestbook', body: '欢迎来访。' });
  await flush();
  assert.equal(sent.length, 4);
  assert.deepEqual(sent[3].to, [comment.email]);
  assert.equal(sent[3].subject, '博主回复了你的留言');
  assert.equal(sent[3].from, env.MAIL_FROM);
  assert.match(sent[3].html, /The blog author replied to your comment/);
  assert.match(sent[3].html, /欢迎来访。/);
  for (const mail of sent) {
    assert.ok(mail.html.includes('src="' + env.SITE_ORIGIN + '/apple-touch-icon.png"'));
    assert.ok(mail.html.includes(mail.subject) && mail.text.includes(mail.subject));
    assert.ok(mail.html.includes('lang="en"'));
    assert.ok(mail.text.includes('Shengyu'));
  }
  assert.ok(sent[3].text.includes('/about/#comments'));
  assert.ok(!JSON.stringify(sent[3]).includes(env.ADMIN_EMAIL));
  assert.equal(new Set(sent.map(mail => mail.key)).size, 4);
  assert.equal((await api('/api/comments?page=guestbook')).count, 4);
});

test('楼中楼只通知直接父留言，重复通过、隐藏后恢复和同邮箱自回均不重发', async t => {
  const { env, api, sent, flush, admin } = mockMail(t);
  env.RESEND_API_KEY = 'test-only';
  const submit = (email, parent, notify = true) => api('/api/comments', { ...comment, email, parent, notify });
  const approve = id => admin({ id, status: 'approved' });
  const hide = id => admin({ id, status: 'hidden' });
  const recipients = async () => {
    await flush();
    return sent.filter(mail => mail.to[0] !== env.ADMIN_EMAIL).map(mail => mail.to);
  };
  const a = await submit('a@example.org');
  await approve(a.id);
  const b = await submit('b@example.org', a.id);
  await approve(b.id);
  const c = await submit('c@example.org', b.id, false);
  await flush();
  sent.length = 0;
  await Promise.all([approve(c.id), approve(c.id)]);
  assert.deepEqual(await recipients(), [['b@example.org']]);
  assert.ok(sent[0].text.includes(article + '#comments'));
  assert.ok(sent[0].html.includes(article + '#comments'));
  await hide(c.id);
  await approve(c.id);
  const d = await submit('d@example.org', c.id);
  await approve(d.id); // C 没有订阅；A、B 也不应收到 D 的回复。
  // 模拟 B 在发言冷却期过后回复自己。
  await env.DB.prepare('UPDATE comments SET created_at=created_at-60 WHERE id=?').bind(b.id).run();
  const self = await submit('B@example.org', b.id);
  await approve(self.id);
  const rejected = await submit('spam@example.org', b.id);
  await hide(rejected.id);
  const underHidden = await submit('last@example.org', b.id);
  await hide(a.id);
  await approve(underHidden.id);
  assert.deepEqual(await recipients(), [['b@example.org']]);
});

test('回复邮件只预览已公开的前 160 个字符，转义 HTML 并保留换行', async t => {
  const { env, api, sent, flush, admin } = mockMail(t);
  env.RESEND_API_KEY = 'test-only';
  const root = await api('/api/comments', { ...comment, notify: true });
  await admin({ id: root.id, status: 'approved' });
  await flush();
  const body = '<img src=x onerror="bad()">&\n' + '🙂'.repeat(180) + '不显示这段';
  await admin({ id: root.id, page: article, body });
  await flush();
  const { text, html } = sent.at(-1);
  assert.ok(html.includes('&lt;img src=x onerror=&quot;bad()&quot;&gt;&amp;<br>'));
  assert.ok(!html.includes('<img src=x'));
  assert.match(html, /🙂…<\/blockquote>/);
  assert.ok(!html.includes('不显示这段') && !text.includes('不显示这段'));
  assert.ok(!html.includes('�') && !text.includes('�'));
});

test('发信失败时留言仍进待审核，第二次提交被拒绝时不会再发通知', async t => {
  const env = { ...localEnv(), MAIL_FROM: 'comments@notify.example.org',
    ADMIN_EMAIL: 'admin@example.org', RESEND_API_KEY: 'test-only' };
  const jobs = [];
  const api = setup(env, jobs);
  const failure = t.mock.method(console, 'error', () => {});
  const send = t.mock.method(globalThis, 'fetch', async () => { throw new Error('offline'); });
  const saved = await api('/api/comments', comment);
  await Promise.all(jobs);
  assert.equal(failure.mock.callCount(), 1);
  await api('/api/comments', comment, 409);
  assert.equal(send.mock.callCount(), 1);
  assert.equal((await api('/admin/api/comments'))[0].id, saved.id);
});
const view = { page: article, visitor: crypto.randomUUID(), event: 'view', article: true, pages: [article] };

test('PV 全站累加，UV 跨页面去重，点赞幂等，阅读与点赞不增加 PV', async () => {
  const api = setup();
  const track = extra => api('/api/stats', { ...view, ...extra });
  const first = await track();
  assert.deepEqual([first.siteViews, first.views, first.visitors], [1, 1, 1]);
  const second = await track({ page: '/', article: false });
  assert.deepEqual([second.siteViews, second.views, second.visitors], [2, 1, 1]);
  const third = await track({ visitor: crypto.randomUUID() });
  assert.deepEqual([third.siteViews, third.views, third.visitors], [3, 2, 2]);
  await track({ event: 'like', liked: true });
  assert.equal((await track({ event: 'like', liked: true })).likes, 1);
  assert.equal((await track()).liked, 1);
  assert.equal((await track({ event: 'like', liked: false })).likes, 0);
  await track({ event: 'read' });
  await track({ event: 'finish' });
  const { daily, posts } = await api('/admin/api/stats');
  assert.equal(daily[0].views, 4);
  assert.deepEqual([posts[0].reads, posts[0].finishes, posts[0].views], [1, 1, 3]);
});

test('审核、独立楼号、隐藏整串回复、公开字段及统计', async () => {
  const api = setup();
  const submit = data => api('/api/comments', { ...comment, ...data });
  const list = () => api('/api/comments?page=' + article);
  const change = (id, status) => api('/admin/api/comments', { id, status });
  const root = await submit();
  assert.equal((await list()).count, 0);
  assert.equal((await api('/admin/api/comments'))[0].id, root.id);
  await change(root.id, 'approved');
  const reply = await submit({ email: 'new@example.org', parent: root.id });
  await change(reply.id, 'approved');
  await api('/admin/api/comments', { id: reply.id, page: article, body: '谢谢！' });
  const book = await submit({ email: 'other@example.org', page: 'guestbook' });
  await change(book.id, 'approved');
  const other = await submit({ email: 'second@example.org' });
  await change(other.id, 'approved');
  const result = await list();
  assert.equal(result.total, 5);
  assert.equal(result.count, 4);
  assert.deepEqual(result.comments.map(c => c.floor), [2, 1, null, null]);
  assert.equal(result.comments.at(-1).is_author, 1);
  assert.equal(result.comments[1].browser, 'Edge 155');
  assert.ok(!JSON.stringify(result).includes('@example.org'));
  assert.equal((await api('/api/comments?page=guestbook')).comments[0].floor, 1);
  await change(root.id, 'hidden');
  const stats = await api('/api/stats', view);
  assert.equal(stats.siteComments, 2);
  assert.equal(stats.counts[article], 1);
  await change(root.id, 'approved');
  assert.equal((await list()).comments[1].floor, 1);
  await api('/api/comments', { ...comment, page: 'guestbook', email: 'x@y.com', parent: root.id }, 409);
});

test('管理员、验证、请求来源和网址校验', async () => {
  const api = setup();
  await api('/admin/api/comments', null, 401, undefined, 'https://example.org');
  await api('/admin/api/comments', { id: 1, status: 'approved' }, 403, 'https://example.org');
  await api('/api/comments', comment, 403, undefined, 'https://example.org');
  await api('/api/comments', comment, 403, 'https://example.org');
  await api('/api/comments', { ...comment, website: 'javascript:alert(1)' }, 400);
  await api('/api/comments', { ...comment, name: '岛主' }, 409);
  await api('/api/stats', { ...view, page: '@site' }, 400);
  await api('/api/stats', { ...view, pages: 'invalid' }, 400);
});

test('留言按楼分页，翻页时新增的楼层不会挤走旧回复', async () => {
  const api = setup();
  for (let i = 1; i <= 11; i++) {
    const item = await api('/api/comments', { ...comment, email: 'test' + i + '@example.org' });
    await api('/admin/api/comments', { id: item.id, status: 'approved' });
  }
  const url = '/api/comments?page=' + article;
  const first = await api(url);
  assert.equal(first.comments.length, 10);
  assert.equal(first.comments.at(-1).floor, 2);
  await api('/admin/api/comments', { id: 1, page: article, body: '回复第一楼' });
  const second = await api(url + '&before=' + first.next);
  assert.deepEqual(second.comments.map(row => row.floor), [1, null]);
  assert.equal(second.next, null);
  assert.equal(second.count, 12);
});

test('跨过北京时间零点，同一浏览器重新计入 UV，空缺日期补零', async t => {
  const api = setup();
  t.mock.timers.enable({ apis: ['Date'], now: Date.UTC(2026, 1, 1, 15, 59) });
  await api('/api/stats', view);
  t.mock.timers.setTime(Date.UTC(2026, 1, 1, 16, 0));
  const current = await api('/api/stats', view);
  assert.equal(current.visitors, 1);
  t.mock.timers.setTime(Date.UTC(2026, 1, 4));
  await api('/api/stats', view);
  const { daily } = await api('/admin/api/stats');
  assert.equal(daily.length, 30);
  assert.deepEqual(daily.slice(0, 4).map(row => row.visitors), [1,0,1,1]);
});
