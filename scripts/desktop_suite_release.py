#!/usr/bin/env python3
"""Package, audit, or sign the public DesktopSuite. Never upload or install."""
import argparse
import base64
import datetime
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import runpy
import stat
import subprocess
import sys
import tarfile
import tempfile
import unicodedata
import xml.etree.ElementTree as ET
import zipfile

sys.dont_write_bytecode = True
from check_public import PATTERNS
from release_preflight import DOWNLOAD, NS, RAW, TAG, read_feed, require, verify

ROOT = Path(__file__).resolve().parents[1]
PROJECT = ROOT / "projects/desktop-toolbox/Unified"
SLUG = "desktop-suite"
APP = "桌面工具箱统一版.app"
ZIP = SLUG + "-macos.zip"
FEED = ROOT / "updates" / (SLUG + ".xml")
FILES = (ZIP, "manifest.json", "SHA256SUMS")
SPARKLE_LICENSE = "389a4e4e9a32f059775b13a06e25a591445ba229d2838d26dd3e7c0c45127cfe"
ET.register_namespace("sparkle", NS[1:-1])


def sha(data):
    return hashlib.sha256(data).hexdigest()


def config():
    cfg = json.loads((PROJECT / "Updater/config.json").read_bytes())
    previous = json.loads((PROJECT.parent / "Updater/config.json").read_bytes())
    require(cfg["slug"] == SLUG and cfg["feed_url"] == f"{RAW}/main/updates/{SLUG}.xml",
            "统一宿主的更新地址不正确")
    require(cfg["public_key"] == previous["public_key"] and
            len(base64.b64decode(cfg["public_key"], validate=True)) == 32, "套件公钥不匹配")
    return cfg


def licenses():
    result = {"LICENSE.txt": (ROOT / "LICENSE").read_bytes(),
              "THIRD-PARTY-NOTICES.md": (ROOT / "THIRD-PARTY-NOTICES.md").read_bytes()}
    for source in (PROJECT, PROJECT.parent, ROOT / "projects/nikki-card"):
        candidate = source / "Updater/Sparkle-LICENSE"
        if candidate.is_file() and candidate.stat().st_size:
            result["Sparkle-LICENSE.txt"] = candidate.read_bytes()
            break
    require(sha(result.get("Sparkle-LICENSE.txt", b"")) == SPARKLE_LICENSE
            and all(result.values()), "缺少许可声明或 Sparkle 2.10.0 许可摘要不符")
    return result


def inspect_app(app, cfg):
    require(app.name == APP and app.is_dir() and not app.is_symlink(), "请选择公开版统一宿主")
    contents = app / "Contents"
    info = plistlib.loads((contents / "Info.plist").read_bytes())
    require(info["CFBundleIdentifier"] == "local.homeatlas.DesktopSuite" and
            info["CFBundleExecutable"] == "HomeAtlasToolbox" and info["CFBundlePackageType"] == "APPL"
            and info["LSMinimumSystemVersion"] == "14.0", "应用身份或部署版本不匹配")
    require(info["SUFeedURL"] == cfg["feed_url"] and info["SUPublicEDKey"] == cfg["public_key"]
            and info["SURequireSignedFeed"] is True and info["SUVerifyUpdateBeforeExtraction"] is True
            and info["SUEnableAutomaticChecks"] is True and info["SUAutomaticallyUpdate"] is False
            and info["SUEnableSystemProfiling"] is False, "更新配置未通过检查")
    version, build = info["CFBundleShortVersionString"], info["CFBundleVersion"]
    versions = re.findall(r"""^VERSION\s*=\s*['"](\d+\.\d+\.\d+)['"]""",
                          (PROJECT / "build.py").read_text(), re.M)
    require(versions == [version] and re.fullmatch("[0-9]{14}", build), "源码版本与安装包不匹配")
    datetime.datetime.strptime(build, "%Y%m%d%H%M%S")
    framework = contents / "Frameworks/Sparkle.framework"
    require((framework / "Sparkle").is_file(), "缺少 Sparkle")
    for filename in ("macmon-LICENSE", "ElectricBorder-MIT.txt"):
        require((contents / "Resources" / filename).stat().st_size, "缺少随附组件许可证")
    for executable in (contents / "MacOS/HomeAtlasToolbox", contents / "Resources/macmon"):
        require(executable.is_file() and not executable.is_symlink() and os.access(executable, os.X_OK),
                "缺少可执行文件")
        archs = subprocess.check_output(["xcrun", "lipo", "-archs", executable], text=True).split()
        require(archs == ["arm64"], "仅允许 Apple Silicon 构建")
    for target in (contents / "Resources/macmon", framework, app):
        subprocess.run(["/usr/bin/codesign", "--verify", "--strict", "--deep", target], check=True)
    # Public bundles must not expose a personal development certificate.
    for target in (contents / "Resources/macmon", app):
        details = subprocess.check_output(["/usr/bin/codesign", "-dvv", target], stderr=subprocess.STDOUT)
        require(b"Signature=adhoc" in details.splitlines(), "公开包只允许临时签名")
    return version, build


