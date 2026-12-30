// workerd 无法启动时的回环预览。会话数据库仅驻留内存。
import { createServer } from 'node:http';
import { readFileSync } from 'node:fs';
import worker from '../src/index.js';
import { localEnv } from './local.js';

const env = localEnv();
console.log('仅本次内存预览有效的随机登录密码：' + env.ADMIN_PASSWORD);
const origin = 'http://127.0.0.1:8787';
const assets = new Map([
  ['/admin/', ['index.html', 'text/html']],
  ['/admin/panel.css', ['panel.css', 'text/css']],
  ['/admin/panel.js', ['panel.js', 'application/javascript']]
]);

createServer(async (req, res) => {
  if (req.headers.host !== '127.0.0.1:8787') return res.writeHead(403).end();
  if (req.url === '/admin') return res.writeHead(302, { Location: '/admin/' }).end();
  const asset = assets.get(req.url.split('?')[0]);
  if (asset) {
    res.setHeader('Content-Type', asset[1] + '; charset=utf-8');
    return res.end(readFileSync(new URL('../public/admin/' + asset[0], import.meta.url)));
  }
  if (!req.url.startsWith('/') || req.url.startsWith('//')) return res.writeHead(400).end();
  let raw = '';
  req.setEncoding('utf8');
  for await (const chunk of req) {
    raw += chunk;
    if (raw.length > 16384) return res.writeHead(413).end();
  }
  const request = new Request(origin + req.url, { headers: req.headers, method: req.method, body: raw || undefined });
  const response = await worker.fetch(request, env, { waitUntil: promise => promise.catch(console.error) });
  res.writeHead(response.status, Object.fromEntries(response.headers));
  res.end(await response.text());
}).listen(8787, '127.0.0.1', () => console.log('本地管理端 ' + origin + '/admin/'));
