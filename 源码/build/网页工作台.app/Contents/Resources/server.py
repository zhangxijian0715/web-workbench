#!/usr/bin/env python3
"""网页工作台 文件服务

只监听本机，只提供当前用户主目录内的文件。
由菜单栏程序启动，不需要单独运行。

用法：python3 server.py --port 端口 --state-dir 状态目录
"""

import argparse
import codecs
import ctypes
import json
import os
import plistlib
import re
import signal
import socketserver
import sys
import threading
import time
from datetime import datetime
from http.server import SimpleHTTPRequestHandler
from urllib.parse import parse_qs, quote, unquote, urlsplit

HOME_DIR = os.path.realpath(os.path.expanduser("~"))
RESOURCE_DIR = os.path.dirname(os.path.abspath(__file__))

QUICK_LOCATIONS = (
    ("主目录", ""),
    ("桌面", "Desktop"),
    ("文稿", "Documents"),
    ("下载", "Downloads"),
    ("图片", "Pictures"),
    ("影片", "Movies"),
    ("音乐", "Music"),
)

WEB_EXTENSIONS = {".html", ".htm", ".xhtml", ".mht", ".mhtml"}

TEXT_EXTENSIONS = {
    ".txt", ".md", ".markdown", ".json", ".js", ".mjs", ".cjs", ".ts",
    ".tsx", ".jsx", ".vue", ".css", ".scss", ".less", ".html", ".htm",
    ".xml", ".csv", ".log", ".py", ".sh", ".zsh", ".bash", ".yml", ".yaml",
    ".ini", ".conf", ".cfg", ".toml", ".c", ".h", ".cpp", ".cc", ".hpp",
    ".java", ".go", ".rs", ".rb", ".php", ".sql", ".env",
}

LOG_LINE = re.compile(
    r"^(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}) \[(信息|成功|警告|错误)\] (.*)$"
)

FILE_SHORTCUT = """
    <a class="shortcut local-shortcut" href="/files" target="_blank" rel="noopener">
      <span class="tile">
        <svg viewBox="0 0 24 24" width="24" height="24" fill="currentColor" aria-hidden="true">
          <path d="M3 6.5A2.5 2.5 0 0 1 5.5 4h4.2c.66 0 1.3.27 1.76.74l1.4 1.46h6.64A2.5 2.5 0 0 1 22 8.7v8.8a2.5 2.5 0 0 1-2.5 2.5h-14A2.5 2.5 0 0 1 3 17.5v-11Z"/>
        </svg>
      </span>
      访问文件
    </a>
    """


class Log:
    """按行写入日志文件，格式与菜单栏程序共用。"""

    def __init__(self, path):
        self.path = path
        self.lock = threading.Lock()

    def write(self, level, message):
        if level not in ("信息", "成功", "警告", "错误"):
            level = "信息"
        stamp = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
        line = "%s [%s] %s\n" % (stamp, level, message)
        with self.lock:
            try:
                with open(self.path, "a", encoding="utf-8") as handle:
                    handle.write(line)
            except OSError:
                pass

    def entries(self):
        entries = []
        try:
            with open(self.path, "r", encoding="utf-8", errors="replace") as handle:
                for raw in handle:
                    line = raw.rstrip("\n")
                    matched = LOG_LINE.match(line)
                    if matched:
                        entries.append({
                            "time": matched.group(1),
                            "level": matched.group(2),
                            "message": matched.group(3),
                        })
                    elif line.strip() and entries:
                        entries[-1]["message"] += "\n" + line.strip()
        except OSError:
            pass
        return entries


LOG = Log(os.devnull)


def detect_text_encoding(path):
    try:
        with open(path, "rb") as handle:
            head = handle.read(65536)
    except OSError:
        return "utf-8"

    if head.startswith(codecs.BOM_UTF8):
        return "utf-8-sig"

    for encoding in ("utf-8", "gb18030", "big5", "shift_jis", "euc-kr", "latin-1"):
        try:
            head.decode(encoding)
            return encoding
        except UnicodeDecodeError:
            continue
    return "utf-8"


