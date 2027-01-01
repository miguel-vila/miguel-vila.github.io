#!/usr/bin/env python3
"""Serve the built site with the review of the changes of each page's source.

A page whose Markdown source is in the repository shows, in its margin, the
changes of that source that are not staged. Each change can be staged, taken
back or reworded there.

The site is `_site/`, as `site watch` builds it: run that too, so that a change
of a source reaches its page. This server listens on this machine only, because
it writes to the working tree and to the index.

usage: build-scripts/draft-review/serve.py [--port PORT] [--root REPOSITORY]
"""
from __future__ import annotations

import argparse
import hashlib
import json
import re
import subprocess
import sys
from dataclasses import asdict, dataclass
from http import HTTPStatus
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

TOOL = Path(__file__).resolve().parent
ASSET_TYPES = {".mjs": "text/javascript", ".css": "text/css"}
ASSET_NAME = re.compile(r"[\w-]+(\.[\w-]+)+")
# No part of the path of a page starts with a dot.
PAGE = re.compile(r"/((?:[\w-][\w.-]*/)*[\w-][\w.-]*)\.html")
SOURCE_SUFFIXES = (".md", ".markdown")
INJECTED = (
    b'<link rel="stylesheet" href="/__review/review.css">'
    b'<script type="module" src="/__review/review.mjs"></script>'
)
MAX_BODY = 16 * 1024 * 1024


@dataclass(frozen=True)
class Failure:
    status: HTTPStatus
    message: str


@dataclass(frozen=True)
class Source:
    """The Markdown source of a page, as the repository has it now."""

    path: str  # from the root of the repository
    file: str
    staged: str | None  # None: git does not have the file
    head: str | None  # None: the last commit does not have the file
    version: str  # another one after the file or the staged text changes
    fileId: str  # another one after the file changes
    page: str  # another one after the page is built again


@dataclass(frozen=True)
class Replacement:
    """A request to replace the staged text or the file of a page's source."""

    page: str
    version: str  # the version of the source that the request was made from
    text: str


def parse_replacement(body: bytes) -> Replacement | Failure:
    try:
        fields = json.loads(body)
    except ValueError:
        return Failure(HTTPStatus.BAD_REQUEST, "The body is not JSON.")
    names = ("page", "version", "text")
    if not isinstance(fields, dict) or not all(isinstance(fields.get(n), str) for n in names):
        return Failure(HTTPStatus.BAD_REQUEST, "The body needs the strings page, version and text.")
    return Replacement(*(fields[n] for n in names))


class Repository:
    def __init__(self, root: Path) -> None:
        self.root = root.resolve()
        self.site = self.root / "_site"

    def git(self, *arguments: str, stdin: bytes | None = None) -> subprocess.CompletedProcess[bytes]:
        return subprocess.run(["git", *arguments], cwd=self.root, input=stdin, capture_output=True)

    def source_path(self, page: str) -> Path | None:
        """The Markdown file that a page of the site is built from."""
        match = PAGE.fullmatch(page)
        if not match:
            return None
        stem = match.group(1)
        # The Spanish version of a post: es/drafts/x.html is built from
        # drafts/translations/x.md (see Translation.hs).
        translated = re.fullmatch(r"es/(.+)/([^/]+)", stem)
        if translated:
            stem = f"{translated.group(1)}/translations/{translated.group(2)}"
        for suffix in SOURCE_SUFFIXES:
            path = self.root / (stem + suffix)
            inside = path.resolve().is_relative_to(self.root) and self.site not in path.parents
            if inside and path.is_file():
                return path
        return None

    def index_entry(self, path: str) -> tuple[str, str] | None:
        """The mode and the blob of a file in the index."""
        listed = self.git("ls-files", "--stage", "--", path).stdout.decode()
        return tuple(listed.split()[:2]) if listed else None

    def read(self, page: str) -> Source | Failure:
        path = self.source_path(page)
        if path is None:
            return Failure(HTTPStatus.NOT_FOUND, f"No Markdown source is the source of {page}.")
        relative = path.relative_to(self.root).as_posix()
        data = path.read_bytes()
        entry = self.index_entry(relative)
        staged = self.git("cat-file", "blob", entry[1]).stdout if entry else None
        last = self.git("show", f"HEAD:{relative}")
        try:
            texts = [None if b is None else b.decode("utf-8") for b in (data, staged)]
            head = last.stdout.decode("utf-8") if last.returncode == 0 else None
        except UnicodeDecodeError:
            return Failure(HTTPStatus.UNPROCESSABLE_ENTITY, f"{relative} is not UTF-8 text.")
        built = self.site / page.lstrip("/")
        stat = built.stat() if built.is_file() else None
        file_id = hashlib.sha1(data).hexdigest()
        return Source(
            path=relative,
            file=texts[0],
            staged=texts[1],
            head=head,
            version=f"{entry[1] if entry else 'none'}:{file_id}",
            fileId=file_id,
            page=f"{stat.st_mtime_ns}:{stat.st_size}" if stat else "",
        )

    def current(self, request: Replacement) -> Source | Failure:
        """The source of a request, when it still is as the request saw it."""
        source = self.read(request.page)
        if isinstance(source, Source) and source.version != request.version:
            return Failure(HTTPStatus.CONFLICT, f"{source.path} changed after the page read it.")
        return source

    def stage(self, request: Replacement) -> Source | Failure:
        """Make `text` the staged text of the source. The file stays as it is."""
        source = self.current(request)
        if isinstance(source, Failure):
            return source
        entry = self.index_entry(source.path)
        if entry is None:
            return Failure(HTTPStatus.CONFLICT, f"git does not have {source.path}.")
        blob = self.git("hash-object", "-w", "--stdin", stdin=request.text.encode("utf-8"))
        if blob.returncode != 0:
            return Failure(HTTPStatus.INTERNAL_SERVER_ERROR, f"git hash-object: {blob.stderr.decode()}")
        entered = self.git("update-index", "--cacheinfo", f"{entry[0]},{blob.stdout.decode().strip()},{source.path}")
        if entered.returncode != 0:
            return Failure(HTTPStatus.INTERNAL_SERVER_ERROR, f"git update-index: {entered.stderr.decode()}")
        return self.read(request.page)

    def write(self, request: Replacement) -> Source | Failure:
        """Make `text` the content of the source file."""
        source = self.current(request)
        if isinstance(source, Failure):
            return source
        try:
            (self.root / source.path).write_bytes(request.text.encode("utf-8"))
        except OSError as error:
            return Failure(HTTPStatus.INTERNAL_SERVER_ERROR, f"{source.path} was not written: {error}")
        return self.read(request.page)


