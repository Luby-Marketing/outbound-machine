"""Confere, por bytes, o conteúdo devolvido pelo get_edge_function (gravado verbatim no transcript JSONL desta sessão)
contra o espelho local. Uso: python -I confere_publicado.py <transcript.jsonl> <espelho.ts>"""
import hashlib
import json
import sys

transcript, espelho = sys.argv[1], sys.argv[2]
local = open(espelho, "rb").read()
achados = []


def varrer(o):
    if isinstance(o, dict):
        for v in o.values():
            varrer(v)
    elif isinstance(o, list):
        for v in o:
            varrer(v)
    elif isinstance(o, str) and '"slug":"resend-webhook"' in o and '"files"' in o:
        try:
            j = json.loads(o)
        except Exception:
            return
        if isinstance(j, dict) and j.get("files"):
            achados.append(j)


with open(transcript, encoding="utf-8") as f:
    for linha in f:
        try:
            varrer(json.loads(linha))
        except Exception:
            pass

print("md5 espelho local:", hashlib.md5(local).hexdigest(), len(local), "bytes, CR:", local.count(b"\r"))
vistos = set()
for j in achados:
    c = j["files"][0]["content"].encode("utf-8")
    chave = (j["version"], hashlib.md5(c).hexdigest())
    if chave in vistos:
        continue
    vistos.add(chave)
    print(f"version {j['version']} verify_jwt={j['verify_jwt']} updated_at={j['updated_at']} md5={chave[1]} "
          f"{len(c)} bytes igual_ao_espelho={c == local}")
