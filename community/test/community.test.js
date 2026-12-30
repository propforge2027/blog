import test from 'node:test';
import assert from 'node:assert/strict';
import worker from '../src/index.js';
import { localEnv } from './local.js';

function setup(env = localEnv()) {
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
    const response = await worker.fetch(req, env, { waitUntil: () => {} });
    assert.equal(response.status, code, path + ' ' + code);
    return response.ok && response.json();
  };
}
const article = '/posts/2026/';
const comment = { page: article, name: '岛民', email: 'guest@example.org', body: '<b>你好</b>' };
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
