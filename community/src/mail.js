import { statement } from './common.js';
import { reviewMail, replyMail } from './mail-template.js';

export function mailEnabled(env) {
  return !!(env.MAIL_FROM && env.RESEND_API_KEY);
}

// 待审留言提醒博主；博主和访客的回复在公开时走同一套收件人检查。
export function notify(ctx, env, comment, origin) {
  if (!mailEnabled(env)) return;
  const pending = comment.status === 'pending';
  if (pending && !env.ADMIN_EMAIL) return;
  const job = pending ? alertOwner(env, comment.id, origin) : alertReader(env, comment.id);
  ctx.waitUntil(job.catch(() => console.error('Comment mail failed', comment.id)));
}

async function alertOwner(env, id, origin) {
  // 未审核内容只在后台展示，避免把访客输入的链接或联系方式转进邮件。
  const link = new URL('/admin/', origin);
  return send(env, 'review-' + id, env.ADMIN_EMAIL, reviewMail(env.SITE_ORIGIN, link, id));
}

async function alertReader(env, id) {
  // 只使用数据库里直接父留言的订阅信息，隐藏的楼层和未公开的回复均不会触发。
  const row = await statement(env, `SELECT p.email,c.page_key,c.is_author,c.body FROM published c
    JOIN published p ON p.id=c.parent_id
    WHERE c.id=? AND p.is_author=0 AND p.notify_reply=1
      AND p.email<>'' AND p.email<>c.email`, id).first();
  if (!row) return;
  const link = new URL(row.page_key === 'guestbook' ? '/about/' : row.page_key, env.SITE_ORIGIN);
  link.hash = 'comments';
  return send(env, 'comment-' + id, row.email, replyMail(env.SITE_ORIGIN, link, row));
}

async function send(env, key, recipient, message) {
  const response = await fetch('https://api.resend.com/emails', {
    method: 'POST',
    headers: {
      Authorization: 'Bearer ' + env.RESEND_API_KEY,
      'Content-Type': 'application/json',
      'Idempotency-Key': key
    },
    body: JSON.stringify({ from: env.MAIL_FROM, to: [recipient], ...message })
  });
  if (!response.ok) console.error('Resend rejected comment mail', key, response.status);
}
