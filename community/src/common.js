export function fail(status) {
  throw new Response(null, { status });
}

export function text(value, limit, optional = false) {
  if (typeof value !== 'string' || value.length > limit || (!optional && !value.trim())) fail(400);
  return value.trim();
}

export function pageKey(key) {
  if (key === 'guestbook' || (typeof key === 'string' && key.length <= 260 && !key.startsWith('//') &&
      /^\/(?:[\p{L}\p{N}_%-][\p{L}\p{N}_%.~-]*\/)*$/u.test(key))) return key;
  fail(400);
}

export function statement(env, sql, ...args) {
  const query = env.DB.prepare(sql);
  return args.length ? query.bind(...args) : query;
}

export function local(request, env) {
  return env.LOCAL_DEV === '1' && ['127.0.0.1', 'localhost'].includes(new URL(request.url).hostname);
}

export function day() {
  return new Date(Date.now() + 8 * 3600000).toISOString().slice(0, 10);
}
