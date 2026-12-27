#!/usr/bin/env python3
"""Three.js 离线镜像

把网页里引用的 three.js 文件缓存到本机。断网时修改 hosts，让这些域名指向本机的
HTTPS 镜像；网络恢复后自动还原 hosts。

用法：
  sudo python3 threejs_offline.py                 启动，按 Ctrl+C 退出
  sudo python3 threejs_offline.py --restore-hosts 只还原 hosts

菜单栏程序的「停止 Three.js 镜像」会在 state 目录里写入 stop.request，脚本看到后自行退出。
"""

import base64
import hashlib
import http.client
import http.server
import json
import os
import pwd
import re
import shutil
import signal
import socket
import ssl
import subprocess
import sys
import tarfile
import tempfile
import threading
import time
import urllib.parse
import urllib.request
from datetime import datetime


def real_home():
    name = os.environ.get("SUDO_USER")
    if name:
        try:
            return pwd.getpwnam(name).pw_dir
        except KeyError:
            pass
    return os.path.expanduser("~")


HOME_DIR = real_home()
# 默认扫描整个用户目录；可用 THREE_SCAN_DIR 限定到某个文件夹。
SCAN_DIR = os.environ.get("THREE_SCAN_DIR") or HOME_DIR
# 这些目录体积大或与网页源码无关，扫描时直接跳过。
PRUNE_DIRS = {
    "Library", ".Trash", "node_modules", ".git", "ThreeJs",
    "Caches", "Cache", "Containers", "Group Containers",
}
ROOT = os.path.join(HOME_DIR, "ThreeJs")
MIRROR_DIR = os.path.join(ROOT, "mirror")
CERT_DIR = os.path.join(ROOT, "cert")
BACKUP_DIR = os.path.join(ROOT, "backup")
STATE_DIR = os.path.join(ROOT, "state")
HOSTS_FILE = "/etc/hosts"
HOSTS_LIST = os.path.join(STATE_DIR, "hosts.txt")
MANIFEST = os.path.join(STATE_DIR, "manifest.json")
PID_FILE = os.path.join(STATE_DIR, "server.pid")
STOP_REQUEST = os.path.join(STATE_DIR, "stop.request")
LOG_FILE = os.path.join(ROOT, "threejs-offline.log")
LOCK_DIR = os.path.join(ROOT, ".lock")
CA_CERT = os.path.join(CERT_DIR, "ca.crt")
CA_KEY = os.path.join(CERT_DIR, "ca.key")
SERVER_CERT = os.path.join(CERT_DIR, "server.crt")
SERVER_KEY = os.path.join(CERT_DIR, "server.key")

BEGIN_MARK = "# >>> threejs-offline >>>"
END_MARK = "# <<< threejs-offline <<<"
CA_NAME = "ThreeJs Offline CA"
CHECK_INTERVAL = 5
ONLINE_PROBES = (
    "https://captive.apple.com/hotspot-detect.html",
    "https://registry.npmmirror.com/three/latest",
    "https://www.apple.com",
)
NPM_REGISTRIES = ("https://registry.npmmirror.com", "https://registry.npmjs.org")
DNS_SERVERS = ("223.5.5.5", "119.29.29.29", "8.8.8.8")
SCAN_SUFFIXES = {".html", ".htm", ".js", ".mjs", ".jsx", ".ts", ".tsx", ".vue", ".json", ".md", ".txt"}
URL_PATTERN = re.compile(r"""https?://[^"'<>\s]*three[^"'<>\s]*""", re.IGNORECASE)
THREE_PATH = re.compile(r"/three(?:\.js)?[@/]|/three\.(?:module\.min|module|min|core\.min|core|cjs)\.js")
VERSION_PATTERN = re.compile(r"three(?:\.js)?[@/][vVrR]?(\d+\.\d+\.\d+)")
HOP_HEADERS = {
    "connection", "proxy-connection", "keep-alive", "transfer-encoding",
    "te", "trailer", "upgrade", "proxy-authenticate", "proxy-authorization",
}
USER_AGENT = {"User-Agent": "threejs-offline/1.0"}


