#!/usr/bin/env python3
"""把官网静态 HTML 里的版本信息同步成 releases.json 的内容，让不执行 JS 的搜索和 AI 抓取也读到最新版本。

用法：sync-site-version.py [--check] <官网目录>...
  --check  只检查不写入，有过期内容时返回 1

HTML 里的标记：
  data-release="version"            元素文字换成 v<版本号>
  data-release="date"               元素文字换成发布日期
  data-release="<字段>:<安装包 id>"  元素文字换成该安装包的字段（filename / sizeText / sha256）
  data-release-link="<安装包 id>"    链接的 href 与 download 换成该安装包
JSON-LD 的 softwareVersion，以及指向安装包文件的 downloadUrl 会自动同步。
"""
import json
import pathlib
import re
import sys

TEXT = re.compile(r'(<(\w+)\b[^>]*\bdata-release="([^"]+)"[^>]*>)[^<]*(</\2>)')
LINK = re.compile(r'<a\b[^>]*\bdata-release-link="([^"]+)"[^>]*>')


def render(html: str, manifest: dict) -> str:
    version = manifest["version"]
    artifacts = {a["id"]: a for a in manifest["artifacts"]}

    def text(m):
        key, _, art_id = m[3].partition(":")
        value = artifacts[art_id][key] if art_id else {"version": f"v{version}", "date": manifest["releasedAt"]}[key]
        return f"{m[1]}{value}{m[4]}"

    def link(m):
        art = artifacts[m[1]]
        # 计数地址 /d/v<版本>/<文件名> 保持原域名，其余直接用安装包地址
        tag, counted = re.subn(r'/d/v[^/"]+/[^"]+"', f'/d/v{version}/{art["filename"]}"', m[0], count=1)
        if not counted:
            tag = re.sub(r'href="[^"]*"', f'href="{art["url"]}"', tag, count=1)
        return re.sub(r'\bdownload="[^"]*"', f'download="{art["filename"]}"', tag, count=1)

    html = LINK.sub(link, TEXT.sub(text, html))
    html = re.sub(r'("softwareVersion":\s*")[^"]*"', rf'\g<1>{version}"', html)
    primary = next((a["url"] for a in manifest["artifacts"] if a.get("url")), None)
    if primary:
        html = re.sub(r'("downloadUrl":\s*")[^"]+\.(?:dmg|exe)"', rf'\g<1>{primary}"', html)
    return html


def main() -> int:
    args = sys.argv[1:]
    check = "--check" in args
    stale = False
    for root in (pathlib.Path(a) for a in args if a != "--check"):
        manifest = json.loads((root / "releases.json").read_text(encoding="utf-8"))
        for page in sorted(root.rglob("*.html")):
            old = page.read_text(encoding="utf-8")
            new = render(old, manifest)
            if new != old:
                stale = True
                print(f"  {'过期' if check else '已同步'}：{page}")
                if not check:
                    page.write_text(new, encoding="utf-8")
        log = root / "releases" / "index.html"
        if log.exists() and f'id="v{manifest["version"]}"' not in log.read_text(encoding="utf-8"):
            print(f"  提醒：{log} 还没有 v{manifest['version']} 的更新记录，请补上", file=sys.stderr)
    return 1 if check and stale else 0


if __name__ == "__main__":
    sys.exit(main())