def read_finder_tags(path):
    """读取 Finder 标签，名称和颜色编号以换行分隔，存放在扩展属性里。"""
    attribute = "com.apple.metadata:_kMDItemUserTags"
    raw = None

    if hasattr(os, "getxattr"):
        try:
            raw = os.getxattr(path, attribute)
        except OSError:
            return []
    else:
        libc = ctypes.CDLL(None, use_errno=True)
        libc.getxattr.restype = ctypes.c_ssize_t
        libc.getxattr.argtypes = [
            ctypes.c_char_p, ctypes.c_char_p, ctypes.c_void_p,
            ctypes.c_size_t, ctypes.c_uint32, ctypes.c_int,
        ]
        path_bytes = os.fsencode(path)
        attribute_bytes = attribute.encode("utf-8")
        size = libc.getxattr(path_bytes, attribute_bytes, None, 0, 0, 0)
        if size <= 0:
            return []
        buffer = ctypes.create_string_buffer(size)
        actual = libc.getxattr(path_bytes, attribute_bytes, buffer, size, 0, 0)
        if actual <= 0:
            return []
        raw = buffer.raw[:actual]

    try:
        parsed = plistlib.loads(raw)
    except Exception:
        return []

    tags = []
    for item in parsed if isinstance(parsed, list) else []:
        if not isinstance(item, str):
            continue
        name, _, color = item.partition("\n")
        name = name.strip()
        if not name:
            continue
        try:
            color = int(color.strip())
        except ValueError:
            color = 0
        tags.append({"name": name, "color": color})
    return tags


def resolve_home_path(raw_path):
    """把用户输入的路径换算成主目录内的相对路径，越界返回 None。"""
    raw_path = (raw_path or "").strip()
    if raw_path in ("", "~"):
        full = HOME_DIR
    elif raw_path.startswith("~/"):
        full = os.path.join(HOME_DIR, raw_path[2:])
    elif os.path.isabs(raw_path):
        full = raw_path
    else:
        full = os.path.join(HOME_DIR, raw_path)

    full = os.path.realpath(os.path.abspath(full))
    if full != HOME_DIR and not full.startswith(HOME_DIR + os.sep):
        return None
    relative = os.path.relpath(full, HOME_DIR)
    return "" if relative == "." else relative


def quick_access_items():
    items = []
    for label, relative in QUICK_LOCATIONS:
        if os.path.isdir(os.path.join(HOME_DIR, relative)):
            items.append({"label": label, "path": relative})
    return items


def list_directory(relative):
    full = os.path.join(HOME_DIR, relative) if relative else HOME_DIR
    items = []
    with os.scandir(full) as entries:
        for entry in entries:
            try:
                is_dir = entry.is_dir()
                stat = entry.stat()
            except OSError:
                continue
            items.append({
                "name": entry.name,
                "dir": is_dir,
                "size": 0 if is_dir else stat.st_size,
                "mtime": time.strftime("%Y-%m-%d %H:%M", time.localtime(stat.st_mtime)),
                "mtime_ts": stat.st_mtime,
                "tags": [] if is_dir else read_finder_tags(entry.path),
            })
    items.sort(key=lambda item: (not item["dir"], item["name"].lower()))
    return items


def home_page_html():
    try:
        with open(os.path.join(RESOURCE_DIR, "home.html"), encoding="utf-8") as handle:
            html = handle.read()
    except OSError:
        return "<!DOCTYPE html><meta charset='UTF-8'><title>主页</title><a href='/files'>访问文件</a>"

    for anchor in ("</nav>", "</main>", "</body>"):
        if anchor in html:
            return html.replace(anchor, FILE_SHORTCUT + anchor, 1)
    return html + FILE_SHORTCUT