def log(message):
    line = "[threejs] %s %s" % (datetime.now().strftime("%Y-%m-%d %H:%M:%S"), message)
    print(line, flush=True)
    try:
        with open(LOG_FILE, "a", encoding="utf-8") as handle:
            handle.write(line + "\n")
    except OSError:
        pass


def die(message):
    log("错误: " + message)
    sys.exit(1)


def run_quiet(args, timeout=None):
    return subprocess.run(args, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=timeout)


def process_alive(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    return True


# ---------- 锁与归属 ----------

def acquire_lock():
    pid_file = os.path.join(LOCK_DIR, "pid")
    if os.path.isdir(LOCK_DIR):
        try:
            with open(pid_file, encoding="utf-8") as handle:
                old_pid = int(handle.read().strip() or 0)
        except (OSError, ValueError):
            old_pid = 0
        if old_pid and process_alive(old_pid):
            die("已有实例运行，进程编号 %d" % old_pid)
        shutil.rmtree(LOCK_DIR, ignore_errors=True)
    os.makedirs(LOCK_DIR)
    with open(pid_file, "w", encoding="utf-8") as handle:
        handle.write(str(os.getpid()))


def release_lock():
    shutil.rmtree(LOCK_DIR, ignore_errors=True)


def fix_ownership():
    """脚本以 root 运行，把生成的文件交还给实际用户。"""
    user_name = os.environ.get("SUDO_USER")
    if not user_name:
        return
    try:
        entry = pwd.getpwnam(user_name)
    except KeyError:
        return
    for folder, _, filenames in os.walk(ROOT):
        paths = [folder] + [os.path.join(folder, filename) for filename in filenames]
        for path in paths:
            try:
                os.chown(path, entry.pw_uid, entry.pw_gid)
            except OSError:
                pass


# ---------- 地址解析 ----------

def host_of(url):
    return urllib.parse.urlsplit(url).netloc.split("@")[-1].split(":")[0].lower()


def strip_query(url):
    parts = urllib.parse.urlsplit(url)
    return urllib.parse.urlunsplit((parts.scheme, parts.netloc, parts.path, "", ""))


def is_three_url(url):
    path = urllib.parse.urlsplit(url).path
    return bool(THREE_PATH.search("/" + path.lstrip("/")))


def package_version(url):
    matched = VERSION_PATTERN.search(url)
    return matched.group(1) if matched else None


def package_root(url):
    """three@版本号 之前的地址部分，对应镜像里的整个包目录。"""
    path = urllib.parse.urlsplit(url).path
    matched = re.search(r"^(.*?three(?:\.js)?[@/][vVrR]?\d+\.\d+\.\d+)", path)
    if not matched:
        return None
    return os.path.join(MIRROR_DIR, host_of(url), urllib.parse.unquote(matched.group(1)).strip("/"))


def mirror_path(url):
    parts = urllib.parse.urlsplit(url)
    return os.path.join(MIRROR_DIR, host_of(url), urllib.parse.unquote(parts.path).strip("/"))


# ---------- 下载 ----------

def http_get(url, timeout=30):
    request = urllib.request.Request(url, headers=USER_AGENT)
    with urllib.request.urlopen(request, timeout=timeout) as response:
        return response.read()


def http_download(url, destination, timeout=180):
    request = urllib.request.Request(url, headers=USER_AGENT)
    with urllib.request.urlopen(request, timeout=timeout) as response, open(destination, "wb") as out:
        shutil.copyfileobj(response, out)
    return os.path.getsize(destination)


def file_digest(path, algorithm):
    digest = hashlib.new(algorithm)
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest


def verify_integrity(path, value):
    """校验 npm 的 integrity 字段，格式为 sha512-Base64。"""
    try:
        algorithm, expected = value.split("-", 1)
        actual = base64.b64encode(file_digest(path, algorithm).digest()).decode("ascii")
        return actual == expected
    except Exception:
        return False


def load_manifest():
    try:
        with open(MANIFEST, encoding="utf-8") as handle:
            return json.load(handle)
    except (OSError, ValueError):
        return {}


def save_manifest(manifest):
    tmp = MANIFEST + ".tmp"
    with open(tmp, "w", encoding="utf-8") as handle:
        json.dump(manifest, handle, ensure_ascii=False, indent=1)
    os.replace(tmp, MANIFEST)


def scan_urls():
    urls = set()
    if not os.path.isdir(SCAN_DIR):
        log("扫描目录不存在：%s，跳过下载，只使用已有镜像" % SCAN_DIR)
        return []
    for folder, dirnames, files in os.walk(SCAN_DIR):
        dirnames[:] = [name for name in dirnames
                       if name not in PRUNE_DIRS and not name.startswith(".")]
        for name in files:
            if os.path.splitext(name)[1].lower() not in SCAN_SUFFIXES:
                continue
            try:
                with open(os.path.join(folder, name), encoding="utf-8", errors="ignore") as handle:
                    text = handle.read()
            except OSError:
                continue
            for found in URL_PATTERN.findall(text):
                url = strip_query(found.rstrip(".,;:)]"))
                if is_three_url(url):
                    urls.add(url)
    return sorted(urls)


def fetch_package(url, version):
    """下载 three@版本的 npm 包，展开 build 和 examples/jsm。"""
    destroot = package_root(url)
    if not destroot:
        return True
    build_file = os.path.join(destroot, "build", "three.module.js")
    state_file = os.path.join(destroot, ".three-offline-state.json")

    if os.path.isfile(state_file) and os.path.isfile(build_file) and os.path.getsize(build_file) > 0:
        try:
            with open(state_file, encoding="utf-8") as handle:
                state = json.load(handle)
            if state.get("version") == version and state.get("build_sha256") == file_digest(build_file, "sha256").hexdigest():
                return True
        except (OSError, ValueError):
            pass

    with tempfile.TemporaryDirectory() as tmp:
        meta_file = os.path.join(tmp, "meta.json")
        tarball = os.path.join(tmp, "three.tgz")
        tarball_url = shasum = integrity = None
        for registry in NPM_REGISTRIES:
            try:
                with open(meta_file, "wb") as handle:
                    handle.write(http_get(registry + "/three/" + version))
                with open(meta_file, encoding="utf-8") as handle:
                    dist = json.load(handle).get("dist", {})
                tarball_url = dist.get("tarball")
                shasum = dist.get("shasum")
                integrity = dist.get("integrity")
                break
            except Exception:
                continue

        candidates = [tarball_url] + [registry + "/three/-/three-%s.tgz" % version for registry in NPM_REGISTRIES]
        downloaded = False
        for candidate in candidates:
            if not candidate:
                continue
            try:
                http_download(candidate, tarball, 300)
                downloaded = True
                break
            except Exception:
                continue
        if not downloaded:
            log("three@%s 包下载失败" % version)
            return False

        if integrity and not verify_integrity(tarball, integrity):
            log("three@%s 完整性校验失败" % version)
            return False
        if not integrity and shasum and file_digest(tarball, "sha1").hexdigest() != shasum:
            log("three@%s SHA1 校验失败" % version)
            return False

        stage = destroot + ".new"
        old = destroot + ".old"
        shutil.rmtree(stage, ignore_errors=True)
        shutil.rmtree(old, ignore_errors=True)
        os.makedirs(stage)
        try:
            with tarfile.open(tarball, "r:gz") as archive:
                for member in archive.getmembers():
                    if not member.isfile():
                        continue
                    relative = None
                    if member.name.startswith("package/build/"):
                        relative = member.name[len("package/"):]
                    elif member.name.startswith("package/examples/jsm/"):
                        relative = member.name[len("package/"):]
                    elif member.name == "package/package.json":
                        relative = "package.json"
                    if not relative:
                        continue
                    target = os.path.join(stage, relative)
                    os.makedirs(os.path.dirname(target), exist_ok=True)
                    source = archive.extractfile(member)
                    with source, open(target, "wb") as out:
                        shutil.copyfileobj(source, out)
        except (tarfile.TarError, OSError) as error:
            shutil.rmtree(stage, ignore_errors=True)
            log("three@%s 解压失败：%s" % (version, error))
            return False

        if not os.path.isfile(os.path.join(stage, "build", "three.module.js")):
            shutil.rmtree(stage, ignore_errors=True)
            log("three@%s 缺少 build/three.module.js" % version)
            return False

        if os.path.isdir(destroot):
            os.rename(destroot, old)
        os.rename(stage, destroot)
        shutil.rmtree(old, ignore_errors=True)

    with open(state_file, "w", encoding="utf-8") as handle:
        json.dump({"version": version, "build_sha256": file_digest(build_file, "sha256").hexdigest()}, handle)
    log("已展开 three@%s" % version)
    return True


def fetch_file(url, version):
    dest = mirror_path(url)
    if os.path.isdir(dest):
        return True
    manifest = load_manifest()

    if os.path.isfile(dest) and os.path.getsize(dest) > 0:
        size = os.path.getsize(dest)
        digest = file_digest(dest, "sha256").hexdigest()
        record = manifest.get(url)
        if not record or record.get("sha256") != digest or record.get("size") != size:
            manifest[url] = {"sha256": digest, "size": size, "version": version}
            save_manifest(manifest)
        return True

    os.makedirs(os.path.dirname(dest), exist_ok=True)
    partial = dest + ".part"
    try:
        http_download(url, partial)
    except Exception:
        if os.path.exists(partial):
            os.remove(partial)
        log("下载失败 %s" % url)
        return False

    size = os.path.getsize(partial)
    if size <= 0:
        os.remove(partial)
        log("下载内容为空 %s" % url)
        return False
    if dest.endswith((".js", ".mjs", ".cjs", ".json", ".map")):
        with open(partial, "rb") as handle:
            if handle.read(1) == b"<":
                os.remove(partial)
                log("下载内容疑似错误页 %s" % url)
                return False

    os.replace(partial, dest)
    manifest[url] = {"sha256": file_digest(dest, "sha256").hexdigest(), "size": size, "version": version}
    save_manifest(manifest)
    log("已下载 %s" % url)
    return True


def load_hosts_list():
    try:
        with open(HOSTS_LIST, encoding="utf-8") as handle:
            return sorted({line.strip() for line in handle if line.strip()})
    except OSError:
        return []


def save_hosts_list(hosts):
    with open(HOSTS_LIST, "w", encoding="utf-8") as handle:
        handle.write("\n".join(sorted(hosts)) + "\n")


def download_all():
    urls = scan_urls()
    hosts = set(load_hosts_list())
    failed = 0
    for url in urls:
        hosts.add(host_of(url))
        version = package_version(url)
        if version and not fetch_package(url, version):
            failed += 1
        last = url.rstrip("/").rsplit("/", 1)[-1]
        if not url.endswith("/") and not last.startswith("three@") and not fetch_file(url, version):
            failed += 1
    save_hosts_list(hosts)
    log("扫描完成，候选 %d 个，域名 %d 个，失败 %d 个" % (len(urls), len(hosts), failed))


def verify_cache():
    manifest = load_manifest()
    bad = 0
    for url, record in manifest.items():
        path = record.get("path") or mirror_path(url)
        if not os.path.isfile(path) or os.path.getsize(path) != record.get("size"):
            bad += 1
            log("缓存校验失败: %s" % url)
    log("缓存校验完成，共 %d 个文件，异常 %d 个" % (len(manifest), bad))


# ---------- 证书 ----------

def setup_certs():
    os.makedirs(CERT_DIR, exist_ok=True)
    if not os.path.isfile(CA_CERT):
        if run_quiet(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "3650",
                      "-keyout", CA_KEY, "-out", CA_CERT, "-subj", "/CN=" + CA_NAME]).returncode:
            die("生成 CA 失败")

    names = ["DNS:localhost", "IP:127.0.0.1"] + ["DNS:" + host for host in load_hosts_list()]
    extfile = os.path.join(CERT_DIR, "san.cnf")
    with open(extfile, "w", encoding="utf-8") as handle:
        handle.write("subjectAltName=%s\nextendedKeyUsage=serverAuth\n" % ",".join(names))

    csr = os.path.join(CERT_DIR, "server.csr")
    if run_quiet(["openssl", "req", "-newkey", "rsa:2048", "-nodes",
                  "-keyout", SERVER_KEY, "-out", csr, "-subj", "/CN=threejs-offline"]).returncode:
        die("生成证书请求失败")
    if run_quiet(["openssl", "x509", "-req", "-in", csr, "-CA", CA_CERT, "-CAkey", CA_KEY,
                  "-CAcreateserial", "-days", "825", "-out", SERVER_CERT, "-extfile", extfile]).returncode:
        die("签发证书失败")
    os.chmod(SERVER_KEY, 0o600)

    trusted = subprocess.run(["security", "find-certificate", "-c", CA_NAME, "/Library/Keychains/System.keychain"],
                             stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0
    if not trusted:
        if run_quiet(["security", "add-trusted-cert", "-d", "-r", "trustRoot",
                      "-k", "/Library/Keychains/System.keychain", CA_CERT]).returncode:
            die("加入系统信任失败")
        log("证书已加入系统信任")


# ---------- hosts ----------

def read_hosts_file():
    try:
        with open(HOSTS_FILE, encoding="utf-8", errors="replace") as handle:
            return handle.read()
    except OSError as error:
        die("无法读取 hosts：%s" % error)


def strip_hosts_block(text):
    result = []
    inside = False
    for line in text.splitlines():
        if line == BEGIN_MARK:
            inside = True
            continue
        if line == END_MARK:
            inside = False
            continue
        if not inside:
            result.append(line)
    return "\n".join(result) + ("\n" if result else "")


def write_hosts(enable):
    """写入或移除 hosts 里的镜像块，返回最终状态是否符合要求。"""
    text = read_hosts_file()
    cleaned = strip_hosts_block(text)
    if enable:
        hosts = load_hosts_list()
        if not hosts:
            return False
        block = "\n".join([BEGIN_MARK] + ["127.0.0.1 " + host for host in hosts] + [END_MARK])
        cleaned = cleaned.rstrip("\n") + "\n\n" + block + "\n"
    if cleaned == text:
        return True

    os.makedirs(BACKUP_DIR, exist_ok=True)
    backup = os.path.join(BACKUP_DIR, "hosts.%s.bak" % datetime.now().strftime("%Y%m%d-%H%M%S"))
    try:
        shutil.copy2(HOSTS_FILE, backup)
    except OSError:
        pass

    tmp = HOSTS_FILE + ".threejs-tmp"
    with open(tmp, "w", encoding="utf-8") as handle:
        handle.write(cleaned)
    os.chmod(tmp, 0o644)
    os.replace(tmp, HOSTS_FILE)
    run_quiet(["dscacheutil", "-flushcache"])
    run_quiet(["killall", "-HUP", "mDNSResponder"])
    return (BEGIN_MARK in read_hosts_file()) == enable


# ---------- 镜像服务 ----------

ALLOWED_HOSTS = set()
DNS_CACHE = {}
DNS_LOCK = threading.Lock()
UPSTREAM_CONTEXT = ssl.create_default_context()
SERVERS = []


def resolve_upstream(host):
    """只向公共 DNS 查询，绕开 hosts，避免解析回本机造成死循环。"""
    now = time.time()
    with DNS_LOCK:
        cached = DNS_CACHE.get(host)
        if cached and cached[1] > now:
            return cached[0]
    for dns in DNS_SERVERS:
        try:
            output = subprocess.run(["dig", "+short", "+time=2", "+tries=1", "@" + dns, host, "A"],
                                    capture_output=True, text=True, timeout=5).stdout
        except Exception:
            continue
        for line in output.splitlines():
            line = line.strip()
            if line and line[0].isdigit() and line.count(".") == 3:
                with DNS_LOCK:
                    DNS_CACHE[host] = (line, now + 300)
                return line
    return None


class MirrorHandler(http.server.SimpleHTTPRequestHandler):
    """命中缓存就直接返回文件，否则转发到真实站点。"""

    extensions_map = dict(http.server.SimpleHTTPRequestHandler.extensions_map, **{
        ".js": "text/javascript", ".mjs": "text/javascript", ".cjs": "text/javascript",
        ".json": "application/json", ".wasm": "application/wasm", ".map": "application/json",
    })

    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=MIRROR_DIR, **kwargs)

    def log_message(self, format, *args):
        return

    def end_headers(self):
        self.send_header("Cache-Control", "no-store")
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("X-Content-Type-Options", "nosniff")
        super().end_headers()

    def list_directory(self, path):
        self.send_error(404, "Not Found")
        return None

    def translate_path(self, path):
        host = (self.headers.get("Host") or "").split(":")[0].lower()
        if host in ALLOWED_HOSTS:
            self.directory = os.path.join(MIRROR_DIR, host)
        elif host not in ("localhost", "127.0.0.1"):
            self.directory = os.path.join(MIRROR_DIR, "__blocked__")
        full = super().translate_path(path)
        if os.path.isdir(full):
            index = os.path.join(full, "index.html")
            if os.path.isfile(index):
                full = index
        return full

    def cached(self):
        return os.path.isfile(self.translate_path(self.path))

    def send_health(self):
        body = b'{"status":"ok"}'
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if urllib.parse.urlsplit(self.path).path == "/__three_offline_health":
            return self.send_health()
        if self.cached():
            return super().do_GET()
        self.proxy("GET")

    def do_HEAD(self):
        if self.cached():
            return super().do_HEAD()
        self.proxy("HEAD")

    def do_POST(self):
        self.proxy("POST")

    def do_PUT(self):
        self.proxy("PUT")

    def do_DELETE(self):
        self.proxy("DELETE")

    def do_PATCH(self):
        self.proxy("PATCH")

    def do_OPTIONS(self):
        if self.cached():
            self.send_response(204)
            self.send_header("Allow", "GET, HEAD, OPTIONS")
            self.send_header("Content-Length", "0")
            self.end_headers()
        else:
            self.proxy("OPTIONS")

    def proxy(self, method):
        host_header = self.headers.get("Host") or ""
        host = host_header.split(":")[0].lower()
        if host not in ALLOWED_HOSTS:
            self.send_error(404, "Not Found")
            return

        body = b""
        length = self.headers.get("Content-Length")
        if length:
            try:
                body = self.rfile.read(int(length))
            except Exception:
                self.send_error(400, "Bad Request")
                return

        address = resolve_upstream(host)
        if address is None:
            self.send_error(502, "Upstream DNS failed")
            return

        lines = ["%s %s HTTP/1.1" % (method, self.path), "Host: " + host_header]
        for key, value in self.headers.items():
            if key.lower() in HOP_HEADERS or key.lower() == "host":
                continue
            lines.append("%s: %s" % (key, value))
        lines.append("Connection: close")
        request = ("\r\n".join(lines) + "\r\n\r\n").encode("latin-1") + body

        tls = None
        try:
            raw = socket.create_connection((address, 443), timeout=8)
            tls = UPSTREAM_CONTEXT.wrap_socket(raw, server_hostname=host)
            tls.sendall(request)
            response = http.client.HTTPResponse(tls)
            response.begin()
            out = ["HTTP/1.1 %d %s" % (response.status, response.reason)]
            for key, value in response.getheaders():
                if key.lower() in HOP_HEADERS or key.lower() == "content-length":
                    continue
                out.append("%s: %s" % (key, value))
            out.append("Connection: close")
            self.wfile.write(("\r\n".join(out) + "\r\n\r\n").encode("latin-1"))
            if method != "HEAD":
                while True:
                    chunk = response.read(65536)
                    if not chunk:
                        break
                    self.wfile.write(chunk)
            self.wfile.flush()
        except Exception:
            pass
        finally:
            if tls is not None:
                try:
                    tls.close()
                except Exception:
                    pass
            self.close_connection = True


