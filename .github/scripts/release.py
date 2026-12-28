"""Build from the tagged tree. Only the publish command needs a GitHub token."""
import hashlib
import json
from os import environ
from pathlib import Path, PurePosixPath
import re
import shutil
import subprocess
import sys
import time
import zipfile

ADDON = "InfiniteLeveling"
TOC = ADDON + ".toc"
STABLE = ADDON + ".zip"
DIST = Path("dist")
TAG = re.compile(r"v(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)")
VERSION = re.compile(rb"(?m)^## Version:[ \t]*([^\r\n]+)")
MARKER = "<!-- InfiniteLeveling tag release -->"


def git(*args):
    return subprocess.check_output(["git", *args]).decode("utf-8").strip()


def version(tag):
    match = TAG.fullmatch(tag)
    if not match:
        raise ValueError("Expected a stable version tag such as v4.52.14")
    return tuple(map(int, match.groups()))


def addon_files(tag):
    """Read tracked runtime files, never the working directory or local settings."""
    version(tag)
    tree = {}
    for row in git("ls-tree", "-rz", "HEAD").split("\0"):
        if row:
            meta, path = row.split("\t", 1)
            mode, kind, oid = meta.split()
            if kind == "blob" and mode in ("100644", "100755"):
                tree[path] = oid

    def blob(name):
        if name not in tree:
            raise ValueError(f"Missing tracked addon file: {name}")
        return subprocess.check_output(["git", "cat-file", "blob", tree[name]])

    toc, count = VERSION.subn(b"## Version: " + tag[1:].encode(), blob(TOC))
    schemas = re.findall(rb"(?m)^## X-IL-Schema:[ \t]*([^\r\n]*)", toc)
    if count != 1 or schemas not in ([b"1"], [b"2"]):
        raise ValueError("Invalid version header or missing TOC data")
    files = {TOC: toc}
    for line in toc.decode("utf-8-sig").splitlines():
        name = line.strip().replace("\\", "/")
        if not name or name.startswith("#"):
            continue
        if PurePosixPath(name).suffix.lower() not in (".lua", ".xml"):
            raise ValueError(f"Unexpected TOC entry: {name}")
        files[name] = blob(name)
    for name in tree:
        if name.startswith("Media/") and PurePosixPath(name).suffix.lower() in {
            ".blp", ".tga", ".ttf", ".otf", ".ogg", ".mp3", ".wav"
        }:
            files[name] = blob(name)
    for required in ("InfiniteLeveling.lua", "Core.lua", "Data.lua", "Media/zh.ttf"):
        if not files.get(required):
            raise ValueError(f"Missing required file: {required}")
    return files


def package(tag, files):
    DIST.mkdir(exist_ok=True)
    archive = DIST / f"{ADDON}-{tag[1:]}.zip"
    timestamp = time.gmtime(int(git("show", "-s", "--format=%ct", "HEAD")))[:6]
    with zipfile.ZipFile(archive, "w") as out:
        for name, data in sorted(files.items()):
            entry = zipfile.ZipInfo(f"{ADDON}/{name}", timestamp)
            entry.create_system = 3
            entry.external_attr = 0o100644 << 16
            out.writestr(entry, data, compress_type=zipfile.ZIP_DEFLATED, compresslevel=9)
    with zipfile.ZipFile(archive) as check:
        if len(check.namelist()) != len(files) or any(
            check.read(f"{ADDON}/{name}") != data for name, data in files.items()
        ):
            raise ValueError("ZIP contents do not match the addon")
    shutil.copyfile(archive, DIST / STABLE)
    return archive


# Translate the changed areas locally. Optional commit trailers supply exact details.
AREAS = [
    ("HUD UI TargetFrame", "升级追踪与界面", "Leveling HUD and interface"),
    ("Core Pace Leveling KillAlert Records Stats", "经验、击杀计时与记录", "XP, kill timing and records"),
    ("Efficiency Strategy CampIntel", "动态推荐与营地选择", "Dynamic recommendations and camp selection"),
    ("Nav Travel WorldMap", "地图、路线与导航", "Maps, routes and navigation"),
    ("MobLevels MobTip MobType Scanner ZoneData", "怪物数据与寻怪", "Mob data and scouting"),
    ("Skinning", "剥皮助手", "Skinning assistant"),
    ("BuffAlert RestAlert", "世界增益与休息提醒", "World buffs and rest alerts"),
    ("AutoMark", "目标标记", "Target markers"),
    ("Deleter", "背包清理", "Bag cleanup"),
    ("InfiniteLeveling Util Data Config", "插件核心与设置", "Addon core and settings"),
]


