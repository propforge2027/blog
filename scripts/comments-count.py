#!/usr/bin/env python3
"""统计仓库 Discussions 里的评论总数，写入 data/stats.json 供页脚展示。

由 GitHub Actions 在构建前运行；GITHUB_TOKEN 需要 discussions: read 权限。
本地运行需要自备 token，或在没有 token 时直接跳过（页脚只显示浏览数）。
"""
import json
import os
import sys
import urllib.request

API = "https://api.github.com/graphql"

QUERY = """
query($owner: String!, $name: String!, $cursor: String) {
  repository(owner: $owner, name: $name) {
    discussions(first: 100, after: $cursor) {
      pageInfo { hasNextPage endCursor }
      nodes {
        comments { totalCount }
      }
    }
  }
}
"""


def main() -> int:
    token = os.environ.get("GITHUB_TOKEN")
    repo = os.environ.get("GITHUB_REPOSITORY", "propforge2027/blog")
    if not token:
        print("no GITHUB_TOKEN, skip")
        return 0
    owner, name = repo.split("/", 1)

    total_comments = 0
    total_discussions = 0
    cursor = None

    while True:
        body = json.dumps({
            "query": QUERY,
            "variables": {"owner": owner, "name": name, "cursor": cursor},
        }).encode()
        req = urllib.request.Request(
            API,
            data=body,
            headers={
                "Authorization": f"bearer {token}",
                "Content-Type": "application/json",
                "User-Agent": "shengyu-blog-stats",
            },
        )
        with urllib.request.urlopen(req, timeout=30) as resp:
            payload = json.load(resp)

        if "errors" in payload:
            print("GraphQL errors:", payload["errors"], file=sys.stderr)
            return 0

        discussions = payload["data"]["repository"]["discussions"]
        for node in discussions["nodes"]:
            total_comments += node["comments"]["totalCount"]
            total_discussions += 1

        if not discussions["pageInfo"]["hasNextPage"]:
            break
        cursor = discussions["pageInfo"]["endCursor"]

    os.makedirs("data", exist_ok=True)
    with open("data/stats.json", "w", encoding="utf-8") as fh:
        json.dump(
            {"comments": total_comments, "discussions": total_discussions},
            fh,
            ensure_ascii=False,
        )
    print(f"comments: {total_comments} in {total_discussions} discussions")
    return 0


if __name__ == "__main__":
    sys.exit(main())