def normalize(source, target, notices):
    # ditto can store a UTF-8 path without the ZIP UTF-8 flag. Read the payload
    # before fixing the name. Keep Unix attributes, executable bits and framework symlinks.
    with zipfile.ZipFile(source) as original, zipfile.ZipFile(target, "x") as output:
        for entry in original.infolist():
            content = original.read(entry)
            if not entry.flag_bits & 0x800:
                entry.filename = entry.filename.encode("cp437").decode("utf-8")
            output.writestr(entry, content, compress_type=zipfile.ZIP_DEFLATED)
        for name, content in notices.items():
            output.writestr(name, content, compress_type=zipfile.ZIP_DEFLATED)


def check_zip(path, cfg):
    require(path.is_file() and not path.is_symlink() and 0 < path.stat().st_size <= 256 << 20,
            "ZIP 大小或路径不正确")
    notices = licenses()
    vendor = (ROOT / "projects/mac-vitals/Vendor/macmon").read_bytes()
    require(sha(vendor) == "57259ce6845d0904be247c8e860fcc923300bab52e28a01f476c22c852051286",
            "采集器来源有变，请复核")
    original_paths = set(re.findall(PATTERNS["personal-path"], vendor))
    with zipfile.ZipFile(path) as archive:
        entries = archive.infolist()
        require(len(entries) <= 20000 and sum(e.file_size for e in entries) <= 768 << 20, "ZIP 解压超限")
        names, links = set(), set()
        for entry in entries:
            name = entry.filename.rstrip("/")
            parts = name.split("/")
            normalized = unicodedata.normalize("NFC", name).casefold()
            mode = entry.external_attr >> 16
            require(normalized not in names and entry.orig_filename == entry.filename and
                    not any(p in ("", ".", "..", ".DS_Store") or p.endswith(".appex") for p in parts)
                    and "\\" not in name and (name in notices or parts[0] == APP)
                    and stat.S_IFMT(mode) in (0, stat.S_IFREG, stat.S_IFDIR, stat.S_IFLNK), "ZIP 内路径异常")
            names.add(normalized)
            data = archive.read(entry)
            if stat.S_ISLNK(mode):
                require(name.startswith(APP + "/Contents/Frameworks/Sparkle.framework/")
                        and not data.startswith(b"/") and b".." not in data.split(b"/"), "ZIP 内链接异常")
                links.add(normalized)
            for label, pattern in PATTERNS.items():
                if label == "personal-path" and name == APP + "/Contents/Resources/macmon":
                    require(set(re.findall(pattern, data)) <= original_paths, "采集器中存在其他路径")
                elif label == "private-key" and name == APP + "/Contents/MacOS/HomeAtlasToolbox":
                    # The Google account parser compares the standalone NUL-terminated PKCS#8 label.
                    marker = b"-----BEGIN " + b"PRIVATE KEY-----\0"
                    require(not re.search(pattern, data.replace(marker, b"", 1)), "应用中存在疑似私钥")
                else:
                    require(not re.search(pattern, data), "ZIP 包含未公开数据标记 " + label)
        require(not any(name.startswith(link + "/") for link in links for name in names), "ZIP 包含链接下的文件")
        for name, data in notices.items():
            require(archive.read(name) == data, "许可文件不符 " + name)
    with tempfile.TemporaryDirectory(prefix="desktop-suite-audit-") as tmp:
        subprocess.run(["/usr/bin/ditto", "--norsrc", "-x", "-k", path, tmp], check=True)
        return inspect_app(Path(tmp) / APP, cfg)


