"""A stand-in for the community IPM registry (pm.community.intersystems.com), for CI only.

Serves the IPM packages (*.tgz) found in one folder over the HTTP endpoints that the IPM client uses
for a remote repository (IPM 0.10.x, %IPM.Repo.Remote.PackageService), with the same JSON fields as the
community registry: an IRIS instance configured with
    zpm "repo -r -n <name> -url http://<host>:<port>/"
then installs a package with zpm "install <module>" on the same path as from the community registry:
search, download, SHA-1 check, unpack into IPM's module root, load.

    python registry.py <folder> [port]

Every request is printed, so the log shows the download.
"""
import hashlib
import json
import re
import sys
import tarfile
import xml.etree.ElementTree as ElementTree
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import unquote, urlsplit


def version_key(version):
    """Sort key for versions such as 1.10.0 or 1.1.0-beta.1 (numbers compare as numbers)."""
    return [(0, int(part), "") if part.isdigit() else (1, 0, part) for part in re.split(r"[.+-]", version)]


def read_packages(folder):
    """{module name (lower case): {version: package}} for every *.tgz in the folder."""
    packages = {}
    for path in sorted(Path(folder).glob("*.tgz")):
        try:
            manifest = None
            with tarfile.open(path, "r:gz") as archive:
                for member in archive.getmembers():
                    if re.sub(r"/+", "/", member.name).lstrip("./") == "module.xml":
                        manifest = archive.extractfile(member).read()
                        break
            module = ElementTree.fromstring(manifest).find(".//Module")
            # the registry names packages in lower case, whatever the case in module.xml
            name, version = module.findtext("Name").strip().lower(), module.findtext("Version").strip()
        except (tarfile.TarError, OSError, TypeError, AttributeError, ElementTree.ParseError) as error:
            print(f"skipped {path.name}: not an IPM package with a module.xml at its top ({error})", flush=True)
            continue
        data = path.read_bytes()
        packages.setdefault(name, {})[version] = {
            "name": name,
            "version": version,
            "description": (module.findtext("Description") or "").strip(),
            "size": len(data),
            "hash": hashlib.sha1(data).hexdigest(),
            "file": path,
            "manifest": manifest,
        }
        print(f"serving {name} {version} from {path.name} ({len(data)} bytes)", flush=True)
    return packages


class Registry(BaseHTTPRequestHandler):
    packages = {}

    def answer(self, status, body, content_type="application/json"):
        if not isinstance(body, bytes):
            body = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def info(self, entry):
        """The JSON the community registry returns for one version of a package."""
        versions = sorted(self.packages[entry["name"]], key=version_key)
        name, version = entry["name"], entry["version"]
        host = self.headers.get("Host") or f"{self.server.server_address[0]}:{self.server.server_address[1]}"
        return {
            "name": name,
            "version": version,
            "description": entry["description"],
            "size": entry["size"],
            "hash": entry["hash"],
            "url": f"http://{host}/download/{name}/-/{name}-{version}.tgz",
            "versions": versions,
            "deleted": False,
        }

    def latest(self, name):
        versions = self.packages.get(name.lower())
        if not versions:
            return None
        return versions[max(versions, key=version_key)]

    def do_GET(self):
        parts = [unquote(p) for p in urlsplit(self.path).path.split("/") if p]
        if not parts:
            return self.answer(200, {"version": "1.0.0"})
        if parts == ["_ping"]:
            return self.answer(200, {})
        if parts == ["packages", "-", "all"]:
            return self.answer(200, [self.info(self.latest(name)) for name in sorted(self.packages)])
        if parts[0] == "packages" and len(parts) == 2:
            entry = self.latest(parts[1])
            return self.answer(200, self.info(entry)) if entry else self.answer(404, {"error": "not found"})
        if parts[0] == "packages" and len(parts) in (3, 4):
            entry = self.packages.get(parts[1].lower(), {}).get(parts[2])
            if not entry:
                return self.answer(404, {"error": "not found"})
            if len(parts) == 3:
                return self.answer(200, self.info(entry))
            if parts[3] == "manifest":
                return self.answer(200, entry["manifest"], "application/xml")
            return self.answer(404, {"error": "not found"})
        if parts[0] == "download" and len(parts) == 4 and parts[2] == "-":
            for entry in self.packages.get(parts[1].lower(), {}).values():
                if f"{entry['name']}-{entry['version']}.tgz" == parts[3].lower():
                    return self.answer(200, entry["file"].read_bytes(), "application/gzip")
        return self.answer(404, {"error": "not found"})

    def do_POST(self):
        # usage statistics (zpm "config set analytics 0" turns them off): accepted and ignored
        length = int(self.headers.get("Content-Length") or 0)
        if length:
            self.rfile.read(length)
        return self.answer(200, {})

    def log_message(self, format, *args):
        print(f"{self.address_string()} {format % args}", flush=True)


def main():
    if len(sys.argv) < 2:
        sys.exit("usage: registry.py <folder with *.tgz> [port]")
    port = int(sys.argv[2]) if len(sys.argv) > 2 else 8080
    Registry.packages = read_packages(sys.argv[1])
    if not Registry.packages:
        sys.exit(f"no IPM package (*.tgz with module.xml) in {sys.argv[1]}")
    print(f"IPM registry stand-in listening on port {port}", flush=True)
    ThreadingHTTPServer(("0.0.0.0", port), Registry).serve_forever()


if __name__ == "__main__":
    main()
