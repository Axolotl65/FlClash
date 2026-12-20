#!/usr/bin/env python3
"""Upload platform packages and finalize one GitHub Actions release draft."""

import argparse
import hashlib
import json
import mimetypes
import os
import sys
import urllib.error
import urllib.parse
import urllib.request

GITHUB_API_VERSION = "2022-11-28"
USER_AGENT = "FlClash-Release-Helper"


def api_headers(token: str, accept: str = "application/vnd.github+json") -> dict[str, str]:
    headers = {
        "Accept": accept,
        "User-Agent": USER_AGENT,
        "X-GitHub-Api-Version": GITHUB_API_VERSION,
    }
    if token:
        headers["Authorization"] = f"Bearer {token}"
    return headers


class CrossHostSafeRedirectHandler(urllib.request.HTTPRedirectHandler):
    """Strip Authorization header when GitHub API redirects asset downloads to another host."""

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        redirected = super().redirect_request(req, fp, code, msg, headers, newurl)
        if redirected is None:
            return None
        old_host = urllib.parse.urlsplit(req.full_url).netloc.lower()
        new_host = urllib.parse.urlsplit(redirected.full_url).netloc.lower()
        if old_host != new_host:
            redirected.remove_header("Authorization")
            redirected.unredirected_hdrs.pop("Authorization", None)
        return redirected


_HTTP_OPENER = urllib.request.build_opener(CrossHostSafeRedirectHandler())


def api_request(
    method: str,
    url: str,
    token: str,
    *,
    data: bytes | None = None,
    content_type: str | None = None,
    accept: str = "application/vnd.github+json",
) -> tuple[int, bytes]:
    headers = api_headers(token, accept=accept)
    if content_type:
        headers["Content-Type"] = content_type
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    try:
        with _HTTP_OPENER.open(req, timeout=180) as resp:
            return resp.status, resp.read()
    except urllib.error.HTTPError as err:
        return err.code, err.read()


def fetch_json_asset(asset: dict, token: str) -> dict | None:
    asset_url = asset.get("url")
    if not asset_url:
        return None
    status, body = api_request(
        "GET", asset_url, token, accept="application/octet-stream"
    )
    if 200 <= status < 300:
        return json.loads(body.decode("utf-8"))
    raise RuntimeError(
        f"Failed to download remote {asset.get('name')} ({status}): {body.decode('utf-8', 'replace')}"
    )


def delete_asset(api_base: str, repo: str, asset_id: int, token: str) -> None:
    del_url = f"{api_base}/repos/{repo}/releases/assets/{asset_id}"
    status, body = api_request("DELETE", del_url, token)
    if status not in (204, 404):
        raise RuntimeError(
            f"DELETE {del_url} failed ({status}): {body.decode('utf-8', 'replace')}"
        )


def merge_manifest_docs(local_doc: dict, remote_doc: dict | None) -> dict:
    merged: dict[str, dict] = {}
    checksums_name = local_doc["checksums"]
    if remote_doc:
        checksums_name = remote_doc.get("checksums") or checksums_name
        for entry in remote_doc.get("artifacts", []):
            name = entry.get("name")
            if name:
                merged[name] = entry
    for entry in local_doc.get("artifacts", []):
        name = entry.get("name")
        if name:
            merged[name] = entry
    artifacts = [merged[name] for name in sorted(merged.keys())]
    return {
        "checksums": checksums_name,
        "artifacts": artifacts,
    }


def write_manifest_and_sums(dist_dir: str, doc: dict) -> tuple[str, str]:
    manifest_path = os.path.join(dist_dir, "manifest.json")
    sums_name = doc["checksums"]
    sums_path = os.path.join(dist_dir, sums_name)
    with open(manifest_path, "w", encoding="utf-8") as fh:
        json.dump(doc, fh, indent=2)
        fh.write("\n")
    with open(sums_path, "w", encoding="utf-8") as fh:
        for entry in doc["artifacts"]:
            fh.write(f"{entry['sha256']}  {entry['name']}\n")
    return manifest_path, sums_path


def verify_local_files(dist_dir: str, doc: dict) -> list[str]:
    verified: list[str] = []
    for entry in doc["artifacts"]:
        path = os.path.join(dist_dir, entry["name"])
        if not os.path.isfile(path):
            continue
        digest = hashlib.sha256()
        with open(path, "rb") as fh:
            for chunk in iter(lambda: fh.read(1024 * 1024), b""):
                digest.update(chunk)
        actual = digest.hexdigest()
        if actual != entry["sha256"]:
            raise RuntimeError(
                f"SHA256 mismatch for {entry['name']}: expected {entry['sha256']}, got {actual}"
            )
        verified.append(entry["name"])
    return verified