class RedirectHandler(MirrorHandler):
    def do_GET(self):
        host = (self.headers.get("Host") or "").split(":")[0]
        self.send_response(301)
        self.send_header("Location", "https://" + host + self.path)
        self.send_header("Content-Length", "0")
        self.end_headers()

    do_HEAD = do_GET


def start_servers():
    stop_servers()
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(SERVER_CERT, SERVER_KEY)
    try:
        redirect = http.server.ThreadingHTTPServer(("127.0.0.1", 80), RedirectHandler)
        mirror = http.server.ThreadingHTTPServer(("127.0.0.1", 443), MirrorHandler)
        mirror.socket = context.wrap_socket(mirror.socket, server_side=True)
    except OSError as error:
        log("镜像服务无法监听 80 或 443 端口：%s" % error)
        stop_servers()
        return False
    for server in (redirect, mirror):
        threading.Thread(target=server.serve_forever, daemon=True).start()
        SERVERS.append(server)
    with open(PID_FILE, "w", encoding="utf-8") as handle:
        handle.write(str(os.getpid()))
    log("本地镜像服务已启动")
    return True


def stop_servers():
    for server in SERVERS:
        server.shutdown()
        server.server_close()
    SERVERS.clear()
    if os.path.exists(PID_FILE):
        os.remove(PID_FILE)