def notes(tag, archive, digest, repo):
    previous = max((t for t in git("tag", "--merged", "HEAD").splitlines()
                    if TAG.fullmatch(t) and version(t) < version(tag)), key=version, default=None)
    url = f"https://github.com/{repo}"
    download = f"{url}/releases/download/{tag}/{archive.name}"
    zh, en = [], []
    details = ""
    if previous:
        span = f"{previous}..HEAD"
        paths = set(git("diff", "--name-only", span).splitlines())
        for modules, chinese, english in AREAS:
            if any(f"{mod}.lua" in paths for mod in modules.split()):
                zh.append(chinese)
                en.append(english)
        if TOC in paths and git("diff", "-I", "^## Version:", span, "--", TOC):
            zh.append("插件清单与内置数据")
            en.append("Addon manifest and bundled data")
        if any(p.startswith(("Libs/", "Media/")) for p in paths):
            zh.append("内置库与界面资源")
            en.append("Bundled libraries and media")
        if any(p.startswith(".github/") or p.endswith(".md") for p in paths):
            zh.append("文档与发布流程")
            en.append("Documentation and release tooling")
        if zh:
            zh = [f"相比 {previous}，本次更新涉及{'、'.join(zh)}。"]
            en = [f"Updated since {previous} — {' · '.join(en)}."]
        log = git("log", "--no-merges", "--format=%H%n%B%x00", span)
        commits = []
        for message in log.split("\0"):
            if not message.strip():
                continue
            commit, _, message = message.strip().partition("\n")
            subject = message.partition("\n")[0]
            cn = re.findall(r"(?im)^Release-ZH:[ \t]*(.+)$", message)
            us = re.findall(r"(?im)^Release-EN:[ \t]*(.+)$", message)
            if len(cn) != len(us):
                raise ValueError("Use paired Release-ZH and Release-EN lines")
            zh.extend(cn)
            en.extend(us)
            if not cn and len(commits) < 20:
                subject = subject.replace("`", "'")[:160]
                commits.append(f"- [{commit[:7]}]({url}/commit/{commit}) `{subject}`")
        if commits:
            details = ("<details>\n<summary>提交摘要 / Commit highlights</summary>\n\n"
                       + "\n".join(commits) + "\n\n</details>\n\n")
        link = f"{url}/compare/{previous}...{tag}"
    else:
        zh.append("首次发布，包含升级追踪、路线推荐与地图导航。")
        en.append("Initial release with a leveling HUD, route recommendations and map navigation.")
        link = f"{url}/tree/{tag}"

    def bullets(items, fallback):
        return "\n".join(f"- {item}" for item in dict.fromkeys(items or [fallback]))

    return f"""**[下载插件 / Download {archive.name}]({download})**

## 中文更新说明

{bullets(zh, "本次版本未检测到功能模块变更。")}

退出游戏，解压后将 InfiniteLeveling 文件夹放入 `_forever_\\Interface\\AddOns\\`，无需改名。进入游戏后输入 `/il`。

## English release notes

{bullets(en, "No changes to addon modules detected in this version.")}

Close the game and extract the InfiniteLeveling folder into `_forever_\\Interface\\AddOns\\`. Launch the game and type `/il`. The interface is in Simplified Chinese.

{details}[完整变更 / Full changes]({link})

SHA-256 `{digest}`

{MARKER}
"""


