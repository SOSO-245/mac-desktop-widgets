#!/usr/bin/env python3
"""匿名核验公开 main、稳定版附件和 Sparkle 更新源。仅读取，不签名、不发布。"""
import argparse
import base64
import hashlib
import io
import json
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import urllib.request
import xml.etree.ElementTree as ET
import zipfile

ROOT = Path(__file__).resolve().parents[1]
REPO = "SOSO-245/mac-desktop-widgets"
API = f"https://api.github.com/repos/{REPO}"
DOWNLOAD = f"https://github.com/{REPO}/releases/download"
RAW = f"https://raw.githubusercontent.com/{REPO}"
NS = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
TAG = r"v[A-Za-z0-9.-]+"
IDS = {
    "api-usage": "APIUsage", "codex-resets": "CodexResets",
    "desktop-toolbox": "Toolbox", "home-overview": "HomeEnergy",
    "lunar-calendar": "LunarCalendar", "mac-vitals": "MacVitals",
    "nikki-card": "NikkiMonitor", "vpn-card": "FlClashMonitor",
}
VERIFY = """
import CryptoKit
import Foundation
let data = FileHandle.standardInput.readDataToEndOfFile()
let key = try Curve25519.Signing.PublicKey(rawRepresentation: data.prefix(32))
if !key.isValidSignature(data[32..<96], for: data.dropFirst(96)) { exit(1) }
"""


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def fetch(url, limit=12 << 20):
    request = urllib.request.Request(url, headers={"User-Agent": "desktop-widgets-preflight"})
    # No Git credentials, cookies, or persisted signed download URLs.
    try:
        with urllib.request.urlopen(request, timeout=60) as response:
            data = response.read(limit + 1)
    except OSError as error:
        raise ValueError(f"读取公开文件失败 {url} ({type(error).__name__})") from None
    require(len(data) <= limit, "响应超过大小限制")
    return data


def metadata(offline):
    def read(name, endpoint):
        return json.loads((offline / name).read_bytes() if offline else fetch(API + endpoint))

    main = read("main.json", "/commits/main")
    head, tree_id = main["sha"], main["commit"]["tree"]["sha"]
    require(all(re.fullmatch("[a-f0-9]{40}", x) for x in (head, tree_id)), "无效 main 提交")
    tree = read("tree.json", f"/git/trees/{tree_id}?recursive=1")
    require(tree["sha"] == tree_id and not tree["truncated"], "main 文件树缺失或截断")
    blobs = {e["path"]: e["sha"] for e in tree["tree"] if e["type"] == "blob"}
    releases = []
    for page in range(1, 101):
        name = "releases.json" if page == 1 else f"releases-{page}.json"
        rows = read(name, f"/releases?per_page=100&page={page}")
        require(isinstance(rows, list), "Release 索引格式错误")
        releases.extend(rows)
        if len(rows) < 100:
            break
    else:
        raise ValueError("Release 索引超限")
    return head, blobs, index_releases(releases)


def index_releases(releases):
    index = {}
    for release in releases:
        if release["draft"] or release["prerelease"]:
            continue
        tag = release["tag_name"]
        for asset in release["assets"]:
            name = asset["name"]
            if name not in {slug + "-macos.zip" for slug in IDS}:
                continue
            require(re.fullmatch(TAG, tag) and release["published_at"], "无效稳定版标签")
            require((name, tag) not in index, f"重复附件 {tag}/{name}")
            index[name, tag] = (release["published_at"], asset)
    return index


def pinned_file(path, head, blobs, offline):
    def matches(data):
        return hashlib.sha1(b"blob %d\0" % len(data) + data).hexdigest() == blobs[path]

    data = (ROOT / path).read_bytes()
    if not matches(data):
        # Never silently replace a checkout's trusted public key with a network value.
        require(not path.endswith("/config.json"), f"本地公钥配置与 main 不同 {path}")
        data = (offline / path).read_bytes() if offline else fetch(f"{RAW}/{head}/{path}")
        require(matches(data), f"内容与 main 不匹配 {path}")
    return data


def verify(key, signature, data):
    key = base64.b64decode(key, validate=True)
    signature = base64.b64decode(signature, validate=True)
    require(len(key) == 32 and len(signature) == 64, "公钥或签名长度错误")
    result = subprocess.run(["xcrun", "swift", "-e", VERIFY], input=key + signature + data,
                            timeout=90, stderr=subprocess.PIPE)
    require(result.returncode == 0, "Ed25519 验签失败或 CryptoKit 无法运行")


def read_feed(slug, config, xml):
    require(config["slug"] == slug and config["feed_url"] == f"{RAW}/main/updates/{slug}.xml",
            "更新配置与项目不匹配")
    signed = re.fullmatch(rb"(.+)<!-- sparkle-signatures:\nedSignature: (\S+)\nlength: (\d+)\n-->\s*", xml, re.S)
    require(signed and len(signed[1]) == int(signed[3]), "XML 签名尾注或长度异常")
    verify(config["public_key"], signed[2], signed[1])
    items = ET.fromstring(signed[1]).findall("./channel/item")
    require(len(items) == 1 and len(items[0].findall("enclosure")) == 1, "清单条目不唯一")
    item = items[0]
    enclosure = item.find("enclosure").attrib
    url = enclosure["url"]
    tag = url.split("/")[-2]
    require(re.fullmatch(TAG, tag) and url == f"{DOWNLOAD}/{tag}/{slug}-macos.zip", "清单下载地址错误")
    return tag, enclosure, (item.findtext(NS + "shortVersionString"), item.findtext(NS + "version"))


