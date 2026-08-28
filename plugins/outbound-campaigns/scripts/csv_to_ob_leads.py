#!/usr/bin/env python3
"""
csv_to_ob_leads.py — valida um CSV de leads e gera o SQL de inserção em public.ob_leads
para o motor ob_* (caminho genérico: people_id fica NULL).

Uso:
  python csv_to_ob_leads.py LEADS.csv --channels both --batch-label acme-2026-07 --out insert.sql

--channels: email | linkedin | both  (define quais campos são OBRIGATÓRIOS por lead)
--batch-label: rótulo do lote; vai em variables._src para o loader selecionar exatamente este lote.
--out: caminho do .sql gerado (default: <csv>.ob_leads.sql)

O script NÃO toca no banco. Ele imprime um RELATÓRIO de validação e escreve o SQL para você
revisar e rodar via execute_sql. Colunas mapeadas viram colunas do ob_leads; as demais viram
chaves de variables (disponíveis na copy como {chave}).

⚠️  ATENÇÃO: este gerador NÃO confere a lista de bloqueio (block_company).
    O caminho normal (endpoint ob-ingest-leads) cruza a lista automaticamente.
    Se você usar este SQL, confira o lote manualmente antes de matricular.
"""
import argparse, csv, json, re, sys
from pathlib import Path

# Aviso obrigatório: aparece no --help, no relatório impresso e no topo do .sql gerado.
# É a ÚNICA proteção neste caminho — o script é offline por definição e não consulta
# block_company. Não existe flag para suprimi-lo, e não deve existir: um check pela metade
# (sem banco) daria falsa segurança, que é pior que nenhum check.
AVISO_BLOQUEIO = (
    "⚠️  ATENÇÃO: este gerador NÃO confere a lista de bloqueio (block_company).\n"
    "    O caminho normal (endpoint ob-ingest-leads) cruza a lista automaticamente.\n"
    "    Se você usar este SQL, confira o lote manualmente antes de matricular."
)

# Windows: o console default (cp1252) quebra ao imprimir acentos/box-chars. Força UTF-8.
try:
    sys.stdout.reconfigure(encoding="utf-8")
except Exception:
    pass

# Sinônimos de header -> coluna canônica do ob_leads
HEADER_MAP = {
    "first_name": {"first_name", "firstname", "first name", "nome", "primeiro_nome", "given_name"},
    "last_name":  {"last_name", "lastname", "last name", "sobrenome", "surname", "family_name"},
    "email":      {"email", "e-mail", "e_mail", "mail", "email_address"},
    "linkedin_url": {"linkedin_url", "linkedin", "linkedin url", "linkedinurl", "linkedin_profile",
                      "perfil_linkedin", "li_url", "profile_url"},
    "company":    {"company", "empresa", "company_name", "organization", "organização", "org"},
    "title":      {"title", "cargo", "job_title", "role", "position", "titulo", "título"},
}
# Colunas conhecidas que NÃO são coluna do ob_leads: normalizam o nome mas vão para `variables`
# (ex.: {domain} fica usável na copy). Mantidas fora do HEADER_MAP de propósito.
VAR_MAP = {
    "domain": {"domain", "domínio", "dominio", "website", "web_site", "site", "company_domain", "url_empresa"},
}
CANON = {syn: canon for canon, syns in HEADER_MAP.items() for syn in syns}
VAR_CANON = {syn: canon for canon, syns in VAR_MAP.items() for syn in syns}
EMAIL_RE = re.compile(r"^[^@\s]+@[^@\s]+\.[^@\s]+$")


def norm_header(h: str) -> str:
    key = (h or "").strip().lower()
    # coluna real do ob_leads -> canônica; senão coluna-variável conhecida (domain); senão mantém (vira variables)
    return CANON.get(key, VAR_CANON.get(key, key))


def norm_linkedin(url: str) -> str:
    u = (url or "").strip()
    if not u:
        return ""
    if not u.lower().startswith("http"):
        u = "https://" + u
    u = u.split("?")[0].rstrip("/")
    return u


def valid_linkedin(url: str) -> bool:
    low = url.lower()
    return "linkedin.com/in/" in low or "linkedin.com/company/" in low or "linkedin.com/sales/" in low


def sql_str(v) -> str:
    if v is None or v == "":
        return "NULL"
    return "'" + str(v).replace("'", "''") + "'"


def sql_jsonb(d: dict) -> str:
    return "'" + json.dumps(d, ensure_ascii=False).replace("'", "''") + "'::jsonb"


