import { day, fail, pageKey, statement } from './common.js';

const sum = 'SELECT COALESCE(SUM(views),0) FROM daily_stats WHERE page_key=?';
const likes = `SELECT (SELECT COUNT(*) FROM post_likes WHERE page_key=?) +
  COALESCE((SELECT legacy_likes FROM daily_stats WHERE page_key=? AND day='legacy'),0) AS likes`;

export async function track(env, data) {
  const page = pageKey(data.page);
  const today = day();
  const visitor = data.visitor;
  if (typeof visitor !== 'string' || !/^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/.test(visitor)) fail(400);
  const sql = (query, ...args) => statement(env, query, ...args);
  if (data.event === 'view') {
    // 同一次访问只发一个请求，全站与当前页在同一个 D1 事务里累加。
    const hash = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(today + visitor));
    const queries = [
      sql(`INSERT INTO daily_stats(page_key,day,views) VALUES('@site',?,1),(?,?,1)
        ON CONFLICT(page_key,day) DO UPDATE SET views=views+1`, today, page, today),
      sql('INSERT OR IGNORE INTO daily_visitors(day,visitor) VALUES(?,?)', today, hash),
      sql(`SELECT (${sum}) AS siteViews, (${sum}) AS views,
        (SELECT visitors FROM daily_stats WHERE page_key='@site' AND day=?) AS visitors,
        (SELECT COALESCE(SUM(count),0) FROM comment_totals) AS siteComments`, '@site', page, today)
    ];
    if (data.article) {
      queries.push(sql(likes + ', EXISTS(SELECT 1 FROM post_likes WHERE page_key=? AND visitor=?) AS liked',
        page, page, page, visitor));
    }
    if (data.pages != null && !Array.isArray(data.pages)) fail(400);
    if (data.pages?.length) {
      if (data.pages.length > 200) fail(400);
      const keys = JSON.stringify(data.pages.map(pageKey));
      queries.push(sql(`SELECT page_key,count FROM comment_totals
        WHERE page_key IN (SELECT value FROM json_each(?))`, keys));
    }
    const results = await env.DB.batch(queries);
    const counts = data.pages?.length ? results.at(-1).results : [];
    return { ...results[2].results[0], ...(data.article ? results[3].results[0] : {}),
      counts: Object.fromEntries(counts.map(row => [row.page_key, row.count])) };
  }
  if (data.event === 'like') {
    if (typeof data.liked !== 'boolean') fail(400);
    const [, result] = await env.DB.batch([
      sql(data.liked ? 'INSERT OR IGNORE INTO post_likes(page_key,visitor) VALUES(?,?)' :
        'DELETE FROM post_likes WHERE page_key=? AND visitor=?', page, visitor),
      sql(likes, page, page)
    ]);
    return { likes: result.results[0].likes, liked: data.liked };
  }
  if (data.event !== 'read' && data.event !== 'finish') fail(400);
  const field = data.event === 'read' ? 'reads' : 'finishes';
  await sql(`INSERT INTO daily_stats(page_key,day,${field}) VALUES(?,?,1)
    ON CONFLICT(page_key,day) DO UPDATE SET ${field}=${field}+1`, page, today).run();
  return { ok: true };
}

export async function report(env) {
  const today = day();
  const [daily, posts] = await env.DB.batch([
    statement(env, `WITH RECURSIVE days(day) AS (
      SELECT ? UNION ALL SELECT date(day,'-1 day') FROM days WHERE day>date(?,'-29 days')
    ) SELECT days.day,COALESCE(s.views,0) AS views,COALESCE(s.visitors,0) AS visitors
      FROM days LEFT JOIN daily_stats s ON s.page_key='@site' AND s.day=days.day
      ORDER BY days.day DESC`, today, today),
    statement(env, `SELECT page_key,SUM(views) AS views,SUM(reads) AS reads,SUM(finishes) AS finishes,
      (SELECT COUNT(*) FROM post_likes l WHERE l.page_key=d.page_key) +
      COALESCE((SELECT legacy_likes FROM daily_stats s WHERE s.page_key=d.page_key AND s.day='legacy'),0) AS likes
      FROM daily_stats d WHERE page_key LIKE '/posts/%/' AND day>=date(?,'-29 days')
      GROUP BY page_key ORDER BY views DESC LIMIT 30`, today)
  ]);
  return { daily: daily.results, posts: posts.results };
}
