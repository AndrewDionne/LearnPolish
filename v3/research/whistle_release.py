"""Resolve the official CAT Polish tokenizer linked with the exact checkpoint.

The Hugging Face package contains a differently named multilingual tokenizer.
Never substitute token IDs. Accept the original author's Polish tokenizer only
if the accompanying original checkpoint is byte-identical to the pinned model.
Public links are fetched from an exact Git blob; signed query strings are not logged.
"""
import argparse
import base64
import hashlib
import json
from pathlib import Path
import re
import urllib.error
import urllib.parse
import urllib.request

from whistle_inference import WEIGHTS_SHA
from whistle_tokenizer import recover

README_BLOB = "cb4b627243b28967aca42e4f612bc3f95beee1d8"
HOST = "cat-ckpt.oss-cn-beijing.aliyuncs.com"
PREFIX = "/cat-multilingual/cv-lang10/"
TOKEN_PATH = PREFIX + "dict/pl/tokenizer_phn_pl.tknz"
WEIGHT_PATH = PREFIX + "exp/pl/Multi._phoneme_ft_phoneme_130h_best-3.pt"


def release_links(readme):
    links = {}
    for match in re.finditer(r"\]\((https?://[^\s)]+)\)", readme):
        url = urllib.parse.urlsplit(match.group(1))
        if url.hostname == HOST and url.username is None and url.password is None and url.port is None:
            if url.path in (TOKEN_PATH, WEIGHT_PATH):
                links[url.path] = urllib.parse.urlunsplit(("https", HOST, url.path, url.query, ""))
    if set(links) != {TOKEN_PATH, WEIGHT_PATH}:
        raise ValueError("Pinned official release links not present")
    return links


class HTTPSOnly(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        url = urllib.parse.urlsplit(newurl)
        if url.scheme != "https" or url.hostname != HOST:
            raise ValueError("Unexpected release download redirect")
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def download(url, destination, maximum):
    opener = urllib.request.build_opener(HTTPSOnly())
    try:
        with opener.open(url, timeout=40) as response, destination.open("wb") as f:
            received = 0
            while block := response.read(1024 * 1024):
                received += len(block)
                if received > maximum:
                    raise ValueError("Release artifact exceeds expected bound")
                f.write(block)
    except urllib.error.HTTPError as exc:
        destination.unlink(missing_ok=True)
        raise ValueError(f"Original public release HTTP {exc.code}") from None
    except urllib.error.URLError:
        destination.unlink(missing_ok=True)
        raise ValueError("Original public release network failure") from None


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--directory", required=True, type=Path)
    args = p.parse_args()
    args.directory.mkdir(parents=True, exist_ok=True)
    url = f"https://api.github.com/repos/thu-spmi/CAT/git/blobs/{README_BLOB}"
    with urllib.request.urlopen(url, timeout=30) as response:
        obj = json.load(response)
    raw = base64.b64decode(obj["content"])
    identity = hashlib.sha1(b"blob " + str(len(raw)).encode() + b"\0" + raw).hexdigest()
    if identity != README_BLOB:
        raise ValueError("Official source blob mismatch")
    links = release_links(raw.decode("utf-8"))
    token_path = args.directory / "official-polish.tknz"
    weight_path = args.directory / "official-polish.pt"
    download(links[TOKEN_PATH], token_path, 32_000_000)
    tokens = recover(token_path.read_bytes())
    download(links[WEIGHT_PATH], weight_path, 400_000_000)
    with weight_path.open("rb") as f:
        digest = hashlib.file_digest(f, "sha256").hexdigest()
    if digest != WEIGHTS_SHA:
        raise ValueError("Original checkpoint differs from pinned candidate; pairing not established")
    print(json.dumps({"status":"ORIGINAL_RELEASE_PAIR_MATCH",
                      "readme_blob": README_BLOB, "weight_sha256":digest,
                      "tokenizer_sha256":hashlib.sha256(token_path.read_bytes()).hexdigest(),
                      "units":tokens["units"],"lexical_entries":len(tokens["word_to_ids"])},
                     ensure_ascii=False,allow_nan=False))


if __name__ == "__main__":
    main()
