CREATE TABLE comments (
  id INTEGER PRIMARY KEY,
  page_key TEXT NOT NULL,
  parent_id INTEGER REFERENCES comments(id),
  root_id INTEGER REFERENCES comments(id),
  floor INTEGER,
  nickname TEXT NOT NULL,
  email TEXT NOT NULL,
  avatar_hash TEXT NOT NULL,
  website TEXT NOT NULL DEFAULT '',
  body TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','approved','hidden')),
  is_author INTEGER NOT NULL DEFAULT 0,
  notify_reply INTEGER NOT NULL DEFAULT 0,
  country TEXT,
  city TEXT,
  browser TEXT,
  os TEXT,
  created_at INTEGER NOT NULL DEFAULT (unixepoch()),
  CHECK ((parent_id IS NULL) = (root_id IS NULL)),
  CHECK (floor IS NULL OR (parent_id IS NULL AND floor > 0)),
  UNIQUE (page_key, floor)
);
CREATE INDEX comment_threads ON comments(page_key, status, root_id, id);
CREATE INDEX moderation ON comments(status, id);
CREATE INDEX levels ON comments(avatar_hash, status);

-- 隐藏任意一条评论时，其下的回复也一起隐藏，恢复时保留原回复关系。
CREATE VIEW published AS
WITH RECURSIVE visible(id) AS (
  SELECT id FROM comments WHERE parent_id IS NULL AND status = 'approved'
  UNION ALL
  SELECT c.id FROM comments c JOIN visible v ON c.parent_id = v.id WHERE c.status = 'approved'
)
SELECT c.* FROM comments c JOIN visible v ON c.id = v.id;
CREATE INDEX comment_parent ON comments(parent_id, status);

-- 公开数量只在发布/隐藏时重算当前页。页脚读小表，避免每次浏览都遍历整站回复。
CREATE TABLE comment_totals (
  page_key TEXT PRIMARY KEY,
  count INTEGER NOT NULL
) WITHOUT ROWID;
CREATE TRIGGER publish_root AFTER INSERT ON comments WHEN NEW.status='approved' BEGIN
  INSERT INTO comment_totals VALUES(NEW.page_key,1)
    ON CONFLICT(page_key) DO UPDATE SET count=count+1;
END;
CREATE TRIGGER update_totals AFTER UPDATE OF status ON comments WHEN NEW.status<>OLD.status BEGIN
  INSERT INTO comment_totals VALUES(NEW.page_key,(SELECT COUNT(*) FROM published WHERE page_key=NEW.page_key))
    ON CONFLICT(page_key) DO UPDATE SET count=excluded.count;
END;

-- day 使用上海日期，历史累计值单独放在 legacy 行。
CREATE TABLE daily_stats (
  page_key TEXT NOT NULL,
  day TEXT NOT NULL,
  views INTEGER NOT NULL DEFAULT 0,
  visitors INTEGER NOT NULL DEFAULT 0,
  reads INTEGER NOT NULL DEFAULT 0,
  finishes INTEGER NOT NULL DEFAULT 0,
  legacy_likes INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (page_key, day)
) WITHOUT ROWID;

-- 只保留去重需要的短期标识。每天的 UV 汇总在 daily_stats 的 @site 行。
CREATE TABLE daily_visitors (
  day TEXT NOT NULL,
  visitor TEXT NOT NULL,
  PRIMARY KEY (day, visitor)
) WITHOUT ROWID;
CREATE TRIGGER count_visitor AFTER INSERT ON daily_visitors BEGIN
  UPDATE daily_stats SET visitors=visitors+1 WHERE page_key='@site' AND day=NEW.day;
END;
CREATE TRIGGER expire_visitors AFTER INSERT ON daily_stats WHEN NEW.page_key='@site' BEGIN
  DELETE FROM daily_visitors WHERE day < date(NEW.day,'-1 day');
END;

CREATE TABLE post_likes (
  page_key TEXT NOT NULL,
  visitor TEXT NOT NULL,
  created_at INTEGER NOT NULL DEFAULT (unixepoch()),
  PRIMARY KEY (page_key, visitor)
) WITHOUT ROWID;