def is_online():
    for probe in ONLINE_PROBES:
        try:
            with urllib.request.urlopen(urllib.request.Request(probe, headers=USER_AGENT), timeout=4) as response:
                if response.status == 200:
                    return True
        except Exception:
            continue
    return False


def handle_signal(signum, frame):
    raise KeyboardInterrupt()


def keep_sudo_alive():
    if run_quiet(["sudo", "-n", "true"]).returncode != 0:
        if run_quiet(["sudo", "-v"]).returncode != 0:
            die("管理员权限已失效")


def main():
    if "--restore-hosts" in sys.argv:
        if os.geteuid() != 0:
            die("需要 sudo 运行")
        log("hosts 已还原" if write_hosts(False) else "hosts 还原失败")
        return

    if os.geteuid() != 0:
        die("请用 sudo 运行：sudo python3 threejs_offline.py")

    for directory in (MIRROR_DIR, CERT_DIR, BACKUP_DIR, STATE_DIR):
        os.makedirs(directory, exist_ok=True)
    acquire_lock()

    state = "off"
    online_count = 0
    offline_count = 0
    no_hosts_reported = False
    signal.signal(signal.SIGTERM, handle_signal)
    signal.signal(signal.SIGINT, handle_signal)

    try:
        if os.path.exists(STOP_REQUEST):
            os.remove(STOP_REQUEST)
        write_hosts(False)

        if is_online():
            download_all()
        else:
            log("当前离线，使用已有镜像")
        verify_cache()
        setup_certs()

        ALLOWED_HOSTS.update(load_hosts_list())
        if not ALLOWED_HOSTS:
            log("没有已缓存的 Three.js 域名，离线时不会切换 hosts")

        if not start_servers():
            return
        fix_ownership()
        log("进入自动模式，按 Ctrl+C 退出")

        while True:
            if os.path.exists(STOP_REQUEST):
                os.remove(STOP_REQUEST)
                log("收到停止请求")
                break
            keep_sudo_alive()

            if is_online():
                online_count += 1
                offline_count = 0
            else:
                offline_count += 1
                online_count = 0

            if state == "on" and online_count >= 2:
                if write_hosts(False):
                    state = "off"
                    log("网络恢复，已切回在线")
                else:
                    log("恢复 hosts 失败，将在下一轮重试")
            elif state == "off" and offline_count >= 2:
                if not ALLOWED_HOSTS:
                    if not no_hosts_reported:
                        log("离线但没有可用的镜像域名，保持在线状态")
                        no_hosts_reported = True
                elif write_hosts(True):
                    state = "on"
                    log("网络中断，已启用 Three.js 本地镜像")
                else:
                    log("离线镜像启用失败，将在下一轮重试")
                    offline_count = 0

            time.sleep(CHECK_INTERVAL)
    except KeyboardInterrupt:
        pass
    finally:
        write_hosts(False)
        stop_servers()
        release_lock()
        log("已退出，hosts 已还原")


if __name__ == "__main__":
    main()
