param([string]$RouterIp = '192.168.31.1')

$ErrorActionPreference = 'Stop'
$source = @'
import hashlib
import io
import ipaddress
import subprocess
import sys
import tarfile
import urllib.request

commit = "6cef96757fea08633542ecda2bb66adbed7110c8"
base = f"https://raw.githubusercontent.com/blamag999/xmir-patcher/{commit}/data/custom_ui"
files = {
    "custom.htm": "f0ef9a83a5322bb8d6b8d0cb8e14a34d7161dfc09a0459f7954377941319be66",
    "custom.lua": "a4af01d15175fb29947aee5b4faac108793ee37872cd5fa8d81ac8dfe45ecbae",
    "dhcp_reservation.lua": "dbc66229902c6d3c32b5af0bdddcbc0a607708dec2c8661e450b04c666dbb505",
}

remote = r"""
set -eu
umask 077
panel=/etc/crontabs/patches/custom_ui
luci=/usr/lib/lua/luci
[ -f "$panel/custom.lua" ] && [ -f "$panel/custom.htm" ] &&
[ -f "$luci/controller/web/custom.lua" ] && [ -f "$luci/view/web/custom.htm" ] ||
    { echo "Can cai va mo duoc Custom Panel truoc khi cap nhat."; exit 1; }

tmp=$(mktemp -d /tmp/cr8806-dhcp.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
tar -xf -
for f in custom.htm custom.lua dhcp_reservation.lua; do
    [ -s "$f" ]
done

backup=$(mktemp -d /data/cr8806-panel-backup.XXXXXX)
cp -p /etc/config/dhcp "$backup/dhcp.before"
cp -p "$panel/custom.htm" "$panel/custom.lua" "$backup/"
if [ -f "$panel/dhcp_reservation.lua" ]; then
    cp -p "$panel/dhcp_reservation.lua" "$backup/"
fi
echo "Ban sao luu: $backup"

put() {
    cp "$1" "$2.new"
    chmod 0644 "$2.new"
    mv -f "$2.new" "$2"
}

put dhcp_reservation.lua "$panel/dhcp_reservation.lua"
put custom.lua "$panel/custom.lua"
put custom.htm "$panel/custom.htm"
put custom.lua "$luci/controller/web/custom.lua"
put custom.htm "$luci/view/web/custom.htm"
rm -f /tmp/luci-indexcache
echo "Da cap nhat Custom Panel."
"""

def main():
    router = ipaddress.IPv4Address(sys.argv[1])
    bundle = io.BytesIO()
    with tarfile.open(fileobj=bundle, mode="w") as tar:
        for name, expected in files.items():
            with urllib.request.urlopen(f"{base}/{name}", timeout=30) as response:
                data = response.read()
            if hashlib.sha256(data).hexdigest() != expected:
                raise ValueError(f"SHA-256 khong khop: {name}")
            entry = tarfile.TarInfo(name)
            entry.size = len(data)
            tar.addfile(entry, io.BytesIO(data))
            print(f"{name}: OK", flush=True)
    args = ["ssh.exe", "-o", "HostKeyAlgorithms=+ssh-rsa", "-o",
            "ConnectTimeout=15", f"root@{router}", remote]
    return subprocess.run(args, input=bundle.getvalue()).returncode

try:
    sys.exit(main())
except (OSError, ValueError) as error:
    sys.exit(str(error))
'@

$source | py -3 - $RouterIp
if ($LASTEXITCODE -ne 0) {
    throw "Cap nhat that bai. Ma thoat: $LASTEXITCODE"
}
