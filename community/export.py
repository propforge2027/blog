"""从 Hugo 默认构建产物、Abacus 和 GitHub 导出离线 SQL。只读，绝不直接操作 D1。"""
import argparse
import json
import os
import re
import sqlite3
import time
import tomllib
from datetime import datetime
from html.parser import HTMLParser
from pathlib import Path
from urllib.error import HTTPError
from urllib.parse import quote, urlparse
from urllib.request import Request, urlopen

ROOT = Path(__file__).resolve().parent.parent


class Article(HTMLParser):
    slug = None

    def handle_starttag(self, tag, attrs):
        if tag == "article" and "data-slug" in dict(attrs):
            self.slug = dict(attrs)["data-slug"]


def pages(output):
    result = {}
    for file in sorted(output.glob("posts/*/index.html")):
        parser = Article()
        parser.feed(file.read_text(encoding="utf8"))
        if parser.slug is not None:
            result["/posts/" + file.parent.name + "/"] = parser.slug
    if not result or len(set(result.values())) != len(result) or not all(result.values()):
        raise ValueError("请先构建 Hugo，检查文章 slug 是否为空或重复。")
    return result


def read(request):
    with urlopen(request, timeout=25) as response:
        return json.load(response)


def counters(articles):
    old = (ROOT / "static/js/stats.js").read_text(encoding="utf8")
    api = re.search(r"var API = '([^']+)'", old)[1]
    namespace = re.search(r"var NS = '([^']+)'", old)[1]

    def get(key):
        url = f"{api}/get/{namespace}/{quote(key, safe='')}"
        for attempt in range(2):
            try:
                value = read(url)["value"]
                break
            except HTTPError as error:
                if error.code == 404 and key.startswith("likes-") and json.load(error).get("error") == "Key not found":
                    return 0
                if error.code != 429 or attempt:
                    raise
                # 旧计数器按时间窗口限流；只重试当前项，保留之前的读数。
                time.sleep(65)
        if type(value) is not int or value < 0:
            raise ValueError(f"无效计数 {key}")
        return value

    yield "@site", get("views-site-total"), 0
    for page, slug in articles.items():
        yield page, get("views-" + slug), get("likes-" + slug)


def discussions():
    config = tomllib.loads((ROOT / "hugo.toml").read_text(encoding="utf8"))["params"]["comments"]
    token = os.environ["GITHUB_TOKEN"]
    query = """
      query($repo:ID!, $category:ID!, $cursor:String) {
        node(id:$repo) { ... on Repository {
          discussions(categoryId:$category,first:10,after:$cursor) {
            pageInfo { hasNextPage endCursor }
            nodes { title number comments(first:100) {
              pageInfo { hasNextPage }
              nodes { ...Note replies(first:100) { pageInfo { hasNextPage } nodes { ...Note } } }
            } }
          }
        } }
      }
      fragment Note on DiscussionComment { databaseId body createdAt isMinimized author { login } }
    """
    variables = {"repo": config["repoId"], "category": config["categoryId"], "cursor": None}
    while True:
        request = Request("https://api.github.com/graphql",
                          data=json.dumps({"query": query, "variables": variables}).encode(),
                          headers={"Authorization": "Bearer " + token, "Content-Type": "application/json"})
        payload = read(request)
        if payload.get("errors"):
            raise ValueError(payload["errors"])
        batch = payload["data"]["node"]["discussions"]
        yield from batch["nodes"]
        if not batch["pageInfo"]["hasNextPage"]:
            break
        variables["cursor"] = batch["pageInfo"]["endCursor"]


def records(articles):
    # 草稿保留原评论关系，等文章重新发布后再由博主手动公开。
    drafts = set()
    for file in (ROOT / "content/posts").glob("*.md"):
        front = file.read_text(encoding="utf8").split("---", 2)
        if len(front) != 3 or not re.search(r"(?m)^draft:\s*true\s*$", front[1]):
            continue
        slug = re.search(r"""(?m)^slug:\s*["']?([\w-]+)["']?\s*$""", front[1])
        drafts.add("/posts/" + (slug[1] if slug else file.stem) + "/")
    for thread in discussions():
        title = urlparse(thread["title"].strip()).path.strip("/")
        # 自定义域名上线前，GitHub Pages 的文章路径带有仓库名前缀。
        title = title.removeprefix("blog/")
        key = "guestbook" if title in ("guestbook", "about") else "/" + title + "/"
        if key != "guestbook" and key not in articles and key not in drafts:
            raise ValueError(f"请核对 Discussion #{thread['number']} 对应页面：{thread['title']}")
        notes = thread["comments"]
        if notes["pageInfo"]["hasNextPage"]:
            raise ValueError(f"Discussion #{thread['number']} 超过 100 条，需分页导出")
        for root in notes["nodes"]:
            if root["replies"]["pageInfo"]["hasNextPage"]:
                raise ValueError(f"Discussion #{thread['number']} 回复超过 100 条，需分页导出")
            if key in drafts:
                root = {**root, "isMinimized": True}
            yield key, root, None
            for reply in root["replies"]["nodes"]:
                if key in drafts:
                    reply = {**reply, "isMinimized": True}
                yield key, reply, root["databaseId"]


def sql(stats, comments):
    # 用 SQLite 自身的 quote 处理引号、换行和用户正文。
    db = sqlite3.connect(":memory:")

    def literal(value):
        if isinstance(value, str) and "\0" in value:
            raise ValueError("无效正文")
        return db.execute("SELECT quote(?)", (value,)).fetchone()[0].replace("\n", "'||char(10)||'").replace("\r", "'||char(13)||'")

    for key, views, likes in stats:
        yield (f"INSERT INTO daily_stats(page_key,day,views,legacy_likes) VALUES({literal(key)},'legacy',{views},{likes}) "
               "ON CONFLICT(page_key,day) DO UPDATE SET views=excluded.views,legacy_likes=excluded.legacy_likes;")
    floors = {}
    for key, note, parent in sorted(comments, key=lambda row: row[1]["databaseId"]):
        login = (note["author"] or {}).get("login")
        status = "hidden" if note["isMinimized"] or not login else "approved"
        floor = None
        if parent is None:
            floors[key] = floor = floors.get(key, 0) + 1
        created = int(datetime.fromisoformat(note["createdAt"]).timestamp())
        values = [note["databaseId"], key, parent, parent, floor, login or "GitHub", "",
                  "github:" + (login or "deleted"), "https://github.com/" + login if login else "",
                  note["body"], status, created]
        yield ("INSERT INTO comments(id,page_key,parent_id,root_id,floor,nickname,email,avatar_hash,website,body,status,created_at) "
               "VALUES(" + ",".join(map(literal, values)) + ") ON CONFLICT(id) DO NOTHING;")
    yield ("INSERT INTO comment_totals SELECT page_key,COUNT(*) FROM published WHERE 1 GROUP BY page_key "
           "ON CONFLICT(page_key) DO UPDATE SET count=excluded.count;")


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--public", type=Path, default=ROOT / "public")
    cli.add_argument("--only", choices=["stats", "comments"])
    args = cli.parse_args()
    articles = pages(args.public)
    stats = [] if args.only == "comments" else list(counters(articles))
    comments = [] if args.only == "stats" else list(records(articles))
    lines = list(sql(stats, comments))
    target = Path(__file__).with_name("legacy.local.sql")
    with target.open("x", encoding="utf8") as out:
        out.write("\n".join(lines) + "\n")
    print(f"{target}: {len(stats)} 个计数项，{len(comments)} 条留言和回复。")