def upload_asset_clobber(
    api_base: str, repo: str, release: dict, file_path: str, token: str
) -> None:
    name = os.path.basename(file_path)
    for asset in release.get("assets", []):
        if asset.get("name") == name:
            del_url = f"{api_base}/repos/{repo}/releases/assets/{asset['id']}"
            status, body = api_request("DELETE", del_url, token)
            if status not in (204, 404):
                raise RuntimeError(
                    f"DELETE {del_url} failed ({status}): {body.decode('utf-8', 'replace')}"
                )
    upload_template = release["upload_url"].split("{", 1)[0]
    upload_url = f"{upload_template}?name={urllib.parse.quote(name, safe='')}"
    mime, _ = mimetypes.guess_type(name)
    content_type = mime or "application/octet-stream"
    with open(file_path, "rb") as fh:
        payload = fh.read()
    status, body = api_request(
        "POST", upload_url, token, data=payload, content_type=content_type
    )
    if status < 200 or status >= 300:
        raise RuntimeError(
            f"Upload {name} failed ({status}): {body.decode('utf-8', 'replace')}"
        )
    print(f"Uploaded {name} ({len(payload)} bytes)")


def get_draft(args: argparse.Namespace, token: str) -> dict:
    draft_id = int(os.environ["DRAFT_ID"])
    url = f"{args.api_base}/repos/{args.repo}/releases/{draft_id}"
    status, body = api_request("GET", url, token)
    if status != 200:
        raise RuntimeError(f"Cannot read draft {draft_id} ({status})")
    release = json.loads(body)
    if (not release["draft"] or release["tag_name"] != args.tag
            or release["target_commitish"] != os.environ["GITHUB_SHA"]):
        raise RuntimeError("Expected this workflow's unpublished release")
    return release


def cmd_upload_part(args: argparse.Namespace) -> int:
    manifest_path = os.path.join(args.dist, "manifest.json")
    with open(manifest_path, "r", encoding="utf-8") as fh:
        local_doc = json.load(fh)
    token = os.environ.get("GH_TOKEN") or os.environ.get("GITHUB_TOKEN") or ""
    if not token:
        raise RuntimeError("GH_TOKEN/GITHUB_TOKEN is required for upload-part")

    verified = verify_local_files(args.dist, local_doc)
    if not verified or len(verified) != len(local_doc["artifacts"]):
        raise RuntimeError("Missing local package files")
    release = get_draft(args, token)

    for name in verified:
        upload_asset_clobber(
            args.api_base, args.repo, release, os.path.join(args.dist, name), token
        )

    part_name = f"manifest-part-{args.part}.json"
    part_path = os.path.join(args.dist, part_name)
    with open(part_path, "w", encoding="utf-8") as fh:
        json.dump(local_doc, fh, indent=2)
        fh.write("\n")

    upload_asset_clobber(args.api_base, args.repo, release, part_path, token)
    print(
        f"Uploaded {len(verified)} package asset(s) and shard {part_name} to release {args.tag}"
    )
    return 0


def cmd_finalize(args: argparse.Namespace) -> int:
    token = os.environ.get("GH_TOKEN") or os.environ.get("GITHUB_TOKEN") or ""
    if not token:
        raise RuntimeError("GH_TOKEN/GITHUB_TOKEN is required for finalize")

    release = get_draft(args, token)
    assets = {asset["name"]: asset for asset in release["assets"]}
    merged_doc = None
    part_assets = []
    for part in ("android-arm64", "windows-amd64", "linux-amd64", "macos-arm64"):
        asset = assets[f"manifest-part-{part}.json"]
        part_assets.append(asset)
        doc = fetch_json_asset(asset, token)
        if not doc or not doc["artifacts"]:
            raise RuntimeError(f"Empty manifest for {part}")
        if not any(f"{e['os']}-{e['arch']}" == part for e in doc["artifacts"]):
            raise RuntimeError(f"Missing primary package for {part}")
        for entry in doc["artifacts"]:
            remote = assets[entry["name"]]
            if (entry["version"] != args.tag[1:] or entry["commit"] != os.environ["GITHUB_SHA"]
                    or remote["size"] != entry["size"] or remote["digest"] != "sha256:" + entry["sha256"]):
                raise RuntimeError(f"Release metadata mismatch for {entry['name']}")
        merged_doc = merge_manifest_docs(doc, merged_doc)

    os.makedirs(args.dist, exist_ok=True)
    merged_manifest_path, merged_sums_path = write_manifest_and_sums(args.dist, merged_doc)
    upload_asset_clobber(args.api_base, args.repo, release, merged_manifest_path, token)
    upload_asset_clobber(args.api_base, args.repo, release, merged_sums_path, token)

    for asset in part_assets:
        asset_id = asset.get("id")
        if asset_id:
            delete_asset(args.api_base, args.repo, asset_id, token)

    print(
        f"Finalized release {args.tag}: {len(merged_doc['artifacts'])} total manifest entries "
        f"(cleaned {len(part_assets)} shard file(s))"
    )
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    for name in ("upload-part", "finalize"):
        p = sub.add_parser(name)
        p.add_argument("--repo", required=True, help="owner/repo slug")
        p.add_argument("--tag", required=True, help="release tag (e.g. v0.9.5-horizon.3)")
        p.add_argument("--dist", default="dist", help="local dist directory")
        p.add_argument(
            "--api-base",
            default=os.environ.get("GITHUB_API_URL", "https://api.github.com").rstrip("/"),
            help="GitHub REST API base URL",
        )
        if name == "upload-part":
            p.add_argument("--part", required=True, help="unique shard key (e.g. linux-amd64)")
    args = parser.parse_args()
    if args.command == "upload-part":
        return cmd_upload_part(args)
    return cmd_finalize(args)


if __name__ == "__main__":
    sys.exit(main())
