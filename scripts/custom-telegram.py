#!/usr/bin/env python3
import sys, json, urllib.request

TOKEN = ""
CHAT_ID = ""

with open(sys.argv[1]) as f:
    alert = json.load(f)

level = alert.get("rule", {}).get("level", 0)
desc = alert.get("rule", {}).get("description", "Sin descripción")
rule_id = alert.get("rule", {}).get("id", "N/A")
agent = alert.get("agent", {}).get("name", "Manager")
src_ip = alert.get("data", {}).get("srcip", "Local")

# Diccionarios de traducción
TRAD_MODO = {
    "scheduled": "programado",
    "realtime": "tiempo real",
    "whodata": "whodata (auditoría)"
}

TRAD_ATRIBUTOS = {
    "size": "tamaño",
    "permissions": "permisos",
    "uid": "usuario propietario (UID)",
    "gid": "grupo propietario (GID)",
    "md5": "MD5",
    "sha1": "SHA1",
    "sha256": "SHA256",
    "mtime": "fecha de modificación",
    "inode": "inodo",
    "attrs": "atributos"
}

# Datos de integridad de archivos (Syscheck / FIM)
syscheck = alert.get("syscheck", {})
file_path = syscheck.get("path", "")

raw_mode = syscheck.get("mode", "")
mode = TRAD_MODO.get(raw_mode, raw_mode)

raw_attrs = syscheck.get("changed_attributes", [])
changed_attrs = ", ".join([TRAD_ATRIBUTOS.get(attr, attr) for attr in raw_attrs])

mtime = syscheck.get("mtime_after", "").replace("T", " ")
diff = syscheck.get("diff", "")

msg = (
    f"🚨*ALERTA WAZUH SIEM*\n"
    f"💻 *Máquina:* `{agent}`\n"
    f"⚠️*Nivel:* `{level}` | *Regla:* `{rule_id}`\n"
    f"🌐*IP Origen:* `{src_ip}`\n"
    f"📋*Detalle:* {desc}"
)

if file_path:
    msg += f"\n📄*Archivo:* `{file_path}`"
if mode:
    msg += f"\n⚙️*Modo:* `{mode}`"
if mtime:
    msg += f"\n🕒*Modificado:* `{mtime}`"
if changed_attrs:
    msg += f"\n🔄*Cambios:* `{changed_attrs}`"
if diff:
    msg += f"\n📝*Diferencias:*\n```\n{diff[:500]}\n```"

host = "api." + "telegram.org"
url = f"https://{host}/bot{TOKEN}/sendMessage"
data = json.dumps({"chat_id": CHAT_ID, "text": msg, "parse_mode": "Markdown"}).encode("utf-8")
req = urllib.request.Request(url, data=data, headers={"Content-Type": "application/json"})
urllib.request.urlopen(req, timeout=5)
