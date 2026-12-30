import { SignJWT, jwtVerify } from 'jose';
import { fail, local } from './common.js';

const lifetime = 8 * 60 * 60;
const encoder = new TextEncoder();
const digest = value => crypto.subtle.digest('SHA-256', encoder.encode(value));

// 只有本地预览使用 HTTP。线上要求 HTTPS 且 Cookie 仅属于当前主机。
function sessionCookie(name, preview, token) {
  const scope = preview ? 'Path=/admin/' : 'Path=/; Secure';
  return name + token + '; ' + scope + '; HttpOnly; SameSite=Strict; Max-Age=' + (token ? lifetime : 0);
}

export async function authenticate(request, env, headers, readJson) {
  const { pathname, origin, protocol } = new URL(request.url);
  const preview = local(request, env);
  const name = preview ? 'preview_admin=' : '__Host-isle_admin=';
  if (!preview && protocol !== 'https:') fail(403);
  if (request.method === 'POST') {
    if (request.headers.get('Origin') !== origin) fail(403);
    if (pathname === '/admin/api/logout') {
      headers.set('Set-Cookie', sessionCookie(name, preview, ''));
      return { ok: true };
    }
  }

  const login = pathname === '/admin/api/login' && request.method === 'POST';
  const cookie = request.headers.get('Cookie')?.split(/;\s*/).find(entry => entry.startsWith(name));
  if (!login && !cookie) fail(401);
  const secret = env.ADMIN_PASSWORD;
  if (typeof secret !== 'string' || secret.trim().length < 16) fail(503);
  const key = new Uint8Array(await digest('isle-admin-session:' + secret));

  if (login) {
    const ip = request.headers.get('CF-Connecting-IP');
    if (!preview && !env.LOGIN_LIMIT) fail(503);
    if (env.LOGIN_LIMIT && !(await env.LOGIN_LIMIT.limit({ key: ip || 'unknown' })).success) fail(429);
    const { password } = await readJson(request);
    if (typeof password !== 'string') fail(401);
    const [attempt, expected] = await Promise.all([digest(password), digest(secret)]);
    if (!crypto.subtle.timingSafeEqual(attempt, expected)) fail(401);
    const expiresAt = Math.floor(Date.now() / 1000) + lifetime;
    const token = await new SignJWT({}).setProtectedHeader({ alg: 'HS256' })
      .setSubject('admin').setAudience(origin).setIssuedAt().setExpirationTime(expiresAt).sign(key);
    headers.set('Set-Cookie', sessionCookie(name, preview, token));
    return { expiresAt };
  }

  try {
    const { payload } = await jwtVerify(cookie.slice(name.length), key, {
      algorithms: ['HS256'], audience: origin, subject: 'admin', maxTokenAge: lifetime, requiredClaims: ['exp']
    });
    if (pathname === '/admin/api/session' && request.method === 'GET') return { expiresAt: payload.exp };
  } catch {
    fail(401);
  }
}