def inspect_zip(slug, data, config):
    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        names = [n for n in archive.namelist() if re.fullmatch(r"[^/]+\.app/Contents/Info\.plist", n)]
        require(len(names) == 1 and archive.getinfo(names[0]).file_size <= 1 << 20, "主程序 plist 异常")
        info = plistlib.loads(archive.read(names[0]))
    require(info["CFBundleIdentifier"] == "local.homeatlas." + IDS[slug], "程序标识不匹配")
    require(info["SUFeedURL"] == config["feed_url"] and info["SUPublicEDKey"] == config["public_key"],
            "ZIP 内嵌清单或公钥不匹配")
    require(info["SURequireSignedFeed"] is True and info["SUVerifyUpdateBeforeExtraction"] is True,
            "ZIP 内部更新验签未启用")
    version, build = info["CFBundleShortVersionString"], info["CFBundleVersion"]
    require(re.fullmatch(r"\d+\.\d+\.\d+", version) and re.fullmatch(r"\d{14}", build), "版本格式异常")
    return version, build


def package(slug, tag, index, folders, offline, config, enclosure=None):
    name = slug + "-macos.zip"
    require((name, tag) in index, f"缺少公开附件 {tag}/{name}")
    asset = index[name, tag][1]
    url = f"{DOWNLOAD}/{tag}/{name}"
    require(asset["browser_download_url"] == url and asset["state"] == "uploaded", f"附件链接或状态错误 {tag}")
    size = asset["size"]
    require(0 < size <= 256 << 20, "ZIP 大小异常")
    if tag in folders:
        path = folders[tag] / name
        require(path.stat().st_size == size, f"本地 ZIP 大小不同 {tag}")
        data = path.read_bytes()
    else:
        require(not offline, f"离线缺少 --assets {tag}=目录")
        data = fetch(url, size)
    sha = hashlib.sha256(data).hexdigest()
    require(len(data) == size and asset["digest"] == "sha256:" + sha, f"ZIP 长度或 SHA256 不符 {tag}")
    if enclosure is not None:
        require(int(enclosure["length"]) == size, "清单记录长度错误")
        verify(config["public_key"], enclosure[NS + "edSignature"], data)
    return inspect_zip(slug, data, config), sha


def compare(old, new, source):
    def semver(value):
        return tuple(map(int, value.split(".")))

    require(semver(source) >= semver(new[0]), "公开源码版本低于最新附件")
    require(semver(new[0]) >= semver(old[0]) and int(new[1]) >= int(old[1]), "版本或构建号回退")
    require(new == old or int(new[1]) > int(old[1]), "新版本未递增构建号")
    return "待补签" if old != new else "已同步"


def audit(slug, head, blobs, index, folders, offline):
    def main_file(path):
        return pinned_file(path, head, blobs, offline)

    config = json.loads(main_file(f"projects/{slug}/Updater/config.json"))
    build = main_file(f"projects/{slug}/build.py").decode()
    versions = set(re.findall(r"""(?:['"]?CFBundleShortVersionString['"]?\s*[:=]|^(?:VERSION|version)\s*=)\s*['"](\d+\.\d+\.\d+)['"]""", build, re.M))
    require(len(versions) == 1, "无法唯一确定公开源码版本")
    source = versions.pop()
    tag, enclosure, old = read_feed(slug, config, main_file(f"updates/{slug}.xml"))
    current, digest = package(slug, tag, index, folders, offline, config, enclosure)
    require(current == old, "清单版本与签名包不一致")
    candidates = [(date, t) for (name, t), (date, _) in index.items() if name == slug + "-macos.zip"]
    candidates.sort(reverse=True)
    require(len(candidates) == 1 or candidates[0][0] != candidates[1][0], "多个最新标签时间相同")
    latest = candidates[0][1]
    new, sha = (current, digest) if latest == tag else package(slug, latest, index, folders, offline, config)
    require(latest == tag or new != old, "不同标签重复使用相同版本及构建号")
    state = compare(old, new, source)
    group = hashlib.sha256(base64.b64decode(config["public_key"])).hexdigest()[:12]
    print(f"{slug}  源码 {source}  清单 {old[0]} ({old[1]}) {tag}  "
          f"发行 {new[0]} ({new[1]}) {latest}  {state}"
          + ("  源码领先，勿推算新安装包" if source != new[0] else ""))
    print(f"  SHA256 {sha}")
    return group, state


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--assets", action="append", default=[], metavar="TAG=DIR", help="按标签复用本地公开 ZIP，可重复")
    parser.add_argument("--offline", type=Path, metavar="DIR", help="只读 GitHub 元数据快照，禁止联网")
    args = parser.parse_args()
    folders = {}
    for entry in args.assets:
        tag, _, folder = entry.partition("=")
        if tag in folders or not re.fullmatch(TAG, tag) or not folder:
            parser.error("--assets 需提供唯一的 TAG=DIR")
        folders[tag] = Path(folder)
    head, blobs, index = metadata(args.offline)
    print("离线快照" if args.offline else "公开 GitHub", "main", head)
    groups, pending, errors = {}, [], []
    for slug in IDS:
        try:
            group, state = audit(slug, head, blobs, index, folders, args.offline)
            groups.setdefault(group, []).append(slug)
            if state == "待补签":
                pending.append(slug)
        except (OSError, ValueError, LookupError, TypeError, ET.ParseError, zipfile.BadZipFile,
                plistlib.InvalidFileException, subprocess.SubprocessError) as error:
            errors.append(slug)
            print(f"{slug}  预检失败  {error}", file=sys.stderr)
    for key, slugs in groups.items():
        print("公钥指纹", key, " ".join(slugs))
    print(f"待补签 {len(pending)}  校验失败 {len(errors)}  已发布附件请勿重传")
    return 1 if errors else 2 if pending else 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, LookupError, TypeError) as error:
        sys.exit(f"预检失败  {error}")