def check_progress(cfg, version, build, *, allow_existing=False):
    if not FEED.exists():
        require(version == "2.0.6", "只有 2.0.6 首发可以没有旧清单")
        return
    _, _, previous = read_feed(SLUG, cfg, FEED.read_bytes())
    if allow_existing and previous == (version, build):
        return True
    require(tuple(map(int, version.split("."))) > tuple(map(int, previous[0].split(".")))
            and int(build) > int(previous[1]), "版本号和构建号都必须高于现有签名清单")


def metadata(folder, version, build):
    checksum = sha((folder / ZIP).read_bytes())
    row = dict(project=SLUG, version=version, build=build, archive=ZIP, sha256=checksum)
    return [row], (checksum + "  " + ZIP + "\n").encode()


def package(app, folder, cfg):
    version, build = inspect_app(app, cfg)
    check_progress(cfg, version, build)
    require(not folder.resolve().is_relative_to(app.resolve()), "输出目录不能在应用包中")
    folder.mkdir(parents=True, exist_ok=True)
    require(not any(os.path.lexists(folder / n) for n in FILES), "请指定未使用的发行目录，不能覆盖已有版本")
    with tempfile.TemporaryDirectory(dir=folder) as tmp:
        work = Path(tmp)
        raw = work / "raw.zip"
        subprocess.run(["/usr/bin/ditto", "-c", "-k", "--keepParent", "--norsrc", app, raw], check=True)
        normalize(raw, work / ZIP, licenses())
        require(check_zip(work / ZIP, cfg) == (version, build), "打包后版本不符")
        manifest, sums = metadata(work, version, build)
        (work / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
        (work / "SHA256SUMS").write_bytes(sums)
        for name in FILES:
            os.link(work / name, folder / name)
    print("已打包并验证", SLUG, version, build, manifest[0]["sha256"])


def validate_feed(path, cfg, row, data, expected_tag):
    require(path.is_file() and not path.is_symlink() and 0 < path.stat().st_size <= 1 << 20,
            "清单路径或大小不正确")
    raw = path.read_bytes()
    tag, enclosure, versions = read_feed(SLUG, cfg, raw)
    require(not expected_tag or expected_tag == tag, "清单发行标签不符")
    require(versions == (row["version"], row["build"]) and
            ET.fromstring(raw).findtext("./channel/item/" + NS + "minimumSystemVersion") == "14.0",
            "清单与应用版本不一致")
    require(enclosure["length"] == str(len(data)) and sha(data) == row["sha256"]
            and enclosure["type"] == "application/octet-stream", "清单附件信息异常")
    verify(cfg["public_key"], enclosure[NS + "edSignature"], data)


def asset_hashes(folder):
    digests = []
    for name in FILES:
        file = folder / name
        limit = (256 if name == ZIP else 1) << 20
        require(file.is_file() and not file.is_symlink() and 0 < file.stat().st_size <= limit,
                "发行附件缺失、指向链接或大小异常 " + name)
        digests.append(sha(file.read_bytes()))
    return digests


def audit(folder, cfg, *, check_only, feed, tag):
    version, build = check_zip(folder / ZIP, cfg)
    existing = check_progress(cfg, version, build, allow_existing=check_only)
    rows, sums = metadata(folder, version, build)
    require(json.loads((folder / "manifest.json").read_bytes()) == rows and
            (folder / "SHA256SUMS").read_bytes() == sums, "摘要或清单与实际附件不符")
    if check_only:
        if existing:
            validate_feed(FEED, cfg, rows[0], (folder / ZIP).read_bytes(), tag)
        if feed and (not existing or feed.resolve() != FEED.resolve()):
            validate_feed(feed, cfg, rows[0], (folder / ZIP).read_bytes(), tag)
    return rows[0]


def xml(row, tag, length, signature):
    rss = ET.Element("rss", version="2.0")
    channel = ET.SubElement(rss, "channel")
    ET.SubElement(channel, "title").text = "桌面工具箱统一版 软件更新"
    ET.SubElement(channel, "link").text = DOWNLOAD.rsplit("/", 1)[0]
    item = ET.SubElement(channel, "item")
    ET.SubElement(item, "title").text = row["version"]
    ET.SubElement(item, NS + "version").text = row["build"]
    ET.SubElement(item, NS + "shortVersionString").text = row["version"]
    ET.SubElement(item, NS + "minimumSystemVersion").text = "14.0"
    ET.SubElement(item, "description").text = (
        "桌面工具箱统一版集中管理七张卡片，适用于 Apple Silicon 和 macOS 14 及以上版本。应用未经 Apple 公证。")
    ET.SubElement(item, "enclosure", {"url": f"{DOWNLOAD}/{tag}/{ZIP}", "length": str(length),
                                      "type": "application/octet-stream", NS + "edSignature": signature})
    return ET.tostring(rss, encoding="utf-8", xml_declaration=True)


def signing_tools():
    # Only signing can prepare Sparkle. Compare both cached executables to its pinned archive.
    helper = runpy.run_path(str(ROOT / "shared/updater/updater_build.py"))
    base = helper["prepare"](PROJECT)
    archive = base.with_suffix(base.suffix + ".tar.xz")
    require(sha(archive.read_bytes()) == helper["SHA256"], "Sparkle 工具来源异常")
    with tarfile.open(archive, "r:xz") as tar:
        for name in ("generate_keys", "sign_update"):
            tool = base / "bin" / name
            require(not tool.is_symlink() and tool.read_bytes() == tar.extractfile("./bin/" + name).read(),
                    "Sparkle 签名工具与归档不匹配")
    return base / "bin"


def sign(args, cfg, row, hashes):
    output = args.feed_output
    require(output.suffix == ".xml" and not os.path.lexists(output), "请指定新的 XML 文件，不能覆盖已有清单")
    require(not output.resolve().is_relative_to(ROOT) or output.resolve() == FEED, "仓库内只允许写入统一版清单")
    data = (args.assets / ZIP).read_bytes()
    require(sha(data) == row["sha256"], "待签名附件已改变")
    tools = signing_tools()
    public = subprocess.check_output([tools / "generate_keys", "--account", args.account, "-p"], text=True)
    require(public.strip() == cfg["public_key"], "签名账户与已配置的公钥不一致")
    command = [tools / "sign_update", "--account", args.account]
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output.parent) as tmp:
        # Signing tools receive temporary copies only.
        archive = Path(tmp) / ZIP
        archive.write_bytes(data)
        signature = subprocess.check_output([*command, "-p", archive], text=True).strip()
        verify(cfg["public_key"], signature, data)
        staged = Path(tmp) / FEED.name
        staged.write_bytes(xml(row, args.tag, len(data), signature))
        subprocess.run([*command, staged], check=True, stdout=subprocess.DEVNULL)
        validate_feed(staged, cfg, row, data, args.tag)
        require(hashes == asset_hashes(args.assets), "签名期间附件发生变化")
        check_progress(cfg, row["version"], row["build"])
        os.link(staged, output)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--assets", required=True, type=Path)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--app", type=Path, help="仅打包并验签")
    mode.add_argument("--check-only", action="store_true", help="离线验证，可指定已有的 --feed-output")
    parser.add_argument("--account", help="仅在签名时传入已有的 Sparkle 账户")
    parser.add_argument("--tag")
    parser.add_argument("--feed-output", type=Path, help="签名时指定新的 XML 路径，离线核验时指定已有 XML")
    args = parser.parse_args()
    cfg = config()
    if args.app:
        require(not (args.account or args.tag or args.feed_output), "打包与签名必须分两步执行")
        package(args.app, args.assets, cfg)
        return
    if args.check_only:
        require(not args.account and (not args.tag or args.feed_output), "离线验证无需账户，检查标签时请指定 XML")
    else:
        require(args.feed_output and re.fullmatch(TAG, args.tag or "") and
                re.fullmatch("[A-Za-z0-9_.-]+", args.account or ""), "签名需要 --account、--tag 和 --feed-output")
    hashes = asset_hashes(args.assets)
    row = audit(args.assets, cfg, check_only=args.check_only, feed=args.feed_output, tag=args.tag)
    require(hashes == asset_hashes(args.assets), "检查期间附件发生变化")
    if not args.check_only:
        sign(args, cfg, row, hashes)
    print("离线校验通过" if args.check_only else "已签署并验证 XML 和 ZIP，未上传",
          SLUG, row["version"], row["build"], row["sha256"])


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, KeyError, TypeError, RuntimeError, ET.ParseError, zipfile.BadZipFile,
            subprocess.SubprocessError, tarfile.TarError, plistlib.InvalidFileException) as error:
        sys.exit(f"发行检查失败 {error}")