def main():
    ap = argparse.ArgumentParser(
        description="Valida um CSV de leads e gera o SQL de inserção em public.ob_leads. Não toca no banco.",
        epilog=AVISO_BLOQUEIO,
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    ap.add_argument("csv_path")
    ap.add_argument("--channels", choices=["email", "linkedin", "both"], required=True)
    ap.add_argument("--batch-label", required=True)
    ap.add_argument("--out", default=None)
    ap.add_argument("--batch-size", type=int, default=500)
    args = ap.parse_args()

    csv_path = Path(args.csv_path)
    if not csv_path.exists():
        sys.exit(f"CSV não encontrado: {csv_path}")
    out_path = Path(args.out) if args.out else csv_path.with_suffix(".ob_leads.sql")

    need_email = args.channels in ("email", "both")
    need_li = args.channels in ("linkedin", "both")

    with csv_path.open(encoding="utf-8-sig", newline="") as f:
        reader = csv.DictReader(f)
        raw_headers = reader.fieldnames or []
        headers = [norm_header(h) for h in raw_headers]
        rows = list(reader)

    canon_cols = set(HEADER_MAP.keys())
    extra_cols = [h for h in headers if h not in canon_cols and h]  # viram variables

    valid, rejected, seen_email, seen_li = [], [], set(), set()
    for i, raw in enumerate(rows, start=2):  # linha 2 = 1ª de dados (1 é header)
        rec = {}
        for rawh, canonh in zip(raw_headers, headers):
            rec[canonh] = (raw.get(rawh) or "").strip()
        email = rec.get("email", "")
        li = norm_linkedin(rec.get("linkedin_url", ""))
        problems = []
        if need_email:
            if not email:
                problems.append("sem email")
            elif not EMAIL_RE.match(email):
                problems.append("email inválido")
        if need_li:
            if not li:
                problems.append("sem linkedin_url")
            elif not valid_linkedin(li):
                problems.append("linkedin_url inválido")
        # dedup dentro do arquivo
        ekey = email.lower()
        if need_email and ekey and ekey in seen_email:
            problems.append("email duplicado no arquivo")
        if need_li and li and li.lower() in seen_li:
            problems.append("linkedin duplicado no arquivo")
        if problems:
            rejected.append((i, "; ".join(problems), email or li))
            continue
        if ekey:
            seen_email.add(ekey)
        if li:
            seen_li.add(li.lower())
        variables = {k: rec[k] for k in extra_cols if rec.get(k)}
        variables["_src"] = args.batch_label
        valid.append({
            "first_name": rec.get("first_name") or None,
            "last_name": rec.get("last_name") or None,
            "email": email or None,
            "linkedin_url": li or None,
            "company": rec.get("company") or None,
            "title": rec.get("title") or None,
            "variables": variables,
        })

    # SQL
    lines = [f"-- Gerado por csv_to_ob_leads.py — lote '{args.batch_label}', canais={args.channels}",
             f"-- {len(valid)} leads válidos. people_id fica NULL (caminho genérico).",
             "--",
             *[f"-- {ln}" for ln in AVISO_BLOQUEIO.split("\n")],
             ""]
    cols = "(first_name, last_name, email, linkedin_url, company, title, variables)"
    for start in range(0, len(valid), args.batch_size):
        chunk = valid[start:start + args.batch_size]
        lines.append(f"INSERT INTO public.ob_leads {cols} VALUES")
        vals = []
        for r in chunk:
            vals.append("  (" + ", ".join([
                sql_str(r["first_name"]), sql_str(r["last_name"]), sql_str(r["email"]),
                sql_str(r["linkedin_url"]), sql_str(r["company"]), sql_str(r["title"]),
                sql_jsonb(r["variables"]),
            ]) + ")")
        lines.append(",\n".join(vals) + ";")
        lines.append("")
    out_path.write_text("\n".join(lines), encoding="utf-8")

    # Relatório
    print("=== RELATORIO DE VALIDACAO ===")
    print(f"Arquivo:      {csv_path}")
    print(f"Canais:       {args.channels}  (exige: "
          + ", ".join([c for c, need in [("email", need_email), ("linkedin_url", need_li)] if need]) + ")")
    print(f"Lote (_src):  {args.batch_label}")
    print(f"Colunas extra→variables: {extra_cols or '(nenhuma)'}")
    print(f"Total lidas:  {len(rows)}")
    print(f"VÁLIDAS:      {len(valid)}")
    print(f"REJEITADAS:   {len(rejected)}")
    if rejected:
        print("\nPrimeiras rejeições (linha do CSV · motivo · chave):")
        for ln, why, key in rejected[:15]:
            print(f"  L{ln}: {why}  [{key}]")
        if len(rejected) > 15:
            print(f"  ... +{len(rejected) - 15} outras")
    print(f"\nSQL escrito em: {out_path}")
    print("Revise o relatório e rode o SQL via execute_sql. Depois: ob_load_campaign(camp, "
          f"array(select id from ob_leads where variables->>'_src'='{args.batch_label}'), true) primeiro (dry).")
    print()
    print(AVISO_BLOQUEIO)


if __name__ == "__main__":
    main()
