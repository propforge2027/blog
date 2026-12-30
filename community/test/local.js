// 在 Node 内用真实 SQLite 执行迁移及 Worker 的原始 SQL，模拟 D1 返回结构。
import { DatabaseSync } from 'node:sqlite';
import { timingSafeEqual } from 'node:crypto';
import { readFileSync } from 'node:fs';

// 在本地补齐 Workers Web Crypto 的常量时间比较。
crypto.subtle.timingSafeEqual ??= timingSafeEqual;

export function database() {
  const db = new DatabaseSync(':memory:');
  db.exec(readFileSync(new URL('../migrations/0001_community.sql', import.meta.url), 'utf8'));
  return {
    prepare(sql) {
      const stmt = db.prepare(sql);
      const query = {
        bind(...params) {
          return {
            first: () => stmt.get(...params) || null,
            all: () => ({ results: stmt.all(...params) }),
            run: () => {
              const result = stmt.run(...params);
              return { meta: { changes: result.changes, last_row_id: result.lastInsertRowid } };
            }
          };
        }
      };
      return { ...query, ...query.bind() };
    },
    batch(queries) {
      db.exec('BEGIN');
      try {
        const results = queries.map(q => q.all());
        db.exec('COMMIT');
        return results;
      } catch (error) {
        db.exec('ROLLBACK');
        throw error;
      }
    }
  };
}

export function localEnv() {
  return { DB: database(), SITE_ORIGIN: 'http://127.0.0.1:1313', LOCAL_DEV: '1',
    AUTHOR_NAME: '岛主', AUTHOR_EMAIL: 'owner@example.org', ADMIN_PASSWORD: crypto.randomUUID() };
}