def build():
    if environ.get("GITHUB_EVENT_NAME") == "push":
        tag = environ["GITHUB_REF_NAME"]
        version(tag)
        if git("rev-parse", f"refs/tags/{tag}^{{commit}}") != git("rev-parse", "HEAD"):
            raise ValueError("Tag does not match checkout")
    else:
        tag = "v" + VERSION.search(git("show", f"HEAD:{TOC}").encode())[1].decode().strip()
    files = addon_files(tag)
    archive = package(tag, files)
    digest = hashlib.sha256(archive.read_bytes()).hexdigest()
    body = notes(tag, archive, digest, environ["GITHUB_REPOSITORY"])
    (DIST / "notes.md").write_text(body, encoding="utf-8")
    print(f"Verified {len(files)} addon files in {archive} and {STABLE} ({digest})")
    if summary := environ.get("GITHUB_STEP_SUMMARY"):
        with open(summary, "a", encoding="utf-8") as out:
            out.write(body)


def api(path, method="GET", data=None, *, pages=False):
    cmd = ["gh", "api", f"repos/{environ['GITHUB_REPOSITORY']}/{path}", "--method", method]
    if pages:
        cmd += ["--paginate", "--slurp"]
    if data is not None:
        cmd += ["--input", "-"]
    raw = subprocess.check_output(cmd, input=json.dumps(data).encode() if data is not None else None)
    return json.loads(raw) if raw.strip() else None


def upload(tag, files):
    subprocess.run(["gh", "release", "upload", tag, *files,
                    "--repo", environ["GITHUB_REPOSITORY"]], check=True)


def publish():
    if environ.get("GITHUB_EVENT_NAME") != "push" or environ.get("GITHUB_REF_TYPE") != "tag":
        raise ValueError("Publishing requires a tag push")
    tag = environ["GITHUB_REF_NAME"]
    current = version(tag)
    head = git("rev-parse", "HEAD")
    if api(f"commits/{tag}")["sha"] != head:
        raise ValueError("Remote tag no longer matches checkout")
    releases = [r for page in api("releases?per_page=100", pages=True) for r in page]
    release = next((r for r in releases if r["tag_name"] == tag), None)
    if release and not release["draft"]:
        print(f"{tag} is already published. Leaving it unchanged.")
        return
    body = (DIST / "notes.md").read_text(encoding="utf-8")
    if release:
        if MARKER not in (release["body"] or "") or release["target_commitish"] != head:
            raise ValueError("Refusing to modify an unrelated draft")
    else:
        release = api("releases", "POST", {
            "tag_name": tag, "target_commitish": head, "draft": True,
            "name": f"{ADDON} {tag[1:]}", "body": body,
        })
    endpoint = f"releases/{release['id']}"
    files = [DIST / f"{ADDON}-{tag[1:]}.zip", DIST / STABLE]
    digest = "sha256:" + hashlib.sha256(files[0].read_bytes()).hexdigest()

    def missing_assets(draft, retry=False):
        if not draft["draft"] or draft["tag_name"] != tag:
            raise ValueError("Release is no longer the expected draft")
        assets = {a["name"]: a for a in draft["assets"]}
        missing = []
        for file in files:
            asset = assets.get(file.name)
            # A failed GitHub upload can leave a zero-byte placeholder in our draft.
            if retry and asset and asset["state"] == "starter" and asset["size"] == 0:
                api(f"releases/assets/{asset['id']}", "DELETE")
                asset = None
            if not asset:
                missing.append(str(file))
            elif asset["state"] != "uploaded" or asset.get("digest") != digest:
                raise ValueError(f"Unverified asset in draft: {file.name}")
        return missing

    missing = missing_assets(release, retry=True)
    if missing:
        upload(tag, missing)
    if missing_assets(api(endpoint)):
        raise ValueError("Upload incomplete")
    if api(f"commits/{tag}")["sha"] != head:
        raise ValueError("Remote tag moved during upload")
    newer = any(not r["draft"] and not r["prerelease"] and TAG.fullmatch(r["tag_name"])
                and version(r["tag_name"]) > current for r in releases)
    published = api(endpoint, "PATCH", {"draft": False, "prerelease": False,
                                       "make_latest": "false" if newer else "true"})
    print(published["html_url"])


if __name__ == "__main__":
    if sys.argv[1:] == ["build"]:
        build()
    elif sys.argv[1:] == ["publish"]:
        publish()
    else:
        raise SystemExit("Usage: release.py build|publish")
