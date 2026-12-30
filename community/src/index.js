import { authenticate } from './auth.js';
import { fail, pageKey, statement } from './common.js';
import { list, moderate, submit } from './comments.js';
import { notify } from './mail.js';
import { report, track } from './stats.js';

async function json(request) {
  if (!request.headers.get('Content-Type')?.startsWith('application/json')) fail(415);
  if (Number(request.headers.get('Content-Length')) > 16384) fail(413);
  const raw = await request.text();
  if (raw.length > 16384) fail(413);
  const data = JSON.parse(raw);
  if (!data || Array.isArray(data) || typeof data !== 'object') fail(400);
  return data;
}

async function route(request, env, ctx, headers) {
  const url = new URL(request.url);
  const path = url.pathname;
  const method = request.method;
  if (path.startsWith('/admin/api/')) {
    const response = await authenticate(request, env, headers, json);
    if (response) return response;
    if (method === 'GET' && path === '/admin/api/stats') return report(env);
    if (path !== '/admin/api/comments') fail(404);
    if (method === 'GET') {
      const state = url.searchParams.get('status') || 'pending';
      const before = Number(url.searchParams.get('before')) || Number.MAX_SAFE_INTEGER;
      if (!['approved', 'hidden', 'pending'].includes(state)) fail(400);
      return (await statement(env, `SELECT c.id,c.page_key,c.nickname,c.body,c.status,c.created_at,
        c.floor,p.nickname AS reply_to,p.body AS original FROM comments c
        LEFT JOIN comments p ON c.parent_id=p.id WHERE c.status=? AND c.id<? ORDER BY c.id DESC LIMIT 30`,
        state, before).all()).results;
    }
    if (method !== 'POST') fail(405);
    const data = await json(request);
    if (!Number.isSafeInteger(data.id) || ('body' in data && !data.body)) fail(400);
    const reply = data.body ? await submit(request, env, { ...data, parent: data.id }, true)
      : await moderate(env, data.id, data.status);
    if (reply) notify(ctx, env, reply, url.origin);
    return { ok: true };
  }

  const origin = request.headers.get('Origin');
  if (!env.SITE_ORIGIN || (origin && origin !== env.SITE_ORIGIN)) fail(403);
  if (method === 'OPTIONS') return null;
  const ip = request.headers.get('CF-Connecting-IP');
  if (ip && env.LIMIT && !(await env.LIMIT.limit({ key: ip })).success) fail(429);
  if (method === 'GET' && path === '/api/comments') {
    const before = Number(url.searchParams.get('before')) || Number.MAX_SAFE_INTEGER;
    if (!Number.isSafeInteger(before) || before < 1) fail(400);
    return list(env, pageKey(url.searchParams.get('page')), before);
  }
  if (method !== 'POST' || !origin) fail(403);
  const data = await json(request);
  if (path === '/api/comments') {
    const comment = await submit(request, env, data);
    notify(ctx, env, comment, url.origin);
    return comment;
  }
  if (path === '/api/stats') return track(env, data);
  fail(404);
}

export default {
  async fetch(request, env, ctx) {
    const headers = new Headers({ 'Cache-Control': 'no-store', 'Vary': 'Origin' });
    if (new URL(request.url).pathname.startsWith('/api/') && env.SITE_ORIGIN) {
      headers.set('Access-Control-Allow-Origin', env.SITE_ORIGIN);
      headers.set('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');
      headers.set('Access-Control-Allow-Headers', 'Content-Type');
      headers.set('Access-Control-Max-Age', '600');
    }
    try {
      const result = await route(request, env, ctx, headers);
      return result === null ? new Response(null, { status: 204, headers }) : Response.json(result, { headers });
    } catch (error) {
      if (error instanceof Response) return new Response(null, { status: error.status, headers });
      if (error instanceof SyntaxError) return new Response(null, { status: 400, headers });
      console.error(error.message);
      return new Response(null, { status: 500, headers });
    }
  }
};