class Handler(SimpleHTTPRequestHandler):
    repository: Repository

    def do_GET(self) -> None:
        url = urlsplit(self.path)
        try:
            if url.path.startswith("/__review/"):
                self.review(url.path.removeprefix("/__review/"), parse_qs(url.query))
            elif self.repository.source_path(url.path):
                self.page(url.path)
            else:
                super().do_GET()
        except Exception as error:  # the browser gets the failure, not a closed connection
            self.unexpected(error)

    def do_PUT(self) -> None:
        try:
            self.answer(self.replace())
        except Exception as error:
            self.unexpected(error)

    def page(self, path: str) -> None:
        """A built page, with the review script in it."""
        built = self.repository.site / path.lstrip("/")
        if not built.is_file():
            return super().do_GET()
        before, body_end, after = built.read_bytes().rpartition(b"</body>")
        self.send(HTTPStatus.OK, "text/html; charset=utf-8", before + INJECTED + body_end + after)

    def review(self, name: str, query: dict[str, list[str]]) -> None:
        if not self.from_this_machine():
            return self.answer(Failure(HTTPStatus.FORBIDDEN, "This server answers its own pages only."))
        if name == "source":
            return self.answer(self.repository.read(query.get("page", [""])[0]))
        asset = TOOL / name
        kind = ASSET_TYPES.get(asset.suffix)
        if kind and ASSET_NAME.fullmatch(name) and asset.is_file():
            return self.send(HTTPStatus.OK, kind, asset.read_bytes())
        self.answer(Failure(HTTPStatus.NOT_FOUND, f"Nothing is at /__review/{name}."))

    def replace(self) -> Source | Failure:
        operations = {"/__review/staged": self.repository.stage, "/__review/file": self.repository.write}
        operation = operations.get(urlsplit(self.path).path)
        if operation is None:
            return Failure(HTTPStatus.NOT_FOUND, f"Nothing takes a PUT at {self.path}.")
        if not self.from_this_machine() or self.headers.get_content_type() != "application/json":
            return Failure(HTTPStatus.FORBIDDEN, "This server takes JSON from its own pages only.")
        length = int(self.headers.get("Content-Length") or 0)
        if length > MAX_BODY:
            return Failure(HTTPStatus.REQUEST_ENTITY_TOO_LARGE, "The body is too large.")
        request = parse_replacement(self.rfile.read(length))
        return request if isinstance(request, Failure) else operation(request)

    def from_this_machine(self) -> bool:
        """False for a request that another site, or another name of this
        machine, made the browser send."""
        port = self.server.server_address[1]
        host = self.headers.get("Host")
        origin = self.headers.get("Origin")
        return host in (f"localhost:{port}", f"127.0.0.1:{port}") and origin in (None, f"http://{host}")

    def answer(self, result: Source | Failure) -> None:
        if isinstance(result, Failure):
            body, status = {"error": result.message}, result.status
        else:
            body, status = asdict(result), HTTPStatus.OK
        self.send(status, "application/json", json.dumps(body).encode("utf-8"))

    def unexpected(self, error: Exception) -> None:
        print(f"error: {self.command} {self.path}: {error!r}", file=sys.stderr)
        self.answer(Failure(HTTPStatus.INTERNAL_SERVER_ERROR, f"The review server failed: {error!r}"))

    def send(self, status: HTTPStatus, kind: str, body: bytes) -> None:
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def log_request(self, *_: object) -> None:
        """The page asks for its source every few seconds: only errors are logged."""


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--port", type=int, default=8001)
    parser.add_argument("--root", type=Path, default=TOOL.parents[1], help="the repository of the site")
    arguments = parser.parse_args()
    repository = Repository(arguments.root)
    if not repository.site.is_dir():
        sys.exit(f"error: {repository.site} does not exist. Build the site first.")

    class SiteHandler(Handler):
        def __init__(self, *args: object, **kwargs: object) -> None:
            super().__init__(*args, directory=str(repository.site), **kwargs)

    SiteHandler.repository = repository
    server = ThreadingHTTPServer(("127.0.0.1", arguments.port), SiteHandler)
    print(f"The review of the drafts is at http://localhost:{arguments.port}/drafts.html")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
