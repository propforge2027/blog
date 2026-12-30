import { fail, pageKey, statement, text, local } from './common.js';

export function device(request) {
  const ua = request.headers.get('User-Agent') || '';
  const browser = [
    ['Edge', /Edg(?:A|iOS)?\/(\d+)/], ['Opera', /OPR\/(\d+)/],
    ['Firefox', /(?:Firefox|FxiOS)\/(\d+)/], ['Chrome', /(?:Chrome|CriOS)\/(\d+)/],
    ['Safari', /Version\/(\d+).*Safari/]
  ].map(([name, pattern]) => {
    const version = pattern.exec(ua)?.[1];
    return version && name + ' ' + version;
  }).find(Boolean);
  const os = /iPhone|iPad|iPod/.test(ua) ? 'iOS' :
    /Windows NT 10\.0/.test(ua) ? 'Windows 10/11' :
    /Windows/.test(ua) ? 'Windows' : /Android/.test(ua) ? 'Android' :
    /Mac OS X/.test(ua) ? 'macOS' : /Linux/.test(ua) ? 'Linux' : '';
  return [request.cf?.country || '', request.cf?.city || '', browser || '', os];
}

async function verify(request, env, token) {
  if (local(request, env)) return;
  if (!env.TURNSTILE_SECRET || !env.TURNSTILE_SITE_KEY || !token) fail(403);
  const response = await fetch('https://challenges.cloudflare.com/turnstile/v0/siteverify', {
    method: 'POST', headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ secret: env.TURNSTILE_SECRET, response: token,
      remoteip: request.headers.get('CF-Connecting-IP') || undefined })
  });
  const result = await response.json();
  if (!result.success || result.hostname !== new URL(env.SITE_ORIGIN).hostname ||
      result.action !== 'comment') fail(403);
}

export async function submit(request, env, data, author = false) {
  const page = pageKey(data.page);
  const body = text(data.body, 2000);
  const name = text(author ? env.AUTHOR_NAME : data.name, 40);
  const email = text(author ? env.AUTHOR_EMAIL || '' : data.email, 160, author).toLowerCase();
  const website = text(author ? env.SITE_ORIGIN : data.website || '', 240, true);
  const parent = data.parent ?? null;
  if ((email && !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) || data.trap ||
      (parent !== null && (!Number.isSafeInteger(parent) || parent <= 0)) ||
      (website && !URL.canParse(website))) fail(400);
  if (author && !parent) fail(400);
  if (website) {
    const url = new URL(website);
    if (url.username || url.password || !['http:', 'https:'].includes(url.protocol)) fail(400);
  }
  if (!author) {
    if (email === env.AUTHOR_EMAIL?.trim().toLowerCase() || name === env.AUTHOR_NAME) fail(409);
    await verify(request, env, data.token);
  }
  const hash = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(email || 'blog-author'));
  const avatar = Array.from(new Uint8Array(hash), byte => byte.toString(16).padStart(2, '0')).join('');
  // 在同一条写入中确认父评论公开且属于当前页，禁止跨文章挂回复。
  const result = await statement(env, `INSERT INTO comments
      (page_key, nickname, email, avatar_hash, website, body, is_author, status, notify_reply,
       country, city, browser, os, parent_id, root_id)
    SELECT ?,?,?,?,?,?,?,?,?,?,?,?,?,?,COALESCE(p.root_id,p.id)
    FROM (SELECT 1) LEFT JOIN published p ON p.id = ? AND p.page_key = ?
    WHERE (? IS NULL OR p.id IS NOT NULL)
      AND (? OR NOT EXISTS (SELECT 1 FROM comments WHERE avatar_hash=? AND created_at>unixepoch()-15))`,
    page, name, email, avatar, website, body, Number(author), author ? 'approved' : 'pending',
    Number(!!(email && data.notify && env.MAIL_FROM && env.RESEND_API_KEY)), ...device(request),
    parent, parent, page, parent, Number(author), avatar).run();
  if (!result.meta.changes) fail(409);
  return { id: result.meta.last_row_id, status: author ? 'approved' : 'pending' };
}

export async function list(env, page, before) {
  const roots = await statement(env, `SELECT id FROM comments WHERE page_key=? AND status='approved'
    AND root_id IS NULL AND id < ? ORDER BY id DESC LIMIT 11`, page, before).all();
  const ids = roots.results.slice(0, 10).map(row => row.id);
  const rows = await statement(env, `WITH levels AS (
      SELECT avatar_hash,COUNT(*) AS level FROM published GROUP BY avatar_hash
    )
    SELECT c.id,c.nickname,c.avatar_hash,c.website,c.body,c.floor,
    c.parent_id,c.root_id,p.nickname AS reply_to,c.is_author,c.created_at,c.country,c.city,c.browser,c.os,
    a.level
    FROM published c JOIN levels a ON a.avatar_hash=c.avatar_hash LEFT JOIN comments p ON p.id=c.parent_id
    WHERE c.page_key=? AND COALESCE(c.root_id,c.id) IN (SELECT value FROM json_each(?))
    ORDER BY COALESCE(c.root_id,c.id) DESC,c.id`, page, JSON.stringify(ids)).all();
  const counts = await statement(env, `SELECT COALESCE(SUM(count),0) AS total,
    COALESCE(MAX(CASE WHEN page_key=? THEN count END),0) AS count FROM comment_totals`, page).first();
  return { ...counts, comments: rows.results, next: roots.results.length > 10 ? ids.at(-1) : null,
    siteKey: env.TURNSTILE_SITE_KEY || '', mail: !!(env.MAIL_FROM && env.RESEND_API_KEY) };
}

export async function moderate(env, id, status) {
  if (!['approved', 'hidden'].includes(status)) fail(400);
  // 已分配的楼层永远保留；唯一约束和单条 UPDATE 避免并发重号。
  const row = await statement(env, `UPDATE comments AS target SET status=?,
      floor=CASE WHEN ?='approved' AND parent_id IS NULL AND floor IS NULL THEN
        (SELECT COALESCE(MAX(floor),0)+1 FROM comments WHERE page_key=target.page_key)
        ELSE floor END
    WHERE id=? AND status<>? RETURNING id, parent_id, page_key`, status, status, id, status).first();
  return status === 'approved' ? row : null;
}

export async function notify(env, reply) {
  if (!reply?.parent_id || !env.RESEND_API_KEY || !env.MAIL_FROM) return;
  const to = await statement(env, `SELECT p.email FROM published p WHERE p.id=? AND p.notify_reply=1
    AND EXISTS (SELECT 1 FROM published WHERE id=? AND email<>p.email)`,
    reply.parent_id, reply.id).first();
  if (!to) return;
  const url = new URL(reply.page_key === 'guestbook' ? '/about/' : reply.page_key, env.SITE_ORIGIN);
  const result = await fetch('https://api.resend.com/emails', {
    method: 'POST',
    headers: { Authorization: 'Bearer ' + env.RESEND_API_KEY, 'Content-Type': 'application/json',
      'Idempotency-Key': 'comment-' + reply.id },
    body: JSON.stringify({ from: env.MAIL_FROM, to: [to.email], subject: '你的留言有了新回复',
      text: '有人回复了你的留言，点击查看：' + url.href + '#comments' })
  });
  if (!result.ok) console.error('Reply notification failed', reply.id, result.status);
}