class Handler(SimpleHTTPRequestHandler):
    server_version = "WebWorkbench"
    sys_version = ""

    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=HOME_DIR, **kwargs)

    def handle_one_request(self):
        self._request_start = time.time()
        super().handle_one_request()

    def end_headers(self):
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        super().end_headers()

    def log_message(self, format, *args):
        return

    def log_request(self, code="-", size="-"):
        path = urlsplit(self.path).path
        if path.startswith(("/__api/", "/__health", "/__logs", "/__shutdown")):
            return
        elapsed = time.time() - getattr(self, "_request_start", time.time())
        LOG.write("信息", "处理请求 %s %s，返回状态 %s，耗时 %.3f 秒"
                  % (self.command, self.path, getattr(code, "value", code), elapsed))

    def log_error(self, format, *args):
        try:
            detail = format % args if args else str(format)
        except Exception:
            detail = str(format)
        if "Broken pipe" in detail or "Connection reset" in detail:
            return
        LOG.write("警告", "HTTP 异常：%s" % detail)

    def guess_type(self, path):
        content_type = super().guess_type(path)
        extension = os.path.splitext(path)[1].lower()
        is_text = (
            extension in TEXT_EXTENSIONS
            or content_type.startswith("text/")
            or content_type in ("application/json", "application/javascript", "application/xml")
        )
        if is_text and "charset=" not in content_type:
            content_type += "; charset=" + detect_text_encoding(path)
        return content_type

    def send_bytes(self, status, body, content_type):
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def send_json(self, status, payload):
        body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_bytes(status, body, "application/json; charset=utf-8")

    def send_page(self, name):
        if name == "home.html":
            html = home_page_html()
        else:
            try:
                with open(os.path.join(RESOURCE_DIR, name), encoding="utf-8") as handle:
                    html = handle.read()
            except OSError:
                self.send_error(500, "页面文件缺失")
                return
        self.send_bytes(200, html.encode("utf-8"), "text/html; charset=utf-8")

    def list_directory(self, path):
        """目录地址一律转到文件浏览器页面，不显示内置目录列表。"""
        relative = os.path.relpath(path, HOME_DIR)
        target = "/files" if relative == "." else "/files?path=" + quote(relative)
        self.send_response(302)
        self.send_header("Location", target)
        self.send_header("Content-Length", "0")
        self.end_headers()
        return None

    def do_GET(self):
        parsed = urlsplit(self.path)
        route = parsed.path

        if route == "/":
            return self.send_page("home.html")
        if route in ("/files", "/files/"):
            return self.send_page("browser.html")
        if route == "/__logs":
            return self.send_page("logs.html")
        if route == "/__health":
            return self.send_json(200, {"status": "ok"})
        if route == "/__shutdown":
            return self.shutdown()
        if route == "/__api/logs":
            return self.send_json(200, {"logs": LOG.entries()})
        if route == "/__api/list":
            return self.send_listing(parse_qs(parsed.query))

        return super().do_GET()

    do_HEAD = do_GET

    def send_listing(self, query):
        raw_path = unquote(query.get("path", [""])[0])
        relative = resolve_home_path(raw_path)
        if relative is None:
            return self.send_json(403, {"error": "只能访问主目录 ~ 范围内的路径"})
        full = os.path.join(HOME_DIR, relative) if relative else HOME_DIR
        if not os.path.isdir(full):
            return self.send_json(404, {"error": "目录不存在"})

        try:
            items = list_directory(relative)
        except OSError as error:
            return self.send_json(403, {"error": "无法读取这个目录：%s" % error.strerror})

        self.send_json(200, {
            "path": relative,
            "root_name": "~",
            "quick_access": quick_access_items(),
            "items": items,
        })

    def shutdown(self):
        self.send_json(200, {"status": "shutting_down"})
        LOG.write("信息", "收到关闭请求，文件服务即将停止")
        timer = threading.Timer(0.3, os._exit, args=(0,))
        timer.daemon = True
        timer.start()


class Server(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True


def handle_signal(signum, frame):
    LOG.write("信息", "收到停止信号 %s，文件服务即将关闭" % signum)
    raise SystemExit(0)


def parse_arguments():
    parser = argparse.ArgumentParser(description="网页工作台文件服务")
    parser.add_argument("--port", type=int, required=True)
    parser.add_argument("--state-dir", required=True)
    return parser.parse_args()


def main():
    global LOG
    options = parse_arguments()
    LOG = Log(os.path.join(options.state_dir, "server.log"))
    signal.signal(signal.SIGTERM, handle_signal)
    signal.signal(signal.SIGINT, handle_signal)

    try:
        server = Server(("127.0.0.1", options.port), Handler)
    except OSError as error:
        LOG.write("错误", "文件服务无法监听端口 %d：%s" % (options.port, error))
        sys.exit(2)

    LOG.write("成功", "文件服务已启动，根目录 %s，端口 %d，进程编号 %d"
              % (HOME_DIR, options.port, os.getpid()))
    with server:
        server.serve_forever()


if __name__ == "__main__":
    main()
