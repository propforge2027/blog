import test from 'node:test';
import assert from 'node:assert/strict';
import worker from '../src/index.js';
import { localEnv } from './local.js';

const origin = 'https://comments.example.org';
function setup() {
  const env = { ...localEnv(), LOGIN_LIMIT: { limit: async () => ({ success: true }) } };
  const call = (path, { data, cookie, site = origin, host = origin } = {}) => {
    const headers = new Headers();
    if (cookie) headers.set('Cookie', cookie);
    if (data) {
      headers.set('Origin', site);
      headers.set('Content-Type', 'application/json');
      headers.set('CF-Connecting-IP', '192.0.2.1');
    }
    return worker.fetch(new Request(host + '/admin/api/' + path, {
      method: data ? 'POST' : 'GET', headers, body: JSON.stringify(data)
    }), env, { waitUntil: promise => promise.catch(assert.fail) });
  };
  const login = () => call('login', { data: { password: env.ADMIN_PASSWORD } });
  return { env, call, login };
}

test('未配置或弱密码时拒绝登录，跨域请求被拒绝，登录受专用限流保护', async () => {
  const { env, call, login } = setup();
  assert.equal((await call('stats')).status, 401);
  assert.equal((await call('comments', { host: 'http://127.0.0.1:8787' })).status, 401);
  assert.equal((await call('login', { site: env.SITE_ORIGIN, data: { password: env.ADMIN_PASSWORD } })).status, 403);
  assert.equal((await call('login', { data: { password: 'wrong' } })).status, 401);
  env.LOGIN_LIMIT.limit = async ({ key }) => {
    assert.equal(key, '192.0.2.1');
    return { success: false };
  };
  assert.equal((await login()).status, 429);
  delete env.ADMIN_PASSWORD;
  assert.equal((await login()).status, 503);
  env.ADMIN_PASSWORD = '123456';
  assert.equal((await login()).status, 503);
});

test('会话限时、绑定域名、拒绝伪造和跨站操作，退出清除 Cookie，改密立即失效', async () => {
  const { env, call, login } = setup();
  const response = await login();
  assert.equal(response.status, 200);
  const header = response.headers.get('Set-Cookie');
  assert.match(header, /^__Host-/);
  for (const flag of ['HttpOnly','Secure','SameSite=Strict','Path=/','Max-Age=28800']) {
    assert.ok(header.includes(flag));
  }
  assert.equal(response.headers.get('Cache-Control'), 'no-store');
  assert.ok(!(await response.text()).includes(env.ADMIN_PASSWORD));
  const cookie = header.split(';')[0];
  assert.equal((await call('comments', { cookie })).status, 200);
  assert.equal((await call('stats', { cookie })).status, 200);
  assert.equal((await call('stats', { cookie: cookie + 'xx' })).status, 401);
  assert.equal((await call('stats', { cookie, host: 'https://other.example.org' })).status, 401);
  assert.equal((await call('comments', { cookie, data: { id: 1, status: 'approved' }, site: env.SITE_ORIGIN })).status, 403);
  const stats = await call('stats', { cookie });
  assert.ok(!stats.headers.has('Access-Control-Allow-Origin'));
  const { expiresAt } = await (await call('session', { cookie })).json();
  assert.ok(expiresAt * 1000 > Date.now());
  const logout = await call('logout', { cookie, data: {} });
  assert.equal(logout.status, 200);
  assert.match(logout.headers.get('Set-Cookie'), /Max-Age=0/);
  env.ADMIN_PASSWORD = crypto.randomUUID();
  assert.equal((await call('stats', { cookie })).status, 401);
});

test('8 小时后服务端拒绝旧 Cookie', async t => {
  const { call, login } = setup();
  const cookie = (await login()).headers.get('Set-Cookie').split(';')[0];
  t.mock.timers.enable({ apis: ['Date'], now: Date.now() });
  t.mock.timers.tick(8 * 3600000);
  assert.equal((await call('stats', { cookie })).status, 401);
});

test('只设置密码和博主昵称就能在审核后回复', async () => {
  const { env, call, login } = setup();
  delete env.AUTHOR_EMAIL;
  const cookie = (await login()).headers.get('Set-Cookie').split(';')[0];
  const post = req => worker.fetch(new Request('http://127.0.0.1:8787/api/comments', {
    headers: { Origin: env.SITE_ORIGIN, 'Content-Type': 'application/json' },
    method: 'POST', body: JSON.stringify(req)
  }), env);
  const { id } = await (await post({ page: 'guestbook', name: '访客', body: '你好', email: 'reader@example.org' })).json();
  assert.equal((await call('comments', { cookie, data: { id, status: 'approved' } })).status, 200);
  assert.equal((await call('comments', { cookie, data: { id, page: 'guestbook', body: '收到' } })).status, 200);
  const item = await env.DB.prepare('SELECT is_author, status FROM comments WHERE parent_id=?').bind(id).first();
  assert.equal(item.is_author, 1);
  assert.equal(item.status, 'approved');
});
